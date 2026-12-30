//// `/` and `/YYYY-MM-DD`: a day's edition.

import gazeta/article
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/edition.{type Placed, Placed}
import gazeta/press
import gazeta/web.{type Context}
import gazeta/web/layout
import gazeta/web/live
import gazeta/web/panel_view
import gleam/http
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/calendar.{type Date}
import lustre/attribute.{type Attribute, class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

pub fn latest(conn: Connection, config: Config) -> Response {
  use date <- web.try_db(edition.latest(conn))
  case date {
    Some(date) -> show(conn, config, date)
    None -> welcome(config)
  }
}

pub fn day(conn: Connection, config: Config, date: Date) -> Response {
  use published <- web.try_db(edition.is_published(conn, date))
  case published {
    True -> show(conn, config, date)
    False -> wisp.not_found()
  }
}

/// POST /publish: makes today's edition now, or makes it again.
pub fn publish(req: Request, ctx: Context) -> Response {
  use <- wisp.require_method(req, http.Post)
  ctx.ask(press.MakeEdition(clock.monotonic_ms()))
  wisp.redirect("/status")
}

fn show(conn: Connection, config: Config, date: Date) -> Response {
  use entries <- web.try_db(edition.entries(conn, date))
  use number <- web.try_db(edition.number(conn, date))
  use #(before, after) <- web.try_db(edition.neighbours(conn, date))
  use #(articles, unread) <- web.try_db(article.count(conn, date))
  use version <- web.try_db(edition.version(conn, date))
  let stamp = case articles > 0 && unread == 0 {
    True -> stamp(date)
    False -> element.none()
  }
  layout.front(
    long_date(date),
    case after {
      None -> layout.Today
      Some(_) -> layout.Elsewhere
    },
    config,
    [stamp, dateline(number, date, before, after)],
    [
      case edition.arrange(entries, config, date) {
        [] ->
          html.p([class("empty")], [
            html.text("Nothing in this edition. "),
            html.a([attribute.href("/status")], [html.text("See why")]),
          ])
        panels ->
          element.fragment([
            panels_view(panels),
            // The status page only knows about today.
            case date == clock.now(config.general.timezone).date {
              True -> missing_view(edition.missing(entries, config, date))
              False -> element.none()
            },
          ])
      },
      finish_view(date, articles, unread),
      case after {
        None -> notice(Some(version))
        Some(_) -> element.none()
      },
    ],
  )
}

pub fn dateline(
  number: Int,
  date: Date,
  before: Option(Date),
  after: Option(Date),
) -> Element(a) {
  html.div([class("dateline")], [
    html.span([class("number")], [
      html.text("Number " <> int.to_string(number)),
    ]),
    html.h2([], [html.text(long_date(date))]),
    html.nav([attribute.attribute("aria-label", "Days")], [
      day_link(before, "Previous day", "prev"),
      day_link(after, "Next day", "next"),
    ]),
  ])
}

pub fn panels_view(panels: List(Placed)) -> Element(a) {
  html.div(
    [class("panels")],
    list.chunk(panels, fn(placed) { placed.is_wide }) |> list.flat_map(in_rows),
  )
}

fn missing_view(names: List(String)) -> Element(a) {
  case names {
    [] -> element.none()
    _ ->
      html.p([class("missing")], [
        html.text("Missing today: " <> string.join(names, ", ") <> ". "),
        html.a([attribute.href("/status")], [html.text("See why")]),
      ])
  }
}

/// Neighbouring narrow panels share a row.
fn in_rows(panels: List(Placed)) -> List(Element(a)) {
  let views =
    list.map(panels, fn(placed) { panel_view.view(placed.id, placed.panel) })
  case panels {
    [Placed(is_wide: False, ..), ..] -> [html.div([class("row")], views)]
    _ -> views
  }
}

/// Newspapers once carried a tax stamp; this one says you are done.
pub fn stamp(date: Date) -> Element(a) {
  let month = calendar.month_to_string(date.month) |> string.slice(0, 3)
  html.p([class("stamp")], [
    html.text("Read "),
    html.span([], [html.text(int.to_string(date.day) <> " " <> month)]),
  ])
}

/// POST /YYYY-MM-DD/finish: marks the edition's articles as read.
pub fn finish(req: Request, conn: Connection, date: Date) -> Response {
  use <- wisp.require_method(req, http.Post)
  use Nil <- web.try_db(article.finish(conn, date))
  wisp.redirect("/" <> calendar.to_rfc3339_full_date(date))
}

fn finish_view(date: Date, articles: Int, unread: Int) -> Element(a) {
  let day = "/" <> calendar.to_rfc3339_full_date(date)
  case articles, unread {
    0, _ -> element.none()
    _, 0 ->
      html.p([class("finished")], [
        html.text("That's all. You have finished this edition."),
      ])
    _, _ ->
      html.form(
        [
          class("finished"),
          attribute.method("post"),
          attribute.action(day <> "/finish"),
        ],
        [
          html.button([], [html.text("Finish this edition")]),
          html.small([], [
            html.text(case unread {
              1 -> "Marks 1 article as read, also in your reader."
              _ ->
                "Marks "
                <> int.to_string(unread)
                <> " articles as read, also in your reader."
            }),
          ]),
        ],
      )
  }
}

fn welcome(config: Config) -> Response {
  layout.front(config.general.title, layout.Today, config, [], [
    html.h2([], [html.text("No edition yet")]),
    html.p([], [
      html.text(
        "The first one comes out at "
        <> clock.time_text(config.general.publish_at)
        <> " ("
        <> config.general.timezone
        <> "). ",
      ),
      html.a([attribute.href("/settings")], [html.text("Add panels")]),
      html.text(" before then, or make it now."),
    ]),
    publish_button("Make today's edition", attribute.none(), False),
    notice(None),
  ])
}

pub fn publish_button(
  label: String,
  on_submit: Attribute(a),
  is_busy: Bool,
) -> Element(a) {
  html.form(
    [attribute.method("post"), attribute.action("/publish"), on_submit],
    [html.button([attribute.disabled(is_busy)], [html.text(label)])],
  )
}

/// Says when there is something newer than what the page shows.
fn notice(shown: Option(edition.Version)) -> Element(a) {
  let path = case shown {
    None -> ""
    Some(edition.Version(date:, changed_at:)) ->
      "/" <> calendar.to_rfc3339_full_date(date) <> "/" <> changed_at
  }
  live.mount("/edition" <> path, element.none())
}

fn day_link(date: Option(Date), label: String, rel: String) -> Element(a) {
  case date {
    None -> element.none()
    Some(date) ->
      html.a(
        [
          attribute.href("/" <> calendar.to_rfc3339_full_date(date)),
          attribute.rel(rel),
        ],
        [html.text(label)],
      )
  }
}

/// "Thursday, 24 December 2026"
pub fn long_date(date: Date) -> String {
  calendar.day_of_week(date)
  |> string.inspect
  |> string.append(", " <> clock.date_text(date))
}
