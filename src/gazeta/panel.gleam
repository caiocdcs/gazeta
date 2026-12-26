//// A panel: one block of the daily edition, and the JSON contract every
//// panel follows, whether it is built in, fetched or pushed.
////
//// Panels carry data, never HTML, so they all share the page's design and
//// none can run code in it.

import gazeta/ai.{type Ai}
import gazeta/greader
import gazeta/settings.{type Spec}
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}

pub type Panel {
  Panel(
    title: String,
    display: Display,
    /// Where the title leads.
    link: Option(String),
    items: List(Item),
  )
}

/// How the items are laid out.
pub type Display {
  Paragraphs
  Listed
  Cards
  Picture
  Stats
  Rows
}

/// One entry. Every part is optional, but an empty item is an error.
pub type Item {
  Item(
    title: Option(String),
    text: Option(String),
    /// A short figure: the number of a stat, the last column of a row.
    value: Option(String),
    /// Where it comes from, such as the name of a site.
    source: Option(String),
    /// Neighbours with the same group share a heading.
    group: Option(String),
    url: Option(String),
    image: Option(String),
    /// More places to read about it.
    links: List(Link),
    /// The main item of the panel, shown large at its top.
    lead: Bool,
  )
}

pub type Link {
  Link(title: String, url: String)
}

/// A kind of panel: what it is called in the settings, what it needs, and how
/// to make one. Add yours to `gazeta/panel/registry`.
pub opaque type PanelType {
  PanelType(name: String, help: String, spec: Spec(Collect))
}

/// Makes the panel. The error is read by a person, so it says what happened,
/// without any address: those can hold a key.
pub type Collect =
  fn(Job) -> Result(Panel, String)

/// What a panel is being made for.
pub type Job {
  Job(
    id: String,
    /// Today, in `timezone`.
    date: Date,
    timezone: String,
    /// For types that show what Gazeta itself stores.
    database: String,
    /// When one is set up.
    ai: Option(Ai),
    /// The feed reader, when one is connected.
    reader: Option(greader.Account),
  )
}

/// `collect` gets the settings as `spec` builds them, already checked.
pub fn new(
  name name: String,
  help help: String,
  spec spec: Spec(settings),
  collect collect: fn(settings, Job) -> Result(Panel, String),
) -> PanelType {
  let spec =
    settings.map(spec, fn(settings) { fn(job) { collect(settings, job) } })
  PanelType(name:, help:, spec:)
}

pub fn name(panel_type: PanelType) -> String {
  panel_type.name
}

pub fn help(panel_type: PanelType) -> String {
  panel_type.help
}

pub fn spec(panel_type: PanelType) -> Spec(Collect) {
  panel_type.spec
}

pub const max_items = 300

const max_text = 10_000

const max_links = 20

pub fn empty_item() -> Item {
  Item(
    title: None,
    text: None,
    value: None,
    source: None,
    group: None,
    url: None,
    image: None,
    links: [],
    lead: False,
  )
}

/// Ids name panels in the settings, the environment and URLs.
pub fn valid_id(id: String) -> Bool {
  let length = string.length(id)
  length > 0
  && length <= 40
  && string.to_graphemes(id)
  |> list.all(string.contains("abcdefghijklmnopqrstuvwxyz0123456789-_", _))
}

// --- JSON -------------------------------------------------------------------

/// Reads a panel, saying in plain words what is wrong with a bad one.
pub fn from_json(text: String) -> Result(Panel, String) {
  json.parse(text, decoder())
  |> result.map_error(describe_json_error)
  |> result.try(check)
}

pub fn to_json(panel: Panel) -> Json {
  json.object(
    list.flatten([
      [
        #("title", json.string(panel.title)),
        #("display", json.string(display_name(panel.display))),
      ],
      part("link", panel.link),
      [#("items", json.array(panel.items, item_to_json))],
    ]),
  )
}

fn item_to_json(item: Item) -> Json {
  json.object(
    list.flatten([
      part("title", item.title),
      part("text", item.text),
      part("value", item.value),
      part("source", item.source),
      part("group", item.group),
      part("url", item.url),
      part("image", item.image),
      case item.links {
        [] -> []
        links -> [#("links", json.array(links, link_to_json))]
      },
      case item.lead {
        True -> [#("lead", json.bool(True))]
        False -> []
      },
    ]),
  )
}

fn link_to_json(link: Link) -> Json {
  json.object([
    #("title", json.string(link.title)),
    #("url", json.string(link.url)),
  ])
}

fn part(key: String, value: Option(String)) -> List(#(String, Json)) {
  case value {
    Some(value) -> [#(key, json.string(value))]
    None -> []
  }
}

fn decoder() -> decode.Decoder(Panel) {
  use title <- decode.field("title", decode.string)
  use display <- decode.optional_field("display", Listed, display_decoder())
  use link <- text_field("link")
  use items <- decode.field("items", decode.list(item_decoder()))
  decode.success(Panel(title:, display:, link:, items:))
}

fn item_decoder() -> decode.Decoder(Item) {
  use title <- text_field("title")
  use text <- text_field("text")
  use value <- text_field("value")
  use source <- text_field("source")
  use group <- text_field("group")
  use url <- text_field("url")
  use image <- text_field("image")
  use links <- decode.optional_field("links", [], decode.list(link_decoder()))
  use lead <- decode.optional_field("lead", False, decode.bool)
  decode.success(Item(
    title:,
    text:,
    value:,
    source:,
    group:,
    url:,
    image:,
    links:,
    lead:,
  ))
}

fn link_decoder() -> decode.Decoder(Link) {
  use title <- decode.field("title", decode.string)
  use url <- decode.field("url", decode.string)
  decode.success(Link(title:, url:))
}

/// An optional text; `null` and `""` count as missing.
fn text_field(
  key: String,
  next: fn(Option(String)) -> decode.Decoder(a),
) -> decode.Decoder(a) {
  use value <- decode.optional_field(key, None, decode.optional(decode.string))
  next(case value {
    Some("") -> None
    _ -> value
  })
}

pub const displays = [Paragraphs, Listed, Cards, Picture, Stats, Rows]

pub fn display_name(display: Display) -> String {
  case display {
    Paragraphs -> "text"
    Listed -> "list"
    Cards -> "cards"
    Picture -> "image"
    Stats -> "stats"
    Rows -> "table"
  }
}

fn display_decoder() -> decode.Decoder(Display) {
  use name <- decode.then(decode.string)
  case list.find(displays, fn(display) { display_name(display) == name }) {
    Ok(display) -> decode.success(display)
    Error(Nil) ->
      decode.failure(
        Listed,
        "one of " <> string.join(list.map(displays, display_name), ", "),
      )
  }
}

fn describe_json_error(error: json.DecodeError) -> String {
  case error {
    json.UnableToDecode([decode.DecodeError(expected:, found:, path:), ..]) ->
      case path {
        [] -> "expected " <> expected <> ", found " <> found
        _ ->
          string.join(path, ".")
          <> ": expected "
          <> expected
          <> ", found "
          <> found
      }
    _ -> "not valid JSON"
  }
}

// --- Checks -----------------------------------------------------------------

/// The rules JSON types can't express: sizes, and links that are safe to
/// put on a page. Gives the panel back when it follows them.
pub fn check(panel: Panel) -> Result(Panel, String) {
  use <- bool.guard(
    string.trim(panel.title) == "" || string.length(panel.title) > 200,
    Error("title: must have 1 to 200 characters"),
  )
  use <- bool.guard(panel.items == [], Error("items: must not be empty"))
  use <- bool.guard(
    list.length(panel.items) > max_items,
    Error("items: more than 300"),
  )
  use Nil <- result.try(check_link("link", panel.link))
  list.try_each(panel.items, check_item) |> result.replace(panel)
}

fn check_item(item: Item) -> Result(Nil, String) {
  use <- bool.guard(item == empty_item(), Error("items: one is empty"))
  use <- bool.guard(
    [item.title, item.text, item.value, item.source, item.group]
      |> list.any(fn(text) { string.length(option.unwrap(text, "")) > max_text }),
    Error("items: a text is longer than 10000 characters"),
  )
  use Nil <- result.try(check_target("url", item.url))
  use <- bool.guard(
    list.length(item.links) > max_links,
    Error("links: more than 20"),
  )
  use Nil <- result.try(
    list.try_each(item.links, fn(link) {
      use <- bool.guard(
        string.trim(link.title) == "" || string.length(link.title) > 200,
        Error("links: a title must have 1 to 200 characters"),
      )
      check_target("links", Some(link.url))
    }),
  )
  case item.image {
    None -> Ok(Nil)
    Some(image) ->
      case is_stored_image(image) || result.is_ok(inline_image(image)) {
        True -> Ok(Nil)
        False ->
          case string.starts_with(image, "data:") {
            True ->
              Error("image: data: images must be base64 JPEG, PNG, WebP or GIF")
            False -> check_link("image", item.image)
          }
      }
  }
}

/// Where an item leads: the web, or an article of our own.
fn check_target(name: String, url: Option(String)) -> Result(Nil, String) {
  case url {
    Some("/articles/" <> id) if id != "" -> Ok(Nil)
    url -> check_link(name, url)
  }
}

fn check_link(name: String, link: Option(String)) -> Result(Nil, String) {
  case link {
    None -> Ok(Nil)
    Some(url) ->
      case settings.is_http_url(url) {
        True -> Ok(Nil)
        False -> Error(name <> ": must be an http:// or https:// address")
      }
  }
}

/// `/images/<hash>`, as `gazeta/image` writes it.
fn is_stored_image(image: String) -> Bool {
  case image {
    "/images/" <> hash ->
      string.length(hash) == 64
      && string.to_graphemes(hash)
      |> list.all(string.contains("0123456789abcdef", _))
    _ -> False
  }
}

/// The type and bytes of a `data:image/…;base64,…` address.
pub fn inline_image(image: String) -> Result(#(String, BitArray), Nil) {
  use rest <- result.try(case image {
    "data:" <> rest -> Ok(rest)
    _ -> Error(Nil)
  })
  use #(mime, encoded) <- result.try(string.split_once(rest, ";base64,"))
  use bytes <- result.try(bit_array.base64_decode(encoded))
  case mime, bytes {
    "image/jpeg", <<0xFF, 0xD8, 0xFF, _:bits>>
    | "image/png", <<0x89, "PNG":utf8, _:bits>>
    | "image/gif", <<"GIF8":utf8, _:bits>>
    | "image/webp", <<"RIFF":utf8, _:size(32), "WEBP":utf8, _:bits>>
    -> Ok(#(mime, bytes))
    _, _ -> Error(Nil)
  }
}
