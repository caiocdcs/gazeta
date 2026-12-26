//// `/settings/appearance/<theme>`: a page with one of everything, to judge a
//// theme by, whether or not it is the one in use.

import gazeta/config.{type Config, Appearance}
import gazeta/edition
import gazeta/panel.{
  type Display, type Item, Cards, Item, Link, Listed, Panel, Paragraphs, Picture,
  Rows, Stats,
}
import gazeta/web/edition_page
import gazeta/web/layout
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/time/calendar.{Date}
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html
import wisp.{type Response}

const day = Date(2026, calendar.March, 14)

pub fn preview(config: Config, name: String) -> Response {
  let shown =
    config.Config(
      ..config,
      appearance: Appearance(..config.appearance, theme: name),
    )
  let dateline = edition_page.dateline(12, day, Some(day), Some(day))
  // Drawn from the list of displays, so a new one can't be forgotten.
  let panels =
    list.map(panel.displays, fn(display) {
      edition.place(
        panel.display_name(display),
        sample(display),
        config.Automatic,
      )
    })
    |> list.sort(fn(a, b) { bool_order(a.is_wide, b.is_wide) })
  layout.front(
    name,
    layout.Settings,
    shown,
    [edition_page.stamp(day), dateline],
    [
      choose(config, name),
      edition_page.panels_view(panels),
      article(),
      form(),
    ],
  )
}

/// Narrow ones first, so that they share a row.
fn bool_order(a: Bool, b: Bool) {
  case a, b {
    False, True -> order.Lt
    True, False -> order.Gt
    _, _ -> order.Eq
  }
}

fn choose(config: Config, name: String) -> Element(a) {
  let is_locked = config.is_locked(config, ["appearance", "theme"])
  html.form(
    [
      class("actions"),
      attribute.method("post"),
      attribute.action("/settings/appearance"),
    ],
    [
      html.a([class("button"), attribute.href("/settings/appearance")], [
        html.text("Back to settings"),
      ]),
      case name == config.appearance.theme, is_locked {
        False, False ->
          html.button([attribute.name("theme"), attribute.value(name)], [
            html.text("Use this theme"),
          ])
        _, _ -> element.none()
      },
    ],
  )
}

fn sample(display: Display) {
  let #(title, items) = case display {
    Paragraphs -> #("A text", [
      Item(
        ..titled("Madrugada"),
        text: Some("The hours between midnight and dawn."),
      ),
    ])
    Stats -> #("Some figures", [
      Item(..titled("Rain"), value: Some("8° – 15°"), text: Some("Paris")),
      Item(..titled("Backups"), value: Some("12 of 12")),
    ])
    Picture -> #("A picture", [
      Item(
        ..titled("The hills in March"),
        image: Some(picture),
        source: Some("A photographer"),
      ),
    ])
    Cards -> #(
      "Cards",
      list.map(["One year ago", "Three years ago", "Nine years ago"], fn(title) {
        Item(..titled(title), image: Some(picture), text: Some("12 photos"))
      }),
    )
    Rows -> #("A table", [
      Item(..titled("Disk"), text: Some("tank"), value: Some("61%")),
      Item(..titled("Certificate"), text: Some("renewed"), value: Some("ok")),
    ])
    Listed -> #("A list", listed())
  }
  Panel(title:, display:, link: None, items:)
}

fn listed() -> List(Item) {
  let links = [Link("The Daily Wire", "#"), Link("City Desk", "#")]
  let reading = Some("Worth reading")
  [
    Item(
      ..titled("The main item is large and takes the place of the title"),
      text: Some(text),
      links:,
      lead: True,
    ),
    Item(..titled("Libraries lend out seeds"), text: Some(text), links:),
    Item(..titled("The old observatory opens again"), text: Some(text), links:),
    Item(
      ..titled("What the frost leaves"),
      text: Some(text),
      source: Some("A small garden"),
      group: reading,
    ),
    Item(
      ..titled("A quieter editor"),
      text: Some(text),
      source: Some("Notes on tools"),
      group: reading,
    ),
    ..list.map(
      [
        "Ferry strike called off an hour before midnight",
        "Coastal road closed until Tuesday",
        "Museums stay open late",
      ],
      fn(title) {
        Item(..titled(title), source: Some("City Desk"), group: Some("World"))
      },
    )
  ]
}

fn titled(title: String) -> Item {
  Item(..panel.empty_item(), title: Some(title), url: Some("#"))
}

const picture = "/static/sample.svg"

const text =
  "Repairs to the roof took four winters. The telescope still turns by hand, and volunteers will show how on the first Friday of each month. Bring a coat, since the dome stays open."

fn article() -> Element(a) {
  html.article([class("article")], [
    html.h1([], [html.text("An article")]),
    html.p([class("source")], [html.text("A small garden, 14 March 2026")]),
    html.div([class("summary")], [
      html.h2([], [html.text("In short")]),
      html.p([], [html.text("Its summary, when there is one.")]),
    ]),
    html.div([class("body")], [
      html.p([], [
        html.text(text <> " "),
        html.a([attribute.href("#")], [html.text("A link in the text")]),
        html.text("."),
      ]),
      html.blockquote([], [html.text("Something worth quoting.")]),
      html.pre([], [html.text("let paper = \"some code\"")]),
    ]),
  ])
}

fn form() -> Element(a) {
  html.div([], [
    html.h2([], [html.text("A form")]),
    layout.errors(["Something to put right"]),
    html.label([], [
      html.text("A field"),
      html.input([attribute.value("What was typed")]),
      html.small([], [html.text("What it is for")]),
    ]),
    html.div([class("actions")], [
      html.button([attribute.type_("button")], [html.text("Save")]),
      html.button([attribute.type_("button"), class("quiet")], [
        html.text("Test"),
      ]),
      html.button([attribute.type_("button"), class("quiet danger")], [
        html.text("Remove"),
      ]),
    ]),
  ])
}
