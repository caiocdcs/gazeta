//// `/status`: what today's panels gave, and why one is missing.

import gazeta/activity.{
  type Activity, Fetching, Idle, Making, SummingUp, Syncing,
}
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/edition.{Failed, Fresh, Stale}
import gazeta/press
import gazeta/sync
import gazeta/trouble.{type Trouble}
import gazeta/web.{type Context}
import gazeta/web/edition_page
import gazeta/web/layout
import gazeta/web/live
import gleam/http
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import lustre/attribute.{type Attribute, class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

/// How today is going, in words.
pub type Report {
  Report(
    is_out: Bool,
    edition: String,
    reader: Option(Reader),
    troubles: List(String),
    panels: List(Row),
  )
}

pub type Reader {
  Reader(last: String, error: Option(String))
}

pub type Row {
  Row(id: String, updated: String, result: String)
}

pub fn show(conn: Connection, config: Config) -> Response {
  use report <- web.try_db(read(conn, config))
  layout.page("Status", layout.Status, config, [
    html.h1([], [html.text("Status")]),
    live.mount(
      "/status",
      view(report, Idle, on_make: attribute.none(), on_sync: attribute.none()),
    ),
  ])
}

/// POST /sync: syncs with the reader now.
pub fn sync(req: Request, ctx: Context) -> Response {
  use <- wisp.require_method(req, http.Post)
  ctx.ask(press.Sync(clock.monotonic_ms()))
  wisp.redirect("/status")
}

// --- Reading ----------------------------------------------------------------

pub fn read(conn: Connection, config: Config) -> Result(Report, sqlight.Error) {
  let zone = config.general.timezone
  let today = clock.now(zone).date
  use entries <- result.try(edition.entries(conn, today))
  use is_out <- result.try(edition.is_published(conn, today))
  use synced <- result.try(sync.latest(conn))
  use troubles <- result.map(trouble.all(conn))
  let made =
    list.map(entries, fn(entry) {
      Row(entry.id, time_of(entry.updated_at, zone), case entry.state {
        Fresh(_) -> "Fine"
        Stale(reason:, ..) -> "Failed, showing the last good one: " <> reason
        Failed(reason) -> "Failed: " <> reason
      })
    })
  let waiting =
    config.panels(config)
    |> list.filter(fn(panel) {
      !list.any(entries, fn(entry) { entry.id == panel.0 })
    })
    |> list.map(fn(panel) {
      Row(panel.0, "", case panel.1 {
        Error(problems) -> edition.describe(problems)
        Ok(panel) ->
          case edition.is_shown(panel, today) {
            True -> "Nothing yet today"
            False -> "Not due today"
          }
      })
    })
  Report(
    is_out:,
    edition: case is_out {
      True -> "Today's edition is out."
      False ->
        "Today's edition comes out at "
        <> clock.time_text(config.general.publish_at)
        <> " ("
        <> zone
        <> ")."
    },
    reader: option.map(config.reader, fn(_) {
      Reader(last: last_sync(synced, zone), error: synced.error)
    }),
    troubles: list.map(troubles, describe_trouble),
    panels: list.append(made, waiting)
      |> list.sort(fn(a, b) { string.compare(a.id, b.id) }),
  )
}

fn time_of(moment: String, zone: String) -> String {
  timestamp.parse_rfc3339(moment)
  |> result.map(fn(moment) { clock.time_text(clock.at(moment, zone).minutes) })
  |> result.unwrap(moment)
}

fn last_sync(synced: sync.Outcome, zone: String) -> String {
  case synced.succeeded_at {
    None -> "The feed reader has not synced yet."
    Some(time) -> {
      let at = clock.at(timestamp.from_unix_seconds(time), zone)
      "The feed reader last synced at "
      <> clock.time_text(at.minutes)
      <> " on "
      <> edition_page.long_date(at.date)
      <> "."
    }
  }
}

fn describe_trouble(trouble: Trouble) -> String {
  case trouble.topic {
    trouble.Summaries -> "Some articles have no summary yet: "
    trouble.Stories -> "The top stories are missing: "
    trouble.Announcement -> "The notification could not be sent: "
  }
  <> trouble.reason
}

// --- Showing ----------------------------------------------------------------

/// `on_make` and `on_sync` are for the live version; without them the forms
/// are sent.
pub fn view(
  report: Report,
  activity: Activity,
  on_make on_make: Attribute(a),
  on_sync on_sync: Attribute(a),
) -> Element(a) {
  let doing = describe_activity(activity)
  let is_busy = doing != None
  element.fragment([
    html.p([], [html.text(report.edition)]),
    edition_page.publish_button(
      case report.is_out {
        True -> "Make it again"
        False -> "Make it now"
      },
      on_make,
      is_busy,
    ),
    // Always there, so that a screen reader says it when it changes.
    html.p(
      [
        attribute.classes([#("working", True), #("idle", !is_busy)]),
        attribute.role("status"),
      ],
      [html.text(option.unwrap(doing, ""))],
    ),
    layout.errors(report.troubles),
    case report.reader {
      Some(reader) -> reader_view(reader, on_sync, is_busy)
      None -> element.none()
    },
    html.table([class("status")], [
      html.thead([], [
        html.tr([], [
          html.th([], [html.text("Panel")]),
          html.th([], [html.text("Updated")]),
          html.th([], [html.text("Result")]),
        ]),
      ]),
      html.tbody([], list.map(report.panels, row_view(_, activity))),
    ]),
  ])
}

pub fn describe_activity(activity: Activity) -> Option(String) {
  case activity {
    Idle | Fetching(0) | SummingUp(0) | Making([]) -> None
    Syncing -> Some("Getting news from the feed reader.")
    Fetching(1) -> Some("Fetching 1 article from its site.")
    Fetching(left) ->
      Some("Fetching " <> int.to_string(left) <> " articles from their sites.")
    SummingUp(1) -> Some("Summing up 1 article.")
    SummingUp(left) ->
      Some("Summing up " <> int.to_string(left) <> " articles.")
    Making(waiting) -> {
      let ids = string.join(waiting, ", ")
      Some("Making the edition. Still to come: " <> ids <> ".")
    }
  }
}

fn reader_view(
  reader: Reader,
  on_sync: Attribute(a),
  is_busy: Bool,
) -> Element(a) {
  html.div([], [
    html.p([], [html.text(reader.last)]),
    case reader.error {
      Some(error) -> layout.errors(["The latest sync failed: " <> error])
      None -> element.none()
    },
    html.form([attribute.method("post"), attribute.action("/sync"), on_sync], [
      html.button([class("quiet"), attribute.disabled(is_busy)], [
        html.text("Sync now"),
      ]),
    ]),
  ])
}

fn row_view(row: Row, activity: Activity) -> Element(a) {
  let result = case activity {
    Making(waiting) ->
      case list.contains(waiting, row.id) {
        True -> "Being made"
        False -> row.result
      }
    _ -> row.result
  }
  html.tr([], [
    html.th([attribute.scope("row")], [html.text(row.id)]),
    html.td([], [html.text(row.updated)]),
    html.td([], [html.text(result)]),
  ])
}
