//// The frame every page shares.

import gleam/list
import lustre/attribute.{attribute as attr, class}
import lustre/element.{type Element}
import lustre/element/html
import wisp.{type Response}

pub fn page(
  title: String,
  site: String,
  content: List(Element(a)),
) -> Response {
  document(title, site, [
    html.header([class("site")], [
      html.a([class("site-name"), attribute.href("/")], [html.text(site)]),
      html.nav([], [
        html.a([attribute.href("/saved")], [html.text("Saved")]),
        html.a([attribute.href("/feeds")], [html.text("Feeds")]),
        html.a([attribute.href("/settings")], [html.text("Settings")]),
        html.a([attribute.href("/status")], [html.text("Status")]),
      ]),
    ]),
    html.main([], content),
  ])
}

/// A page without navigation, for before signing in.
pub fn bare_page(title: String, content: List(Element(a))) -> Response {
  document(title, "Gazeta", [html.main([class("narrow")], content)])
}

fn document(title: String, site: String, body: List(Element(a))) -> Response {
  let title = case title == site {
    True -> site
    False -> title <> " · " <> site
  }
  html.html([attr("lang", "en")], [
    html.head([], [
      html.meta([attr("charset", "utf-8")]),
      html.meta([
        attribute.name("viewport"),
        attr("content", "width=device-width, initial-scale=1"),
      ]),
      html.meta([
        attribute.name("color-scheme"),
        attr("content", "light dark"),
      ]),
      html.title([], title),
      html.link([
        attribute.rel("stylesheet"),
        attribute.href("/static/app.css"),
      ]),
    ]),
    html.body([], body),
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
