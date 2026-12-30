//// Everything that happens on its own: syncs with the reader, and makes the
//// edition when its time comes. Checks twice a minute, so an edition missed
//// while the app was down comes out at the next start.

import gazeta/activity.{type Change, Began, Idle, Syncing}
import gazeta/announcement
import gazeta/article
import gazeta/clock
import gazeta/config.{type Boot, type Config}
import gazeta/db
import gazeta/edition
import gazeta/enrich
import gazeta/retention
import gazeta/sync
import gazeta/trouble
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string
import sqlight
import wisp

pub type Message {
  /// Look at what is due.
  Check
  /// Asked for in the UI, with when. What was asked while the same was being
  /// done is done already.
  Sync(asked_ms: Int)
  MakeEdition(asked_ms: Int)
}

type State {
  State(
    boot: Boot,
    database: String,
    self: Subject(Message),
    tell: fn(Change) -> Nil,
    last_sync: Option(LastSync),
    /// When an edition was last made or mended.
    last_made: Option(Int),
    /// When telling that the edition is out was last tried.
    last_told: Option(Int),
  )
}

pub type LastSync {
  LastSync(at_ms: Int, worked: Bool)
}

/// What one look at the database says needs doing.
type Work {
  Work(
    config: Config,
    now: clock.Now,
    published: Bool,
    edition_due: Bool,
    unsent: Bool,
  )
}

const first_check_ms = 2000

const interval_ms = 30_000

/// The name lets a restarted press be reached through the same subject.
pub fn start(
  boot: Boot,
  database: String,
  tell: fn(Change) -> Nil,
  name: process.Name(Message),
) -> Result(actor.Started(Subject(Message)), actor.StartError) {
  actor.new_with_initialiser(1000, fn(self) {
    process.send_after(self, first_check_ms, Check)
    // In case the last one ended halfway.
    tell(Began(Idle))
    State(
      boot:,
      database:,
      self:,
      tell:,
      last_sync: None,
      last_made: None,
      last_told: None,
    )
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
    Ok(work) -> {
      let state = case message {
        Check -> do_what_is_due(state, work)
        Sync(asked_ms) ->
          case
            is_after(asked_ms, option.map(state.last_sync, fn(s) { s.at_ms }))
          {
            True -> sync(state, work.config) |> mend(work)
            False -> state
          }
        MakeEdition(asked_ms) ->
          case is_after(asked_ms, state.last_made) {
            True -> sync(state, work.config) |> make(work)
            False -> state
          }
      }
      announce(state, work)
    }
  }
  state.tell(Began(Idle))
  case message {
    Check -> {
      process.send_after(state.self, interval_ms, Check)
      Nil
    }
    Sync(_) | MakeEdition(_) -> Nil
  }
  actor.continue(state)
}

fn is_after(asked_ms: Int, done_ms: Option(Int)) -> Bool {
  case done_ms {
    None -> True
    Some(done_ms) -> asked_ms > done_ms
  }
}

fn do_what_is_due(state: State, work: Work) -> State {
  // First, so that the edition has the latest news.
  let synced = sync_if_due(state, work)
  let works_again = has_synced(synced) && !has_synced(state)
  case work.edition_due, work.published {
    True, _ -> make(synced, work)
    False, True ->
      case works_again || is_mend_due(synced.last_made, clock.monotonic_ms()) {
        True -> mend(synced, work)
        False -> synced
      }
    False, False -> synced
  }
}

fn has_synced(state: State) -> Bool {
  case state.last_sync {
    Some(LastSync(worked:, ..)) -> worked
    None -> False
  }
}

const mend_interval_ms = 900_000

pub fn is_mend_due(last_made: Option(Int), now_ms: Int) -> Bool {
  case last_made {
    None -> True
    Some(at_ms) -> now_ms - at_ms >= mend_interval_ms
  }
}

/// Does what was asked for at once, without a running press.
pub fn perform(boot: Boot, database: String, message: Message) -> Nil {
  let state =
    State(
      boot:,
      database:,
      self: process.new_subject(),
      tell: fn(_) { Nil },
      last_sync: None,
      last_made: None,
      last_told: None,
    )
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
  Work(config:, now:, published:, edition_due:, unsent:)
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
      state.tell(Began(Syncing))
      let known = case db.with(state.database, sync.latest) {
        Ok(latest) -> latest.error
        Error(_) -> None
      }
      let outcome = sync.run(state.database, reader.account)
      trouble.log_change("sync", known, outcome)
      case outcome {
        Ok(Nil) -> log(enrich.run(state.database, config, state.tell))
        Error(_) -> Nil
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

fn make(state: State, work: Work) -> State {
  let #(database, today) = #(state.database, work.now.date)
  let started = clock.monotonic_ms()
  let outcome = {
    use Nil <- result.try(edition.make(database, work.config, today, state.tell))
    db.with(database, edition.entries(_, today))
  }
  case outcome {
    Ok(entries) -> {
      let seconds = { clock.monotonic_ms() - started } / 1000
      wisp.log_info(describe_made(entries, seconds))
      // Now, as the newest edition is there and carries the number on.
      case work.config.general.keep_days {
        Some(days) ->
          case retention.prune(database, days, today) {
            Ok(pruned) -> log_pruned(pruned)
            Error(error) -> log(Error(error))
          }
        None -> Nil
      }
    }
    Error(error) -> log(Error(error))
  }
  State(..state, last_made: Some(clock.monotonic_ms()))
}

/// "edition published in 14 s, panels: 11, failed: 1"
pub fn describe_made(entries: List(edition.Entry), seconds: Int) -> String {
  let failed =
    list.count(entries, fn(entry) {
      case entry.state {
        edition.Failed(_) | edition.Stale(..) -> True
        edition.Fresh(_) -> False
      }
    })
  "edition published in "
  <> int.to_string(seconds)
  <> " s, panels: "
  <> int.to_string(list.length(entries))
  <> ", failed: "
  <> int.to_string(failed)
}

fn log_pruned(pruned: retention.Pruned) -> Nil {
  let retention.Pruned(editions:, articles:, images:) = pruned
  case editions + articles + images {
    0 -> Nil
    _ ->
      wisp.log_info(
        "deleted what is older than keep_days, editions: "
        <> int.to_string(editions)
        <> ", articles: "
        <> int.to_string(articles)
        <> ", images: "
        <> int.to_string(images),
      )
  }
}

/// Says once that today's edition is out. When that fails, it is tried again
/// at the pace of mending.
fn announce(state: State, work: Work) -> State {
  let now = clock.monotonic_ms()
  case work.config.ntfy {
    Some(ntfy) -> {
      let #(database, today) = #(state.database, work.now.date)
      case db.with(database, edition.is_unannounced(_, today)) {
        Ok(True) ->
          case is_mend_due(state.last_told, now) {
            True -> {
              announcement.send(
                database,
                work.config,
                ntfy,
                state.boot.public_url,
                today,
              )
              |> log
              State(..state, last_told: Some(now))
            }
            False -> state
          }
        Ok(False) -> State(..state, last_told: None)
        Error(error) -> {
          log(Error(error))
          state
        }
      }
    }
    None -> state
  }
}

/// Then the edition stays as it is.
const max_story_tries = 5

/// Tries again what is missing from today's edition, if it is out.
fn mend(state: State, work: Work) -> State {
  let #(database, config, today) = #(state.database, work.config, work.now.date)
  log({
    use <- bool.guard(!work.published, Ok(Nil))
    use entries <- result.try(db.with(database, edition.entries(_, today)))
    use troubles <- result.try(db.with(database, trouble.all))
    let stories_wait =
      option.is_some(config.ai)
      && list.any(troubles, fn(trouble) {
        trouble.topic == trouble.Stories
        && trouble.day == today
        && trouble.tries < max_story_tries
      })
    let without_stories = case stories_wait {
      True ->
        list.filter_map(config.panels(config), fn(panel) {
          case panel {
            #(id, Ok(panel)) if panel.options.kind == "news" -> Ok(id)
            _ -> Error(Nil)
          }
        })
      False -> []
    }
    case
      list.append(edition.broken(entries, config, today), without_stories)
      |> list.unique
    {
      [] -> Ok(Nil)
      ids -> {
        wisp.log_debug("trying again: " <> string.join(ids, ", "))
        edition.remake(database, config, today, ids, state.tell)
      }
    }
  })
  State(..state, last_made: Some(clock.monotonic_ms()))
}

fn log(outcome: Result(Nil, sqlight.Error)) -> Nil {
  case outcome {
    Ok(Nil) -> Nil
    Error(error) -> wisp.log_error("database: " <> error.message)
  }
}
