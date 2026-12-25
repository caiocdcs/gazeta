//// `/status`: what today's panels gave, and why one is missing.

import gazeta/clock
import gazeta/config.{type Config}
import gazeta/edition.{type Entry, Failed, Fresh, Stale}
import gazeta/sync
import gazeta/web.{type Context}
import gazeta/web/edition_page
import gazeta/web/layout
import gleam/http
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

pub fn show(conn: Connection, config: Config) -> Response {
  let today = clock.now(config.general.timezone).date
  use entries <- web.try_db(edition.entries(conn, today))
  use published <- web.try_db(edition.is_published(conn, today))
  use synced <- web.try_db(sync.latest(conn))
  let site = config.general.title
  let stored = list.map(entries, view)
  let waiting =
    config.panels(config)
    |> list.filter(fn(panel) {
      !list.any(entries, fn(entry) { entry.id == panel.0 })
    })
    |> list.map(fn(panel) {
      row(panel.0, "", case panel.1 {
        Error(problems) -> edition.describe(problems)
        Ok(panel) ->
          case edition.is_shown(panel, today) {
            True -> "Nothing yet today"
            False -> "Not due today"
          }
      })
    })
  layout.page("Status", site, [
    html.h1([], [html.text("Status")]),
    html.p([], [
      html.text(case published {
        True -> "Today's edition is out."
        False ->
          "Today's edition comes out at "
          <> clock.time_text(config.general.publish_at)
          <> " ("
          <> config.general.timezone
          <> ")."
      }),
    ]),
    edition_page.publish_button(case published {
      True -> "Make it again"
      False -> "Make it now"
    }),
    reader_view(config, synced),
    html.table([class("status")], [
      html.thead([], [
        html.tr([], [
          html.th([], [html.text("Panel")]),
          html.th([], [html.text("Updated")]),
          html.th([], [html.text("Result")]),
        ]),
      ]),
      html.tbody([], list.append(stored, waiting)),
    ]),
  ])
}

/// POST /sync: syncs with the reader now.
pub fn sync(req: Request, ctx: Context, config: Config) -> Response {
  use <- wisp.require_method(req, http.Post)
  case config.reader {
    // The page shows how it went.
    Some(reader) -> {
      let _ = sync.run(ctx.database, reader.account)
      Nil
    }
    None -> Nil
  }
  wisp.redirect("/status")
}

fn reader_view(config: Config, synced: sync.Outcome) -> Element(a) {
  let last = case synced.succeeded_at {
    None -> "The feed reader has not synced yet."
    Some(time) -> {
      let at =
        clock.at(timestamp.from_unix_seconds(time), config.general.timezone)
      "The feed reader last synced at "
      <> clock.time_text(at.minutes)
      <> " on "
      <> edition_page.long_date(at.date)
      <> "."
    }
  }
  case config.reader {
    None -> element.none()
    Some(_) ->
      html.div([], [
        html.p([], [html.text(last)]),
        case synced.error {
          Some(error) -> layout.errors(["The latest sync failed: " <> error])
          None -> element.none()
        },
        html.form([attribute.method("post"), attribute.action("/sync")], [
          html.button([class("quiet")], [html.text("Sync now")]),
        ]),
      ])
  }
}

fn view(entry: Entry) -> Element(a) {
  row(entry.id, entry.updated_at, case entry.state {
    Fresh(_) -> "Fine"
    Stale(reason:, ..) -> "Failed, showing the last good one: " <> reason
    Failed(reason) -> "Failed: " <> reason
  })
}

fn row(id: String, updated: String, message: String) -> Element(a) {
  html.tr([], [
    html.th([attribute.scope("row")], [html.text(id)]),
    html.td([], [html.text(updated)]),
    html.td([], [html.text(message)]),
  ])
}
