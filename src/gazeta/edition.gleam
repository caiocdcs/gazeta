//// The day's edition: collecting its panels, putting them in order and
//// publishing it. A panel that fails never holds up the others.

import gazeta/activity.{type Change}
import gazeta/article
import gazeta/clock
import gazeta/config.{type Config, type PanelConfig, Collected, Pushed}
import gazeta/db
import gazeta/image
import gazeta/panel.{type Job, type Panel, Job, Panel}
import gazeta/settings
import gazeta/together
import gazeta/trouble
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}
import sqlight.{type Connection}

/// What is stored of one panel for one day.
pub type Entry {
  Entry(id: String, state: State, updated_at: String)
}

pub type State {
  Fresh(Panel)
  /// The latest attempt failed; this is the last good one.
  Stale(panel: Panel, reason: String)
  Failed(reason: String)
}

/// A panel as the page shows it.
pub type Placed {
  Placed(id: String, panel: Panel, is_wide: Bool)
}

/// Longest wait for one panel. Telling the top stories takes minutes with a
/// slow model.
const panel_timeout_ms = 1_200_000

// --- Making -----------------------------------------------------------------

/// Collects every panel due on `date`, all at once, then publishes.
pub fn make(
  database: String,
  config: Config,
  date: Date,
  tell: fn(Change) -> Nil,
) -> Result(Nil, sqlight.Error) {
  use Nil <- result.try(
    db.with(database, article.assign(_, date, clock.unix_now())),
  )
  use Nil <- result.try(collect(
    database,
    config,
    date,
    config.panels(config),
    tell,
  ))
  use conn <- db.with(database)
  publish(conn, date)
}

/// Makes some panels again, in an edition that is out.
pub fn remake(
  database: String,
  config: Config,
  date: Date,
  ids: List(String),
  tell: fn(Change) -> Nil,
) -> Result(Nil, sqlight.Error) {
  config.panels(config)
  |> list.filter(fn(entry) { list.contains(ids, entry.0) })
  |> collect(database, config, date, _, tell)
}

/// The panels of an edition that failed, or that it should have by now. What
/// went wrong may be over.
pub fn broken(
  entries: List(Entry),
  config: Config,
  date: Date,
) -> List(String) {
  list.filter_map(config.panels(config), fn(declared) {
    let #(id, panel) = declared
    let is_ours = case panel {
      Ok(panel) ->
        case is_shown(panel, date), panel.source {
          True, Collected(_) -> True
          True, Pushed | False, _ -> False
        }
      // Trying again won't mend its settings.
      Error(_) -> False
    }
    let is_fine =
      list.any(entries, fn(entry) {
        case entry.state {
          Fresh(_) -> entry.id == id
          Stale(..) | Failed(_) -> False
        }
      })
    case is_ours && !is_fine {
      True -> Ok(id)
      False -> Error(Nil)
    }
  })
}

/// Each panel is stored as soon as it is there, so that one that takes long
/// doesn't hold up the rest.
fn collect(
  database: String,
  config: Config,
  date: Date,
  panels: List(#(String, Result(PanelConfig, List(settings.Problem)))),
  tell: fn(Change) -> Nil,
) -> Result(Nil, sqlight.Error) {
  let work = list.filter_map(panels, due(_, database, config, date))
  tell(activity.Began(activity.Making(list.map(work, pair.first))))
  use before <- result.try(db.with(database, entries(_, date)))
  let store = fn(id, outcome) {
    let outcome = result.try(outcome, panel.check)
    trouble.log_change("panel " <> id, known_problem(before, id), outcome)
    use conn <- db.with(database)
    save(conn, date, id, outcome)
  }
  let outcomes =
    list.map(work, fn(entry) {
      let #(id, collect) = entry
      fn() {
        let stored = store(id, collect())
        tell(activity.PanelDone(id))
        stored
      }
    })
    |> together.run(panel_timeout_ms)
  list.zip(work, outcomes)
  |> list.try_each(fn(entry) {
    case entry.1 {
      Ok(stored) -> stored
      Error(reason) -> store(entry.0.0, Error(reason))
    }
  })
}

fn known_problem(entries: List(Entry), id: String) -> Option(String) {
  case list.find(entries, fn(entry) { entry.id == id }) {
    Ok(Entry(state: Failed(reason), ..))
    | Ok(Entry(state: Stale(reason:, ..), ..)) -> Some(reason)
    Ok(Entry(state: Fresh(_), ..)) | Error(Nil) -> None
  }
}

/// The work a declared panel needs on `date`, if any. One whose settings are
/// wrong fails with them, so that the status page can say so.
fn due(
  entry: #(String, Result(PanelConfig, List(settings.Problem))),
  database: String,
  config: Config,
  date: Date,
) -> Result(#(String, fn() -> Result(Panel, String)), Nil) {
  let #(id, panel) = entry
  case panel {
    Error(problems) -> Ok(#(id, fn() { Error(describe(problems)) }))
    Ok(panel) ->
      case is_shown(panel, date), panel.source {
        True, Collected(collect) ->
          Ok(#(id, fn() { collect(job(database, config, id, date)) }))
        True, Pushed | False, _ -> Error(Nil)
      }
  }
}

pub fn describe(problems: List(settings.Problem)) -> String {
  list.map(problems, settings.describe) |> string.join("; ")
}

pub fn job(database: String, config: Config, id: String, date: Date) -> Job {
  Job(
    id:,
    date:,
    timezone: config.general.timezone,
    database:,
    ai: config.ai,
    reader: option.map(config.reader, fn(reader) { reader.account }),
  )
}

/// Stores what a panel gave. A failure keeps the day's last good answer.
pub fn save(
  conn: Connection,
  date: Date,
  id: String,
  outcome: Result(Panel, String),
) -> Result(Nil, sqlight.Error) {
  let key = [
    sqlight.text(calendar.to_rfc3339_full_date(date)),
    sqlight.text(id),
  ]
  case result.try(outcome, panel.check) {
    Ok(panel) -> {
      // Together, or its images could be forgotten before it is there.
      use <- db.write_transaction(conn)
      use panel <- result.try(image.store(conn, panel))
      db.run(
        conn,
        "INSERT INTO panels (date, id, content) VALUES (?, ?, ?)
         ON CONFLICT (date, id) DO UPDATE SET
           content = excluded.content, error = NULL,
           updated_at = excluded.updated_at",
        list.append(key, [
          sqlight.text(json.to_string(panel.to_json(panel))),
        ]),
      )
    }
    Error(reason) ->
      db.run(
        conn,
        "INSERT INTO panels (date, id, error) VALUES (?, ?, ?)
         ON CONFLICT (date, id) DO UPDATE SET
           error = excluded.error, updated_at = excluded.updated_at",
        list.append(key, [sqlight.text(reason)]),
      )
  }
}

pub fn publish(conn: Connection, date: Date) -> Result(Nil, sqlight.Error) {
  db.run(
    conn,
    "INSERT INTO editions (date, number)
     VALUES (?, (SELECT coalesce(max(number), 0) + 1 FROM editions))
     ON CONFLICT (date) DO NOTHING",
    [sqlight.text(calendar.to_rfc3339_full_date(date))],
  )
}

/// Whether the edition of `now`'s day should be made: its time has come and
/// it isn't there yet. One missed while the app was down is made late.
pub fn is_due(now: clock.Now, publish_at: Int, published: Bool) -> Bool {
  !published && now.minutes >= publish_at
}

// --- Reading ----------------------------------------------------------------

pub fn entries(
  conn: Connection,
  date: Date,
) -> Result(List(Entry), sqlight.Error) {
  let row = {
    use id <- decode.field(0, decode.string)
    use content <- decode.field(1, decode.optional(decode.string))
    use error <- decode.field(2, decode.optional(decode.string))
    use updated_at <- decode.field(3, decode.string)
    decode.success(Entry(id:, state: state(content, error), updated_at:))
  }
  sqlight.query(
    "SELECT id, content, error, updated_at FROM panels
     WHERE date = ? ORDER BY rowid",
    on: conn,
    with: [sqlight.text(calendar.to_rfc3339_full_date(date))],
    expecting: row,
  )
}

fn state(content: Option(String), error: Option(String)) -> State {
  let content = option.map(content, panel.from_json)
  case content, error {
    Some(Ok(panel)), None -> Fresh(panel)
    Some(Ok(panel)), Some(reason) -> Stale(panel:, reason:)
    _, Some(reason) -> Failed(reason)
    // Written by a version with other rules, since only good ones are saved.
    Some(Error(reason)), None -> Failed(reason)
    None, None -> Failed("nothing was stored")
  }
}

/// The panels to show for a day, in order and with their titles.
pub fn arrange(
  entries: List(Entry),
  config: Config,
  date: Date,
) -> List(Placed) {
  entries
  |> list.filter_map(fn(entry) {
    use panel <- result.try(content(entry.state))
    case config.panel(config, entry.id) {
      Ok(Ok(declared)) ->
        case is_shown(declared, date) {
          True -> {
            let title = option.unwrap(declared.options.title, panel.title)
            let shown = Panel(..panel, title:)
            Ok(#(entry.id, place(entry.id, shown, declared.options.width)))
          }
          False -> Error(Nil)
        }
      // Pushed without being declared, or its settings broke since.
      Ok(Error(_)) | Error(Nil) ->
        Ok(#(entry.id, place(entry.id, panel, config.Automatic)))
    }
  })
  // Not in the order they were done, which differs every day.
  |> order(list.append(
    config.general.layout,
    list.map(config.panels(config), pair.first),
  ))
  |> list.map(fn(entry) { entry.1 })
}

/// What an edition should show but can't, by the title it was given or its
/// id. The page says so: a panel that is silently gone looks like good news.
pub fn missing(
  entries: List(Entry),
  config: Config,
  date: Date,
) -> List(String) {
  let panels = config.panels(config)
  list.filter_map(entries, fn(entry) {
    case entry.state, list.key_find(panels, entry.id) {
      Failed(_), Ok(Ok(declared)) ->
        case is_shown(declared, date) {
          True -> Ok(option.unwrap(declared.options.title, entry.id))
          False -> Error(Nil)
        }
      Failed(_), Ok(Error(_)) -> Ok(entry.id)
      // No longer declared.
      Failed(_), Error(Nil) | Fresh(_), _ | Stale(..), _ -> Error(Nil)
    }
  })
  |> list.sort(string.compare)
}

fn content(state: State) -> Result(Panel, Nil) {
  case state {
    Fresh(panel) | Stale(panel:, ..) -> Ok(panel)
    Failed(_) -> Error(Nil)
  }
}

/// Entries named in `layout` first, in its order, then the others as
/// they came.
pub fn order(
  entries: List(#(String, a)),
  layout: List(String),
) -> List(#(String, a)) {
  let placed =
    list.unique(layout)
    |> list.filter_map(fn(id) {
      list.key_find(entries, id) |> result.map(fn(found) { #(id, found) })
    })
  let rest = list.filter(entries, fn(entry) { !list.contains(layout, entry.0) })
  list.append(placed, rest)
}

/// A panel at the width it was given, or the usual one for its display.
pub fn place(id: String, panel: Panel, width: config.Width) -> Placed {
  let is_wide = case width, panel.display {
    config.Wide, _ -> True
    config.Narrow, _ -> False
    config.Automatic, panel.Listed -> !is_short(panel.items)
    config.Automatic, panel.Cards | config.Automatic, panel.Rows -> True
    config.Automatic, _ -> False
  }
  Placed(id:, panel:, is_wide:)
}

/// A few entries with little to read, such as the appointments of a day.
fn is_short(items: List(panel.Item)) -> Bool {
  list.length(items) <= 6
  && list.all(items, fn(item) {
    item.group == None
    && item.links == []
    && !item.lead
    && string.length(option.unwrap(item.text, "")) <= 60
  })
}

pub fn is_shown(panel: PanelConfig, date: Date) -> Bool {
  let options = panel.options
  options.enabled
  && {
    options.days == []
    || list.contains(options.days, calendar.day_of_week(date))
  }
}

pub fn is_published(
  conn: Connection,
  date: Date,
) -> Result(Bool, sqlight.Error) {
  one_date(conn, "SELECT date FROM editions WHERE date = ?", [date])
  |> result.map(option.is_some)
}

/// Whether the edition is out and nobody was told yet.
pub fn is_unannounced(
  conn: Connection,
  date: Date,
) -> Result(Bool, sqlight.Error) {
  one_date(
    conn,
    "SELECT date FROM editions WHERE date = ? AND announced_at IS NULL",
    [date],
  )
  |> result.map(option.is_some)
}

pub fn set_announced(
  conn: Connection,
  date: Date,
) -> Result(Nil, sqlight.Error) {
  db.run(
    conn,
    "UPDATE editions SET announced_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
     WHERE date = ?",
    [sqlight.text(calendar.to_rfc3339_full_date(date))],
  )
}

pub fn latest(conn: Connection) -> Result(Option(Date), sqlight.Error) {
  one_date(conn, "SELECT date FROM editions ORDER BY date DESC LIMIT 1", [])
}

/// Which edition a page shows, to tell when there is a newer one.
pub type Version {
  Version(date: Date, changed_at: String)
}

pub fn latest_version(
  conn: Connection,
) -> Result(Option(Version), sqlight.Error) {
  use date <- result.try(latest(conn))
  case date {
    None -> Ok(None)
    Some(date) -> version(conn, date) |> result.map(Some)
  }
}

/// A panel that only failed again doesn't count as a change.
pub fn version(conn: Connection, date: Date) -> Result(Version, sqlight.Error) {
  sqlight.query(
    "SELECT coalesce(max(updated_at), '') FROM panels
     WHERE date = ? AND error IS NULL",
    on: conn,
    with: [sqlight.text(calendar.to_rfc3339_full_date(date))],
    expecting: decode.at([0], decode.string),
  )
  |> result.map(fn(rows) {
    Version(date:, changed_at: list.first(rows) |> result.unwrap(""))
  })
}

/// The published days right before and after `date`.
pub fn neighbours(
  conn: Connection,
  date: Date,
) -> Result(#(Option(Date), Option(Date)), sqlight.Error) {
  use before <- result.try(
    one_date(
      conn,
      "SELECT date FROM editions WHERE date < ? ORDER BY date DESC LIMIT 1",
      [date],
    ),
  )
  use after <- result.map(
    one_date(
      conn,
      "SELECT date FROM editions WHERE date > ? ORDER BY date LIMIT 1",
      [date],
    ),
  )
  #(before, after)
}

/// Which edition this is, counting from the first.
pub fn number(conn: Connection, date: Date) -> Result(Int, sqlight.Error) {
  sqlight.query(
    "SELECT number FROM editions WHERE date = ?",
    on: conn,
    with: [sqlight.text(calendar.to_rfc3339_full_date(date))],
    expecting: decode.at([0], decode.int),
  )
  |> result.map(fn(rows) { list.first(rows) |> result.unwrap(0) })
}

fn one_date(
  conn: Connection,
  sql: String,
  arguments: List(Date),
) -> Result(Option(Date), sqlight.Error) {
  sqlight.query(
    sql,
    on: conn,
    with: list.map(arguments, fn(date) {
      sqlight.text(calendar.to_rfc3339_full_date(date))
    }),
    expecting: decode.at([0], decode.string),
  )
  |> result.map(fn(rows) {
    list.first(rows)
    |> result.try(calendar.parse_rfc3339_full_date)
    |> option.from_result
  })
}
