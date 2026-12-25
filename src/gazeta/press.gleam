//// Everything that happens on its own: syncs with the reader, and makes the
//// edition when its time comes. Checks twice a minute, so an edition missed
//// while the app was down comes out at the next start.

import gazeta/article
import gazeta/clock
import gazeta/config.{type Boot, type Config}
import gazeta/db
import gazeta/edition
import gazeta/sync
import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import sqlight
import wisp

pub type Message {
  Check
}

type State {
  State(
    boot: Boot,
    database: String,
    self: Subject(Message),
    last_sync: Option(LastSync),
  )
}

pub type LastSync {
  LastSync(at_ms: Int, worked: Bool)
}

/// What one look at the database says needs doing.
type Work {
  Work(config: Config, now: clock.Now, edition_due: Bool, unsent: Bool)
}

const first_check_ms = 2000

const interval_ms = 30_000

pub fn start(
  boot: Boot,
  database: String,
) -> Result(actor.Started(Nil), actor.StartError) {
  actor.new_with_initialiser(1000, fn(self) {
    process.send_after(self, first_check_ms, Check)
    Ok(actor.initialised(State(boot:, database:, self:, last_sync: None)))
  })
  |> actor.on_message(handle)
  |> actor.start
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  let Check = message
  let state = case look(state) {
    Error(error) -> {
      wisp.log_error("database: " <> error.message)
      state
    }
    Ok(work) -> {
      // First, so that the edition has the latest news.
      let state = sync_if_due(state, work)
      publish_if_due(state, work)
      state
    }
  }
  process.send_after(state.self, interval_ms, Check)
  actor.continue(state)
}

fn look(state: State) -> Result(Work, sqlight.Error) {
  use conn <- db.with(state.database)
  use config <- result.try(config.current(state.boot, conn))
  let now = clock.now(config.general.timezone)
  use published <- result.try(edition.is_published(conn, now.date))
  use unsent <- result.map(article.has_edits(conn))
  let edition_due = edition.is_due(now, config.general.publish_at, published)
  Work(config:, now:, edition_due:, unsent:)
}

fn sync_if_due(state: State, work: Work) -> State {
  case work.config.reader {
    None -> state
    Some(reader) -> {
      let now = clock.monotonic_ms()
      let due =
        work.edition_due
        || is_sync_due(state.last_sync, now, reader.sync_minutes, work.unsent)
      case due {
        False -> state
        True -> {
          let outcome = sync.run(state.database, reader.account)
          case outcome {
            Ok(Nil) -> Nil
            Error(reason) -> wisp.log_warning("sync failed: " <> reason)
          }
          let worked = result.is_ok(outcome)
          State(..state, last_sync: Some(LastSync(at_ms: now, worked:)))
        }
      }
    }
  }
}

/// Marks made here are sent within a check, unless the reader is failing.
pub fn is_sync_due(
  last: Option(LastSync),
  now_ms: Int,
  sync_minutes: Int,
  unsent: Bool,
) -> Bool {
  case last {
    None -> True
    Some(LastSync(at_ms:, worked:)) ->
      { unsent && worked } || now_ms - at_ms >= sync_minutes * 60_000
  }
}

fn publish_if_due(state: State, work: Work) -> Nil {
  case work.edition_due {
    False -> Nil
    True ->
      case edition.make(state.database, work.config, work.now.date) {
        Ok(Nil) -> wisp.log_info("edition published")
        Error(error) ->
          wisp.log_error("the edition could not be made: " <> error.message)
      }
  }
}
