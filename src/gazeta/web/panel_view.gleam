//// Draws a panel, one way per display.

import gazeta/panel.{
  type Item, type Panel, Cards, Listed, Paragraphs, Picture, Rows, Stats,
}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html

pub fn view(id: String, panel: Panel) -> Element(a) {
  html.section(
    [
      class("panel panel-" <> panel.display_name(panel.display)),
      attribute.id("panel-" <> id),
    ],
    [
      html.h2([], [linked(panel.link, [html.text(panel.title)])]),
      items(panel),
    ],
  )
}

fn items(panel: Panel) -> Element(a) {
  case panel.display {
    Paragraphs -> html.div([], list.map(panel.items, text_item))
    Listed -> html.ul([], list.map(panel.items, list_item))
    Cards -> html.ul([], list.map(panel.items, card))
    Picture -> html.div([], list.map(panel.items, picture))
    Stats -> html.dl([], list.map(panel.items, stat))
    Rows -> html.table([], [html.tbody([], list.map(panel.items, row))])
  }
}

fn text_item(item: Item) -> Element(a) {
  html.div([class("item")], [
    image(item),
    heading(item),
    paragraphs(item.text),
    maybe(item.value, fn(value) { html.p([class("value")], [html.text(value)]) }),
  ])
}

fn list_item(item: Item) -> Element(a) {
  html.li([class("item")], [
    maybe(item.value, fn(value) {
      html.span([class("value")], [html.text(value)])
    }),
    html.div([], [
      case item.title, item.text {
        // Without a title the text itself is the link.
        None, Some(text) -> html.p([], [linked(item.url, [html.text(text)])])
        _, _ ->
          element.fragment([
            heading(item),
            paragraphs(item.text),
          ])
      },
    ]),
  ])
}

fn card(item: Item) -> Element(a) {
  html.li([class("item")], [
    linked_image(item),
    heading(item),
    paragraphs(item.text),
    maybe(item.value, fn(value) { html.p([class("value")], [html.text(value)]) }),
  ])
}

fn picture(item: Item) -> Element(a) {
  html.figure([class("item")], [
    linked_image(item),
    html.figcaption([], [heading(item), paragraphs(item.text)]),
  ])
}

fn stat(item: Item) -> Element(a) {
  html.div([class("item")], [
    html.dt([], [
      linked(item.url, [html.text(option.unwrap(item.title, ""))]),
    ]),
    html.dd([], [
      maybe(item.value, fn(value) {
        html.span([class("value")], [html.text(value)])
      }),
      maybe(item.text, fn(text) {
        html.span([class("note")], [html.text(text)])
      }),
    ]),
  ])
}

fn row(item: Item) -> Element(a) {
  html.tr([class("item")], [
    html.th([attribute.scope("row")], [
      linked(item.url, [html.text(option.unwrap(item.title, ""))]),
    ]),
    html.td([], [html.text(option.unwrap(item.text, ""))]),
    html.td([class("value")], [html.text(option.unwrap(item.value, ""))]),
  ])
}

fn heading(item: Item) -> Element(a) {
  maybe(item.title, fn(title) {
    html.h3([], [linked(item.url, [html.text(title)])])
  })
}

/// Blank lines separate paragraphs.
fn paragraphs(text: Option(String)) -> Element(a) {
  maybe(text, fn(text) {
    string.split(text, "\n\n")
    |> list.filter(fn(part) { string.trim(part) != "" })
    |> list.map(fn(part) { html.p([], [html.text(string.trim(part))]) })
    |> element.fragment
  })
}

fn image(item: Item) -> Element(a) {
  maybe(item.image, fn(source) {
    html.img([
      attribute.src(source),
      attribute.alt(option.unwrap(item.title, "")),
      attribute.loading("lazy"),
      attribute.attribute("referrerpolicy", "no-referrer"),
    ])
  })
}

fn linked_image(item: Item) -> Element(a) {
  case item.image {
    None -> element.none()
    Some(_) -> linked(item.url, [image(item)])
  }
}

fn linked(url: Option(String), content: List(Element(a))) -> Element(a) {
  case url {
    Some(url) ->
      html.a([attribute.href(url), attribute.rel("noreferrer")], content)
    None -> element.fragment(content)
  }
}

fn maybe(value: Option(b), view: fn(b) -> Element(a)) -> Element(a) {
  case value {
    Some(value) -> view(value)
    None -> element.none()
  }
}
