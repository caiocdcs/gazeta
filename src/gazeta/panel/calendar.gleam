//// What is on today, from any calendar that gives an iCalendar address:
//// Google, Nextcloud, iCloud, Radicale and most others.

import gazeta/clock
import gazeta/fetch
import gazeta/ics.{type Entry}
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item}
import gazeta/settings.{type Spec}
import gazeta/together
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}

type Source {
  Source(urls: List(String), days_ahead: Int)
}

pub fn panel_type() -> PanelType {
  panel.new(
    name: "calendar",
    help: "What is on today, from calendars with an iCalendar (.ics) address",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use urls <- settings.required(
    "urls",
    addresses(),
    "Address of the calendar, or several with commas between them; kept secret, as such addresses often hold a key",
  )
  use days_ahead <- settings.default(
    "days_ahead",
    settings.at_least(0),
    "Days shown after today",
    "0",
  )
  settings.done(Source(urls:, days_ahead: int.min(days_ahead, 31)))
}

fn addresses() -> settings.Kind(List(String)) {
  use text <- settings.refine(settings.secret(), [])
  let urls =
    string.split(text, ",")
    |> list.map(string.trim)
    |> list.filter(fn(url) { url != "" })
    |> list.map(fn(url) {
      case url {
        "webcal://" <> rest -> "https://" <> rest
        _ -> url
      }
    })
  case urls != [] && list.all(urls, settings.is_http_url) {
    True -> Ok(urls)
    False -> Error("must be addresses that start with https:// or http://")
  }
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  let read =
    list.map(source.urls, fn(url) {
      fn() { fetch.get(url, query: [], headers: []) |> result.try(ics.parse) }
    })
    |> together.run_some(4, 60_000)
    |> list.map(result.flatten)
  let #(calendars, problems) = result.partition(read)
  case calendars, problems {
    [], [problem, ..] -> Error(problem)
    _, _ -> {
      let events = list.flatten(calendars)
      let today = clock.day_number(job.date)
      let items =
        int.range(source.days_ahead, -1, [], fn(items, ahead) {
          let date = clock.from_day_number(today + ahead)
          let group = case source.days_ahead {
            0 -> None
            _ -> Some(day_name(date, ahead))
          }
          ics.on(events, date, job.timezone)
          |> list.map(fn(entry) { Item(..item(entry), group:) })
          |> list.append(items)
        })
      let items = case items {
        [] -> [says("Nothing planned.")]
        _ -> list.take(items, panel.max_items - 1)
      }
      Ok(panel.Panel(
        title: "Calendar",
        display: panel.Listed,
        link: None,
        // Said on the page: a missing calendar looks like a free day.
        items: case problems {
          [] -> items
          _ -> list.append(items, [says("One calendar could not be read.")])
        },
      ))
    }
  }
}

fn says(text: String) -> Item {
  Item(..panel.empty_item(), text: Some(text))
}

fn item(entry: Entry) -> Item {
  Item(
    ..panel.empty_item(),
    title: Some(string.slice(entry.summary, 0, 200)),
    text: option.map(entry.location, string.slice(_, 0, 200)),
    value: Some(case entry.when {
      ics.AllDay -> "All day"
      ics.From(minutes) -> clock.time_text(minutes)
      ics.Until(minutes) -> "Until " <> clock.time_text(minutes)
    }),
  )
}

fn day_name(date: Date, ahead: Int) -> String {
  case ahead {
    0 -> "Today"
    1 -> "Tomorrow"
    _ if ahead < 7 -> string.inspect(calendar.day_of_week(date))
    _ -> clock.date_text(date)
  }
}
