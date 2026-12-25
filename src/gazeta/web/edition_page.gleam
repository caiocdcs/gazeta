//// `/` and `/YYYY-MM-DD`: a day's edition.

import gazeta/article
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/edition
import gazeta/web.{type Context}
import gazeta/web/layout
import gazeta/web/panel_view
import gleam/http
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/calendar.{type Date}
import lustre/attribute.{class}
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
pub fn publish(req: Request, ctx: Context, config: Config) -> Response {
  use <- wisp.require_method(req, http.Post)
  let today = clock.now(config.general.timezone).date
  use Nil <- web.try_db(edition.make(ctx.database, config, today))
  wisp.redirect("/")
}

fn show(conn: Connection, config: Config, date: Date) -> Response {
  use entries <- web.try_db(edition.entries(conn, date))
  use #(before, after) <- web.try_db(edition.neighbours(conn, date))
  use #(articles, unread) <- web.try_db(article.count(conn, date))
  let site = config.general.title
  let panels = edition.arrange(entries, config, date)
  layout.page(long_date(date), site, [
    html.header([class("edition")], [
      html.h1([], [html.text(long_date(date))]),
      html.nav([], [
        day_link(before, "Previous day", "prev"),
        day_link(after, "Next day", "next"),
      ]),
    ]),
    case panels {
      [] ->
        html.p([class("empty")], [
          html.text("Nothing in this edition. "),
          html.a([attribute.href("/status")], [html.text("See why")]),
        ])
      _ ->
        html.div(
          [class("panels")],
          list.map(panels, fn(entry) { panel_view.view(entry.0, entry.1) }),
        )
    },
    finish_view(date, articles, unread),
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
  let site = config.general.title
  layout.page(site, site, [
    html.h1([], [html.text("No edition yet")]),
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
    publish_button("Make today's edition"),
  ])
}

pub fn publish_button(label: String) -> Element(a) {
  html.form([attribute.method("post"), attribute.action("/publish")], [
    html.button([], [html.text(label)]),
  ])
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
  |> string.append(", " <> int.to_string(date.day))
  |> string.append(" " <> calendar.month_to_string(date.month))
  |> string.append(" " <> int.to_string(date.year))
}
