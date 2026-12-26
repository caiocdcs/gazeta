//// The newest entries of any RSS or Atom feed, without a feed reader.

import gazeta/fetch
import gazeta/html
import gazeta/panel.{type Job, type Panel, type PanelType, Item}
import gazeta/settings.{type Spec}
import gazeta/syndication
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

type Source {
  Source(url: String, max_items: Int, excerpt_length: Int)
}

pub fn panel_type() -> PanelType {
  panel.new(
    name: "feed",
    help: "The newest entries of an RSS or Atom feed",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use url <- settings.required("url", settings.url(), "Address of the feed")
  use max_items <- settings.default(
    "max_items",
    settings.at_least(1),
    "Entries shown",
    "5",
  )
  use excerpt_length <- settings.default(
    "excerpt_length",
    settings.at_least(0),
    "Characters shown of each entry; 0 shows only titles",
    "0",
  )
  settings.done(Source(url:, max_items:, excerpt_length:))
}

fn collect(source: Source, _job: Job) -> Result(Panel, String) {
  use body <- result.try(fetch.get(source.url, query: [], headers: []))
  use feed <- result.try(syndication.parse(body))
  let items =
    list.take(feed.entries, int.min(source.max_items, panel.max_items))
    |> list.filter_map(item(_, source.excerpt_length))
  case items {
    [] -> Error("the feed is empty")
    _ ->
      Ok(panel.Panel(
        title: case feed.title {
          "" -> "Feed"
          title -> string.slice(title, 0, 200)
        },
        display: panel.Listed,
        link: None,
        items:,
      ))
  }
}

fn item(
  entry: syndication.Entry,
  excerpt_length: Int,
) -> Result(panel.Item, Nil) {
  let text = case excerpt_length {
    0 -> None
    length -> some(html.excerpt(entry.text, length))
  }
  // Some entries, such as short notes, have no title.
  case some(entry.title) |> option.or(some(html.excerpt(entry.text, 120))) {
    None -> Error(Nil)
    Some(title) ->
      Ok(
        Item(
          ..panel.empty_item(),
          title: Some(string.slice(title, 0, 200)),
          text:,
          url: entry.url,
        ),
      )
  }
}

fn some(text: String) -> Option(String) {
  case text {
    "" -> None
    _ -> Some(text)
  }
}
