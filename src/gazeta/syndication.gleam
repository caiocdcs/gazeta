//// Reads RSS and Atom, as far as a list of headlines needs.

import gazeta/html
import gazeta/settings
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string

pub type Feed {
  Feed(title: String, entries: List(Entry))
}

pub type Entry {
  Entry(title: String, url: Option(String), text: String)
}

type Node {
  Element(
    name: String,
    attributes: List(#(String, String)),
    children: List(Node),
  )
  Text(String)
}

@external(erlang, "gazeta_ffi", "parse_xml")
fn parse_xml(xml: String) -> Result(Node, Nil)

/// Entries stay in the feed's order, which is newest first by custom.
pub fn parse(xml: String) -> Result(Feed, String) {
  let parsed = {
    use root <- result.try(parse_xml(string.trim(xml)))
    case root {
      Element(name: "feed", ..) -> Ok(read(root, all(root, "entry")))
      Element(name: "rss", ..) -> {
        use channel <- result.map(first(root, "channel"))
        read(channel, all(channel, "item"))
      }
      // RSS 1.0 has its items next to the channel.
      Element(name: "rdf:RDF", ..) -> {
        use channel <- result.map(first(root, "channel"))
        read(channel, all(root, "item"))
      }
      _ -> Error(Nil)
    }
  }
  result.replace_error(parsed, "this is not a feed")
}

fn read(about: Node, entries: List(Node)) -> Feed {
  Feed(title: plain(about, ["title"]), entries: list.map(entries, entry))
}

fn entry(node: Node) -> Entry {
  Entry(
    title: plain(node, ["title"]),
    url: link(node) |> option.from_result,
    text: plain(node, ["description", "summary", "content:encoded", "content"]),
  )
}

fn link(entry: Node) -> Result(String, Nil) {
  let atom =
    all(entry, "link")
    |> list.filter_map(fn(link) {
      case attribute(link, "rel") {
        Error(Nil) | Ok("alternate") -> attribute(link, "href")
        Ok(_) -> Error(Nil)
      }
    })
  let rss = all(entry, "link") |> list.map(words)
  list.append(atom, rss)
  |> list.map(string.trim)
  |> list.find(settings.is_http_url)
}

/// The words of the first of these that has any. They may hold HTML.
fn plain(node: Node, names: List(String)) -> String {
  list.find_map(names, fn(name) {
    use found <- result.try(first(node, name))
    case words(found) |> html.clean(option.None) |> html.to_text {
      "" -> Error(Nil)
      text -> Ok(string.trim(text))
    }
  })
  |> result.unwrap("")
}

fn words(node: Node) -> String {
  case node {
    Text(text) -> text
    Element(children:, ..) -> list.map(children, words) |> string.concat
  }
}

fn attribute(node: Node, name: String) -> Result(String, Nil) {
  case node {
    Element(attributes:, ..) -> list.key_find(attributes, name)
    Text(_) -> Error(Nil)
  }
}

fn all(node: Node, name: String) -> List(Node) {
  case node {
    Element(children:, ..) ->
      list.filter(children, fn(child) {
        case child {
          Element(name: found, ..) -> found == name
          Text(_) -> False
        }
      })
    Text(_) -> []
  }
}

fn first(node: Node, name: String) -> Result(Node, Nil) {
  all(node, name) |> list.first
}
