//// What happened on this day, from Kagi News or Wikipedia.

import gazeta/clock
import gazeta/fetch
import gazeta/html
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item}
import gazeta/settings.{type Spec}
import gazeta/wikipedia
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}
import gleam/time/timestamp

type Source {
  Source(
    from: From,
    kagi_url: String,
    wikipedia: wikipedia.Source,
    max_items: Int,
  )
}

type From {
  Kagi
  Wikipedia
}

type Event {
  Event(year: Int, text: String, url: Option(String))
}

pub fn panel_type() -> PanelType {
  panel.new(
    name: "history",
    help: "What happened on this day in other years",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use from <- settings.default(
    "source",
    settings.choice(#("wikipedia", Wikipedia), [#("kagi", Kagi)]),
    "wikipedia, or kagi for Kagi News, which is in English and changes around noon UTC",
    "wikipedia",
  )
  use max_items <- settings.default(
    "max_items",
    settings.at_least(1),
    "Events shown",
    "5",
  )
  use wikipedia <- wikipedia.spec
  use kagi_url <- settings.default(
    "kagi_url",
    settings.url(),
    "Kagi's feed, in JSON",
    "https://news.kagi.com/onthisday.json",
  )
  settings.done(Source(from:, kagi_url:, wikipedia:, max_items:))
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  use #(date, events) <- result.map(case source.from {
    Wikipedia -> from_wikipedia(source, job)
    Kagi ->
      from_kagi(source, job)
      |> result.lazy_or(fn() { from_wikipedia(source, job) })
  })
  panel.Panel(
    // Which day, since Kagi's is often still yesterday.
    title: case date == job.date {
      True -> "On this day"
      False ->
        "On "
        <> int.to_string(date.day)
        <> " "
        <> calendar.month_to_string(date.month)
    },
    display: panel.Listed,
    link: None,
    items: list.take(events, source.max_items)
      |> list.sort(fn(a, b) { int.compare(a.year, b.year) })
      |> list.map(item),
  )
}

fn item(event: Event) -> Item {
  Item(
    ..panel.empty_item(),
    value: Some(int.to_string(event.year)),
    text: Some(string.slice(event.text, 0, 1000)),
    url: event.url,
  )
}

fn from_wikipedia(
  source: Source,
  job: Job,
) -> Result(#(Date, List(Event)), String) {
  let event = {
    use year <- decode.field("year", decode.int)
    use text <- decode.field("text", decode.string)
    use pages <- decode.optional_field(
      "pages",
      [],
      decode.list(wikipedia.page_decoder()),
    )
    let url = list.first(pages) |> option.from_result
    decode.success(Event(year:, text:, url:))
  }
  use events <- result.try(wikipedia.get(
    source.wikipedia,
    "/onthisday/selected",
    wikipedia.month_and_day(job.date),
    decode.at(["selected"], decode.list(event)),
  ))
  use <- bool.guard(events == [], Error("this Wikipedia has no events today"))
  Ok(#(job.date, spread(events, source.max_items)))
}

/// They come newest first; take some from every age.
fn spread(events: List(Event), wanted: Int) -> List(Event) {
  let step = int.max(1, list.length(events) / wanted)
  list.index_map(events, fn(event, index) { #(index, event) })
  |> list.filter(fn(entry) { entry.0 % step == 0 })
  |> list.map(fn(entry) { entry.1 })
}

fn from_kagi(source: Source, job: Job) -> Result(#(Date, List(Event)), String) {
  use body <- result.try(fetch.get(source.kagi_url, query: [], headers: []))
  use #(date, events) <- result.try(
    json.parse(body, kagi_decoder())
    |> result.replace_error("Kagi's answer could not be read"),
  )
  let age = clock.day_number(job.date) - clock.day_number(date)
  use <- bool.guard(age > 1 || events == [], Error("Kagi's events are old"))
  Ok(#(date, events))
}

/// Events before births and deaths, of which there are many.
fn kagi_decoder() -> decode.Decoder(#(Date, List(Event))) {
  let event = {
    use year <- decode.field("year", decode.string)
    use content <- decode.field("content", decode.string)
    use kind <- decode.optional_field("type", "", decode.string)
    let nodes = html.clean(content, None)
    let url = html.links(nodes) |> list.first |> option.from_result
    decode.success(
      int.parse(year)
      |> result.map(fn(year) {
        #(kind == "event", Event(year:, text: html.to_text(nodes), url:))
      }),
    )
  }
  use seconds <- decode.field("timestamp", decode.int)
  use events <- decode.field("events", decode.list(event))
  let #(events, people) =
    result.values(events) |> list.partition(fn(entry) { entry.0 })
  let date = clock.at(timestamp.from_unix_seconds(seconds), "UTC").date
  decode.success(#(
    date,
    list.append(events, people) |> list.map(fn(entry) { entry.1 }),
  ))
}
