//// The frame every page shares.

import gazeta/config.{type Config, Appearance, Dark, Light, System}
import gazeta/theme
import gazeta/web/icon
import gleam/list
import lustre/attribute.{attribute as attr, class}
import lustre/element.{type Element}
import lustre/element/html
import wisp.{type Response}

/// Where a page is in the menu.
pub type Place {
  Today
  Saved
  Feeds
  Settings
  Status
  /// Reached from another page, such as an article.
  Elsewhere
}

pub fn page(
  title: String,
  place: Place,
  config: Config,
  content: List(Element(a)),
) -> Response {
  document(title, config, "inside", [bar(place), html.main([], content)])
}

/// A front page: the paper's name across the top, then `dateline`.
pub fn front(
  title: String,
  place: Place,
  config: Config,
  dateline: List(Element(a)),
  content: List(Element(a)),
) -> Response {
  document(title, config, "front", [
    bar(place),
    html.header([class("masthead")], [
      html.h1([], [html.text(config.general.title)]),
      ..dateline
    ]),
    html.main([], content),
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

/// The same on every page, so nothing moves when going from one to another.
fn bar(current: Place) -> Element(a) {
  let link = fn(place, address, label) {
    let here = case place == current {
      True -> attr("aria-current", "page")
      False -> attribute.none()
    }
    html.a([attribute.href(address), here], [html.text(label)])
  }
  html.div([class("bar")], [
    html.nav([class("pages"), attr("aria-label", "Pages")], [
      link(Today, "/", "Today"),
      link(Saved, "/saved", "Saved"),
      link(Feeds, "/feeds", "Feeds"),
      link(Settings, "/settings", "Settings"),
      link(Status, "/status", "Status"),
    ]),
    mode_switch(),
  ])
}

/// A button for each mode, which goes to the next one. The stylesheet shows
/// that of the mode in use.
fn mode_switch() -> Element(a) {
  let button = fn(mode, next, label) {
    html.button(
      [
        attr("formaction", "?mode=" <> config.mode_name(next)),
        attr("data-of", config.mode_name(mode)),
        attr("aria-label", label),
        attribute.title(label),
      ],
      [icon.mode(mode)],
    )
  }
  html.form([class("mode"), attribute.method("post")], [
    button(System, Light, "Colors follow the device. Change to light"),
    button(Light, Dark, "Light. Change to dark"),
    button(Dark, System, "Dark. Change to follow the device"),
  ])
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
  let script = fn(address) {
    html.script([attribute.src(address), attribute.type_("module")], "")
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
      html.link([
        attribute.rel("icon"),
        attribute.href("/static/favicon.svg"),
        attribute.type_("image/svg+xml"),
      ]),
      stylesheet("/static/base.css"),
      stylesheet(theme.stylesheet(theme)),
      script("/static/lustre/lustre-server-component.min.mjs"),
      script("/static/mode.js"),
      script("/static/keys.js"),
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
