//// Everything that happens on its own: syncs with the reader, and makes the
//// edition when its time comes. Checks twice a minute, so an edition missed
//// while the app was down comes out at the next start.

import gazeta/article
import gazeta/clock
import gazeta/config.{type Boot, type Config}
import gazeta/db
import gazeta/edition
import gazeta/enrich
import gazeta/sync
import gazeta/trouble
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import sqlight
import wisp

pub type Message {
  /// Look at what is due.
  Check
  /// Asked for in the UI.
  Sync
  MakeEdition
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

/// The name lets a restarted press be reached through the same subject.
pub fn start(
  boot: Boot,
  database: String,
  name: process.Name(Message),
) -> Result(actor.Started(Subject(Message)), actor.StartError) {
  actor.new_with_initialiser(1000, fn(self) {
    process.send_after(self, first_check_ms, Check)
    State(boot:, database:, self:, last_sync: None)
    |> actor.initialised
    |> actor.returning(self)
    |> Ok
  })
  |> actor.named(name)
  |> actor.on_message(handle)
  |> actor.start
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  let state = case look(state) {
    Error(error) -> {
      log(Error(error))
      state
    }
    Ok(work) ->
      case message {
        Check -> do_what_is_due(state, work)
        Sync -> sync(state, work.config)
        MakeEdition -> {
          let state = sync(state, work.config)
          make(state, work)
          state
        }
      }
  }
  case message {
    Check -> {
      process.send_after(state.self, interval_ms, Check)
      Nil
    }
    Sync | MakeEdition -> Nil
  }
  actor.continue(state)
}

fn do_what_is_due(state: State, work: Work) -> State {
  // First, so that the edition has the latest news.
  let synced = sync_if_due(state, work)
  case work.edition_due, synced == state {
    True, _ -> make(synced, work)
    // After a sync is a good moment to try again.
    False, False -> retry_stories(synced, work)
    False, True -> Nil
  }
  synced
}

/// Does what was asked for at once, without a running press.
pub fn perform(boot: Boot, database: String, message: Message) -> Nil {
  let state =
    State(boot:, database:, self: process.new_subject(), last_sync: None)
  let _ = handle(state, message)
  Nil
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
        True -> sync(state, work.config)
      }
    }
  }
}

/// Syncs, then prepares what came in.
fn sync(state: State, config: Config) -> State {
  case config.reader {
    None -> state
    Some(reader) -> {
      let outcome = sync.run(state.database, reader.account)
      case outcome {
        Ok(Nil) -> log(enrich.run(state.database, config))
        Error(reason) -> wisp.log_warning("sync failed: " <> reason)
      }
      let last =
        LastSync(at_ms: clock.monotonic_ms(), worked: result.is_ok(outcome))
      State(..state, last_sync: Some(last))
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

fn make(state: State, work: Work) -> Nil {
  let outcome = edition.make(state.database, work.config, work.now.date)
  log(outcome)
  case outcome {
    Ok(Nil) -> wisp.log_info("edition published")
    Error(_) -> Nil
  }
}

/// Then the edition stays as it is.
const max_story_tries = 5

/// An edition that came out while the AI was down gets its stories later.
fn retry_stories(state: State, work: Work) -> Nil {
  log({
    use troubles <- result.try(db.with(state.database, trouble.all))
    let waiting =
      list.any(troubles, fn(trouble) {
        trouble.topic == trouble.Stories
        && trouble.day == work.now.date
        && trouble.tries < max_story_tries
      })
    case waiting && option.is_some(work.config.ai) {
      True -> edition.remake(state.database, work.config, work.now.date, "news")
      False -> Ok(Nil)
    }
  })
}

fn log(outcome: Result(Nil, sqlight.Error)) -> Nil {
  case outcome {
    Ok(Nil) -> Nil
    Error(error) -> wisp.log_error("database: " <> error.message)
  }
}
