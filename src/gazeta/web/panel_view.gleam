//// Draws a panel, one way per display.

import gazeta/panel.{
  type Display, type Item, type Panel, Cards, Item, Listed, Paragraphs, Picture,
  Rows, Stats,
}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html

pub fn view(id: String, panel: Panel) -> Element(a) {
  let #(leads, others) = list.partition(panel.items, fn(item) { item.lead })
  html.section(
    [
      attribute.classes([
        #("panel", True),
        #("panel-" <> panel.display_name(panel.display), True),
        #("has-lead", leads != []),
      ]),
      attribute.id("panel-" <> id),
    ],
    [
      html.h2([], [linked(panel.link, [html.text(panel.title)])]),
      ..list.append(
        list.map(leads, lead),
        list.chunk(others, fn(item) { item.group })
          |> list.map(group(panel.display, _)),
      )
    ],
  )
}

fn lead(item: Item) -> Element(a) {
  html.article([class("item lead")], [
    source(item),
    heading(item),
    linked_image(item),
    html.div([class("text")], [foldable(item.text), links(item)]),
  ])
}

/// Neighbouring items of one group, under its heading if it has one.
fn group(display: Display, items: List(Item)) -> Element(a) {
  let are_lines = display == Listed && list.all(items, is_line)
  let heading = case items {
    [Item(group: Some(name), ..), ..] -> html.h3([], [html.text(name)])
    _ -> element.none()
  }
  html.div(
    [attribute.classes([#("group", True), #("group-lines", are_lines)])],
    [heading, view_items(display, items)],
  )
}

/// Nothing but a title.
fn is_line(item: Item) -> Bool {
  item.text == None
  && item.value == None
  && item.image == None
  && item.links == []
}

fn view_items(display: Display, items: List(Item)) -> Element(a) {
  case display {
    Paragraphs -> html.div([], list.map(items, text_item))
    Listed -> html.ul([], list.map(items, list_item))
    Cards -> html.ul([], list.map(items, card))
    Picture -> html.div([], list.map(items, picture))
    Stats -> html.dl([], list.map(items, stat))
    Rows -> html.table([], [html.tbody([], list.map(items, row))])
  }
}

fn text_item(item: Item) -> Element(a) {
  html.div([class("item")], [
    image(item),
    heading(item),
    source(item),
    paragraphs(item.text),
    links(item),
    maybe(item.value, fn(value) { html.p([class("value")], [html.text(value)]) }),
  ])
}

fn list_item(item: Item) -> Element(a) {
  let is_line = is_line(item)
  html.li([attribute.classes([#("item", True), #("line", is_line)])], [
    maybe(item.value, fn(value) {
      html.span([class("value")], [html.text(value)])
    }),
    html.div([], case item.title, item.text {
      // Without a title the text itself is the link.
      None, Some(text) -> [
        html.p([], [linked(item.url, [html.text(text)])]),
        source(item),
      ]
      _, _ if is_line -> [heading(item), source(item)]
      // Where it comes from opens the story, as datelines do.
      _, _ -> [
        source(item),
        heading(item),
        linked_image(item),
        foldable(item.text),
        links(item),
      ]
    }),
  ])
}

fn card(item: Item) -> Element(a) {
  html.li([class("item")], [
    linked_image(item),
    heading(item),
    source(item),
    paragraphs(item.text),
    links(item),
    maybe(item.value, fn(value) { html.p([class("value")], [html.text(value)]) }),
  ])
}

fn picture(item: Item) -> Element(a) {
  html.figure([class("item")], [
    linked_image(item),
    html.figcaption([], [heading(item), source(item), paragraphs(item.text)]),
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

fn links(item: Item) -> Element(a) {
  case item.links {
    [] -> element.none()
    links ->
      html.ul(
        [class("links")],
        list.map(links, fn(link) {
          html.li([], [linked(Some(link.url), [html.text(link.title)])])
        }),
      )
  }
}

fn source(item: Item) -> Element(a) {
  maybe(item.source, fn(source) {
    html.p([class("source")], [html.text(source)])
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

/// Longer than about four lines on a phone.
const long_text = 240

/// A long text is cut on small screens until it is opened. A checkbox does
/// that without JavaScript, and larger screens hide it.
fn foldable(text: Option(String)) -> Element(a) {
  case text {
    Some(long) ->
      case string.length(long) > long_text {
        True ->
          html.div([class("fold")], [
            html.div([class("folded")], [paragraphs(text)]),
            html.label([class("more")], [
              html.input([attribute.type_("checkbox")]),
              html.text("Show all"),
            ]),
          ])
        False -> paragraphs(text)
      }
    None -> element.none()
  }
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
