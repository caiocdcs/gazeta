//// New releases of the software you run or follow, from the release feeds
//// that GitHub, GitLab, Forgejo and others have for every project.

import gazeta/clock
import gazeta/fetch
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item, Link}
import gazeta/settings.{type Spec}
import gazeta/syndication.{type Entry, type Feed}
import gazeta/together
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}

type Source {
  Source(urls: List(String), within_days: Int)
}

type Release {
  Release(at: Timestamp, entry: Entry)
}

/// As many as an item can link to.
const max_earlier = 20

pub fn panel_type() -> PanelType {
  panel.new(
    name: "releases",
    help: "New releases of the software you run, from their release feeds",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use urls <- settings.required(
    "urls",
    settings.urls(),
    "Release feeds, with commas between them, such as https://github.com/gleam-lang/gleam/releases.atom",
  )
  use within_days <- settings.default(
    "within_days",
    settings.at_least(1),
    "How many days back a release still counts as new",
    "7",
  )
  settings.done(Source(urls:, within_days:))
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  let read =
    list.map(source.urls, fn(url) {
      fn() {
        fetch.get(url, query: [], headers: [])
        |> result.try(syndication.parse)
        |> result.try(with_dates)
      }
    })
    |> together.run_some(4, 60_000)
    |> list.map(result.flatten)
  let unread =
    list.index_map(read, fn(feed, index) {
      result.replace(feed, Nil) |> result.replace_error(index + 1)
    })
    |> list.filter_map(fn(feed) {
      case feed {
        Error(position) -> Ok(position)
        Ok(Nil) -> Error(Nil)
      }
    })
  case result.partition(read) {
    #([], [problem, ..]) -> Error(problem)
    #(feeds, _) -> {
      // `partition` turns them around; the order given breaks ties.
      let items =
        list.reverse(feeds)
        |> list.filter_map(project(_, source, job))
        |> list.sort(fn(a, b) { newest_first(a.0, b.0) })
        |> list.map(fn(project) { project.1 })
        |> list.take(panel.max_items - 1)
      let items = case items {
        [] -> [says("No new releases.")]
        _ -> items
      }
      Ok(panel.Panel(
        title: "Releases",
        display: panel.Listed,
        link: None,
        // By their place in the list: an address can hold a key.
        items: case unread {
          [] -> items
          _ -> list.append(items, [says(describe_unread(unread))])
        },
      ))
    }
  }
}

/// Without any date everything would be left out, without a word.
fn with_dates(feed: Feed) -> Result(Feed, String) {
  let is_dated = fn(entry: Entry) { entry.published != None }
  case feed.entries == [] || list.any(feed.entries, is_dated) {
    True -> Ok(feed)
    False -> Error("the feed has no dates")
  }
}

/// One item for all that a project released, and when the newest came out.
fn project(
  feed: Feed,
  source: Source,
  job: Job,
) -> Result(#(Timestamp, Item), Nil) {
  let today = clock.day_number(job.date)
  let releases =
    list.filter_map(feed.entries, fn(entry) {
      use at <- result.try(option.to_result(entry.published, Nil))
      let day = clock.day_number(clock.at(at, job.timezone).date)
      case today - day <= source.within_days {
        True -> Ok(Release(at:, entry:))
        False -> Error(Nil)
      }
    })
    |> list.sort(fn(a, b) { newest_first(a.at, b.at) })
  case releases {
    [] -> Error(Nil)
    [newest, ..earlier] -> {
      let links =
        list.filter_map(earlier, fn(release) {
          option.to_result(release.entry.url, Nil)
          |> result.map(Link(title(release.entry), _))
        })
        |> list.take(max_earlier)
      let item =
        Item(
          ..panel.empty_item(),
          title: Some(title(newest.entry)),
          text: Some(clock.date_text(clock.at(newest.at, job.timezone).date)),
          source: case name(feed.title) {
            "" -> None
            name -> Some(name)
          },
          url: newest.entry.url,
          links:,
        )
      Ok(#(newest.at, item))
    }
  }
}

fn newest_first(a: Timestamp, b: Timestamp) -> order.Order {
  timestamp.compare(b, a)
}

fn title(entry: Entry) -> String {
  case entry.title {
    "" -> "New release"
    title -> string.slice(title, 0, 200)
  }
}

/// The project, from how GitHub, Forgejo and GitLab name their feeds.
fn name(feed_title: String) -> String {
  case feed_title {
    "Release notes from " <> name | "Releases for " <> name -> name
    _ ->
      case string.ends_with(feed_title, " releases") {
        True -> string.drop_end(feed_title, string.length(" releases"))
        False -> feed_title
      }
  }
  |> string.slice(0, 200)
}

fn describe_unread(positions: List(Int)) -> String {
  let numbers = list.map(positions, int.to_string) |> string.join(", ")
  case positions {
    [_] -> "Could not read number " <> numbers <> " of the list."
    _ -> "Could not read numbers " <> numbers <> " of the list."
  }
}

fn says(text: String) -> Item {
  Item(..panel.empty_item(), text: Some(text))
}
