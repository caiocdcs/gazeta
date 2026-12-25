//// `/status`: what today's panels gave, and why one is missing.

import gazeta/clock
import gazeta/config.{type Config}
import gazeta/edition.{type Entry, Failed, Fresh, Stale}
import gazeta/web
import gazeta/web/edition_page
import gazeta/web/layout
import gleam/list
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Response}

pub fn show(conn: Connection, config: Config) -> Response {
  let today = clock.now(config.general.timezone).date
  use entries <- web.try_db(edition.entries(conn, today))
  use published <- web.try_db(edition.is_published(conn, today))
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
