//// The frame every page shares.

import gazeta/config.{type Config, type Mode, Appearance, Dark, Light, System}
import gazeta/theme
import gleam/list
import lustre/attribute.{attribute as attr, class}
import lustre/element.{type Element}
import lustre/element/html
import wisp.{type Response}

pub fn page(
  title: String,
  config: Config,
  content: List(Element(a)),
) -> Response {
  document(title, config, "inside", [
    html.header([class("site")], [
      html.a([class("site-name"), attribute.href("/")], [
        html.text(config.general.title),
      ]),
      navigation(),
    ]),
    html.main([], content),
  ])
}

/// A front page: the paper's name across the top, then `dateline`.
pub fn front(
  title: String,
  config: Config,
  dateline: List(Element(a)),
  content: List(Element(a)),
) -> Response {
  document(title, config, "front", [
    navigation(),
    html.header([class("masthead")], [
      html.h1([], [html.text(config.general.title)]),
      ..dateline
    ]),
    html.main([], content),
    mode_switch(config.appearance.mode),
  ])
}

/// A page without navigation, for before signing in.
pub fn bare_page(
  title: String,
  config: Config,
  content: List(Element(a)),
) -> Response {
  document(title, config, "bare", [html.main([], content)])
}

fn navigation() -> Element(a) {
  html.nav([class("pages"), attr("aria-label", "Pages")], [
    html.a([attribute.href("/saved")], [html.text("Saved")]),
    html.a([attribute.href("/feeds")], [html.text("Feeds")]),
    html.a([attribute.href("/settings")], [html.text("Settings")]),
    html.a([attribute.href("/status")], [html.text("Status")]),
  ])
}

fn mode_switch(current: Mode) -> Element(a) {
  let button = fn(mode, label) {
    html.button(
      [
        attr("formaction", "?mode=" <> config.mode_name(mode)),
        attr("aria-pressed", case mode == current {
          True -> "true"
          False -> "false"
        }),
      ],
      [html.text(label)],
    )
  }
  html.form(
    [
      class("mode"),
      attribute.id("mode"),
      attribute.method("post"),
      attr("aria-label", "Light or dark"),
    ],
    [
      button(Light, "Light"),
      button(Dark, "Dark"),
      button(System, "As the device"),
    ],
  )
}

fn document(
  title: String,
  config: Config,
  kind: String,
  body: List(Element(a)),
) -> Response {
  let site = config.general.title
  let title = case title == site {
    True -> site
    False -> title <> " · " <> site
  }
  let Appearance(theme:, mode:) = config.appearance
  let stylesheet = fn(address) {
    html.link([attribute.rel("stylesheet"), attribute.href(address)])
  }
  html.html([attr("lang", "en"), attr("data-mode", config.mode_name(mode))], [
    html.head([], [
      html.meta([attr("charset", "utf-8")]),
      html.meta([
        attribute.name("viewport"),
        attr("content", "width=device-width, initial-scale=1"),
      ]),
      // Known before the stylesheets, so a dark page never flashes white.
      html.meta([
        attribute.name("color-scheme"),
        attr("content", case mode {
          System -> "light dark"
          Light -> "light"
          Dark -> "dark"
        }),
      ]),
      html.title([], title),
      stylesheet("/static/base.css"),
      stylesheet(theme.stylesheet(theme)),
      html.script(
        [attribute.src("/static/keys.js"), attribute.type_("module")],
        "",
      ),
    ]),
    html.body([class(kind)], body),
  ])
  |> element.to_document_string
  |> wisp.html_response(200)
}

pub fn errors(messages: List(String)) -> Element(a) {
  case messages {
    [] -> element.none()
    _ ->
      html.ul(
        [class("errors"), attribute.role("alert")],
        list.map(messages, fn(message) { html.li([], [html.text(message)]) }),
      )
  }
}
