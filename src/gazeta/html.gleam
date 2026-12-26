//// Makes HTML from feeds safe to show. It is parsed as a browser would and
//// rebuilt from what is allowed below, so nothing unknown gets through.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri.{type Uri}
import htmgrrrl.{type Attribute, Characters, EndElement, StartElement}

pub type Node {
  Text(String)
  Element(
    tag: String,
    attributes: List(#(String, String)),
    children: List(Node),
  )
}

/// An image with what its maker wrote under it, if anything.
pub type Picture {
  Picture(source: String, caption: Option(String))
}

/// Parses and cleans. Relative links are resolved against `base`, the
/// article's address.
pub fn clean(html: String, base: Option(String)) -> List(Node) {
  let base =
    option.to_result(base, Nil) |> result.try(uri.parse) |> option.from_result
  let start = Builder(stack: [], done: [], skipping: 0)
  htmgrrrl.sax(escape_ampersands(html), start, fn(builder, _line, event) {
    case event {
      StartElement(local_name:, attributes:, ..) ->
        open(builder, local_name, attributes, base)
      EndElement(..) -> close(builder)
      Characters(text) if builder.skipping == 0 -> add(builder, Text(text))
      _ -> builder
    }
  })
  |> result.map(finish)
  |> result.unwrap([])
}

@external(erlang, "gazeta_ffi", "escape_ampersands")
fn escape_ampersands(html: String) -> String

/// The words alone, for excerpts.
pub fn to_text(nodes: List(Node)) -> String {
  raw_text(nodes)
  |> string.replace("\u{a0}", " ")
  |> string.replace("\t", " ")
  |> string.replace("\r", " ")
  |> string.replace("\n", " ")
  |> string.split(" ")
  |> list.filter(fn(word) { word != "" })
  |> string.join(" ")
}

fn raw_text(nodes: List(Node)) -> String {
  list.map(nodes, fn(node) {
    case node {
      Text(text) -> text
      Element(tag:, children:, ..) ->
        case list.contains(inline, tag) {
          True -> raw_text(children)
          // Words of neighbouring blocks must not run together.
          False -> " " <> raw_text(children) <> " "
        }
    }
  })
  |> string.concat
}

/// Where its links lead, in order.
pub fn links(nodes: List(Node)) -> List(String) {
  list.flat_map(nodes, fn(node) {
    case node {
      Text(_) -> []
      Element(attributes:, children:, ..) ->
        case list.key_find(attributes, "href") {
          Ok(url) -> [url, ..links(children)]
          Error(Nil) -> links(children)
        }
    }
  })
}

/// The first image, when there are only images.
pub fn only_picture(nodes: List(Node)) -> Option(Picture) {
  case to_text(nodes), images(nodes) {
    "", [first, ..] -> Some(first)
    _, _ -> None
  }
}

fn images(nodes: List(Node)) -> List(Picture) {
  list.flat_map(nodes, fn(node) {
    case node {
      Element(tag: "img", attributes:, ..) -> {
        let get = list.key_find(attributes, _)
        case get("src") {
          Ok(source) -> [
            Picture(source:, caption: get("title") |> option.from_result),
          ]
          Error(Nil) -> []
        }
      }
      Element(children:, ..) -> images(children)
      Text(_) -> []
    }
  })
}

/// The start of a text, cut between words.
pub fn excerpt(text: String, max: Int) -> String {
  case string.length(text) <= max {
    True -> text
    False -> {
      let cut = string.slice(text, 0, max)
      let words = string.split(cut, " ")
      case list.reverse(words) {
        [_, first, ..rest] ->
          string.join(list.reverse([first, ..rest]), " ") <> "…"
        _ -> cut <> "…"
      }
    }
  }
}

// --- What is allowed --------------------------------------------------------

const inline = [
  "a", "abbr", "b", "cite", "code", "del", "em", "i", "ins", "kbd", "mark", "q",
  "s", "samp", "small", "strong", "sub", "sup", "time", "u", "var",
]

const blocks = [
  "blockquote", "br", "caption", "dd", "div", "dl", "dt", "figcaption", "figure",
  "h2", "h3", "h4", "h5", "h6", "hr", "li", "ol", "p", "pre", "table", "tbody",
  "td", "tfoot", "th", "thead", "tr", "ul",
]

/// Gone with everything inside. Any other unknown tag only loses the tag.
const dropped = [
  "applet", "audio", "button", "canvas", "embed", "form", "frame", "frameset",
  "head", "input", "link", "math", "meta", "noembed", "noframes", "noscript",
  "object", "script", "select", "style", "svg", "template", "textarea", "title",
  "video",
]

type Decision {
  Keep(tag: String, attributes: List(#(String, String)))
  /// Keep the content only.
  Unwrap
  Drop
}

fn decide(
  tag: String,
  attributes: List(Attribute),
  base: Option(Uri),
) -> Decision {
  let get = fn(name) {
    list.find(attributes, fn(attribute) { attribute.name == name })
    |> result.map(fn(attribute) { string.trim(attribute.value) })
  }
  let link = fn(name) { get(name) |> result.try(address(_, base)) }
  case tag {
    "a" ->
      case link("href") {
        Ok(href) -> Keep("a", [#("href", href)])
        Error(Nil) -> Unwrap
      }
    "img" ->
      case link("src"), is_pixel(get("width")) || is_pixel(get("height")) {
        Ok("http" <> _ as src), False ->
          Keep("img", [
            #("src", over_https(src)),
            #("alt", result.unwrap(get("alt"), "")),
            ..case get("title") {
              Ok("") | Error(Nil) -> []
              Ok(title) -> [#("title", title)]
            }
          ])
        _, _ -> Drop
      }
    // The page has its own top heading.
    "h1" -> Keep("h2", [])
    "article" | "section" | "header" | "footer" | "aside" | "main" ->
      Keep("div", [])
    "td" | "th" ->
      Keep(tag, list.filter_map(["colspan", "rowspan"], number(_, get)))
    "ol" -> Keep(tag, list.filter_map(["start"], number(_, get)))
    _ ->
      case list.contains(inline, tag) || list.contains(blocks, tag) {
        True -> Keep(tag, [])
        False ->
          case list.contains(dropped, tag) {
            True -> Drop
            False -> Unwrap
          }
      }
  }
}

fn number(
  name: String,
  get: fn(String) -> Result(String, Nil),
) -> Result(#(String, String), Nil) {
  use value <- result.try(get(name))
  use number <- result.map(int.parse(value))
  #(name, int.to_string(int.clamp(number, 1, 1000)))
}

/// An absolute web or mail address. Anything else, such as `javascript:`,
/// is refused.
fn address(text: String, base: Option(Uri)) -> Result(String, Nil) {
  use parsed <- result.try(uri.parse(text))
  use absolute <- result.try(case parsed.scheme, base {
    Some(_), _ -> Ok(parsed)
    None, Some(base) -> uri.merge(base, parsed)
    None, None -> Error(Nil)
  })
  case absolute.scheme, absolute.host {
    Some("http"), Some(host) | Some("https"), Some(host) if host != "" ->
      Ok(uri.to_string(absolute))
    Some("mailto"), _ -> Ok(uri.to_string(absolute))
    _, _ -> Error(Nil)
  }
}

/// The page only loads images over https.
fn over_https(url: String) -> String {
  case url {
    "http://" <> rest -> "https://" <> rest
    _ -> url
  }
}

/// Images that only count readers.
fn is_pixel(size: Result(String, Nil)) -> Bool {
  case size {
    Ok("0") | Ok("1") | Ok("0px") | Ok("1px") -> True
    _ -> False
  }
}

// --- Building ---------------------------------------------------------------

/// Children are kept in reverse while building.
type Builder {
  Builder(
    stack: List(Frame),
    done: List(Node),
    /// How deep inside a dropped element.
    skipping: Int,
  )
}

type Frame {
  Frame(decision: Decision, children: List(Node))
}

fn open(
  builder: Builder,
  tag: String,
  attributes: List(Attribute),
  base: Option(Uri),
) -> Builder {
  case builder.skipping {
    0 ->
      case decide(tag, attributes, base) {
        Drop -> Builder(..builder, skipping: 1)
        decision ->
          Builder(..builder, stack: [Frame(decision, []), ..builder.stack])
      }
    depth -> Builder(..builder, skipping: depth + 1)
  }
}

fn close(builder: Builder) -> Builder {
  case builder.skipping, builder.stack {
    0, [] -> builder
    0, [Frame(decision:, children:), ..stack] -> {
      let builder = Builder(..builder, stack:)
      case decision {
        Keep(tag:, attributes:) ->
          add(builder, Element(tag, attributes, list.reverse(children)))
        Unwrap | Drop ->
          list.fold_right(children, builder, fn(builder, child) {
            add(builder, child)
          })
      }
    }
    depth, _ -> Builder(..builder, skipping: depth - 1)
  }
}

fn add(builder: Builder, node: Node) -> Builder {
  case builder.stack {
    [] -> Builder(..builder, done: [node, ..builder.done])
    [frame, ..stack] ->
      Builder(..builder, stack: [
        Frame(..frame, children: [node, ..frame.children]),
        ..stack
      ])
  }
}

fn finish(builder: Builder) -> List(Node) {
  case builder.stack {
    [] -> list.reverse(builder.done)
    _ -> finish(close(Builder(..builder, skipping: 0)))
  }
}
