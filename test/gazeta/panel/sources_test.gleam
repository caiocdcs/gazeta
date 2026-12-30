//// The built-in panels that show other people's daily pages, against the
//// fake server.

import fake_server
import gazeta/article
import gazeta/clock
import gazeta/config
import gazeta/db
import gazeta/edition.{Failed, Fresh}
import gazeta/panel.{type Panel}
import gazeta/panel/archive
import gazeta/settings
import gazeta/support.{day}
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar.{type Date}

/// Makes one panel; `@` in its settings is the fake server's address.
fn state(name: String, settings: String, date: Date) -> edition.State {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let file =
    "[settings]\ntimezone = \"Europe/Paris\"\n[settings.panels.it]\n"
    <> settings
    <> "\n[settings.reader]\nurl = \"@/greader\"\nuser = \"demo\"\npassword = \"demo\""
  let ctx = support.context(name, string.replace(file, "@", url))
  let assert Ok(config) = db.with(ctx.database, config.current(ctx.boot, _))
  let assert Ok(Nil) = edition.make(ctx.database, config, date, support.quiet)
  let assert Ok([entry]) = db.with(ctx.database, edition.entries(_, date))
  entry.state
}

fn made(name: String, settings: String, date: Date) -> Panel {
  let assert Fresh(panel) = state(name, settings, date)
  panel
}

fn today() -> Date {
  clock.now("Europe/Paris").date
}

pub fn feed_test() {
  let panel =
    made(
      "feed",
      "type = \"feed\"\nurl = \"@/feed.xml\"\nexcerpt_length = 80",
      day(24),
    )
  assert panel.title == "The Harbour Log"
  assert list.map(panel.items, fn(item) { #(item.title, item.text, item.url) })
    == [
      #(
        Some("Ferries & fog"),
        Some("No boats before noon."),
        Some("https://harbour.example/fog"),
      ),
      #(
        Some("A new crane"),
        Some("It lifts ninety tonnes."),
        Some("https://harbour.example/crane"),
      ),
      #(
        Some("Seals were seen at the pier."),
        Some("Seals were seen at the pier."),
        None,
      ),
    ]
}

fn releases(name: String, feeds: List(String), more: String) -> edition.State {
  let urls =
    list.map(feeds, fn(feed) { "\"@/releases/" <> feed <> ".atom\"" })
    |> string.join(", ")
  state(name, "type = \"releases\"\nurls = [" <> urls <> "]\n" <> more, today())
}

pub fn releases_test() {
  let assert Fresh(panel) =
    releases("releases", ["lighthouse", "nothing", "quiet", "tides"], "")
  assert list.map(panel.items, fn(item) {
      #(item.source, option.or(item.title, item.text), item.url, item.links)
    })
    == [
      #(
        Some("port/tides"),
        Some("v0.9"),
        Some("https://forge.example/v0.9"),
        [],
      ),
      #(
        Some("lighthouse"),
        Some("v2.1.0"),
        Some("https://forge.example/v2.1.0"),
        [panel.Link("v2.0.1", "https://forge.example/v2.0.1")],
      ),
      #(None, Some("Could not read number 2 of the list."), None, []),
    ]
}

pub fn a_release_says_when_it_came_out_test() {
  let assert Fresh(panel) = releases("releases-date", ["tides"], "")
  let assert [item] = panel.items
  let yesterday = clock.from_day_number(clock.day_number(today()) - 1)
  assert item.text == Some(clock.date_text(yesterday))
}

pub fn only_new_releases_count_test() {
  let assert Fresh(panel) =
    releases("releases-window", ["lighthouse", "quiet"], "within_days = 2")
  let assert [item] = panel.items
  assert item.title == Some("v2.1.0")
  assert item.links == []

  let assert Fresh(panel) = releases("releases-none", ["quiet"], "")
  let assert [item] = panel.items
  assert item.text == Some("No new releases.")
}

pub fn releases_that_cannot_be_read_test() {
  assert releases("releases-down", ["nothing"], "")
    == Failed("the server answered HTTP 404")
  assert releases("releases-undated", ["undated"], "")
    == Failed("the feed has no dates")
  let problem = refused("type = \"releases\"\nurls = [\"ftp://a.example/key\"]")
  assert !string.contains(problem, "key")
}

pub fn calendar_test() {
  let panel =
    made(
      "calendar",
      "type = \"calendar\"\nurls = \"@/calendar.ics, @/nothing\"\ndays_ahead = 1",
      day(24),
    )
  assert list.map(panel.items, fn(item) {
      #(item.group, item.value, option.or(item.title, item.text))
    })
    == [
      #(Some("Today"), Some("09:30"), Some("Morning call")),
      #(Some("Today"), Some("18:30"), Some("Swimming with Ana, then dinner")),
      #(Some("Tomorrow"), Some("09:30"), Some("Morning call")),
      #(Some("Tomorrow"), Some("18:30"), Some("Swimming with Ana, then dinner")),
      #(None, None, Some("One calendar could not be read.")),
    ]
}

pub fn a_day_with_nothing_on_says_so_test() {
  let panel =
    made(
      "calendar-free",
      "type = \"calendar\"\nurls = \"@/calendar.ics\"",
      calendar.Date(2025, calendar.June, 1),
    )
  let assert [item] = panel.items
  assert item.text == Some("Nothing planned.")
}

pub fn calendar_addresses_stay_secret_test() {
  let problem = refused("type = \"calendar\"\nurls = \"ftp://a.example/key\"")
  assert !string.contains(problem, "key")
  assert state(
      "calendar-down",
      "type = \"calendar\"\nurls = \"@/key.ics\"",
      day(24),
    )
    == Failed("the server answered HTTP 404")
}

/// Why settings can't be used.
fn refused(values: String) -> String {
  let assert Error([problem]) =
    config.boot("[settings.panels.it]\n" <> values, dict.new())
  settings.describe(problem)
}

pub fn history_test() {
  let wikipedia = "type = \"history\"\nwikipedia_url = \"@/wikipedia\"\n"
  let years = fn(panel: Panel) {
    list.map(panel.items, fn(item) { item.value })
  }
  let panel = made("history", wikipedia <> "max_items = 2", day(24))
  assert panel.title == "On this day"
  assert years(panel) == [Some("1818"), Some("1968")]

  // Events come before births.
  let panel =
    made(
      "history-kagi",
      wikipedia
        <> "source = \"kagi\"\nkagi_url = \"@/kagi.json\"\nmax_items = 1",
      clock.now("UTC").date,
    )
  let assert [item] = panel.items
  assert item.text == Some("William was crowned.")
  assert item.url == Some("https://en.wikipedia.example/wiki/William")

  // Without Kagi there is still history.
  let panel =
    made(
      "history-fallback",
      wikipedia <> "source = \"kagi\"\nkagi_url = \"@/nothing\"",
      day(24),
    )
  assert list.length(panel.items) == 4
}

pub fn wikipedia_test() {
  let source = "type = \"wikipedia\"\nwikipedia_url = \"@/wikipedia\"\n"
  let assert [item] = made("wikipedia", source, day(24)).items
  assert item.title == Some("Tidal clock")
  let picture =
    made("wikipedia-picture", source <> "show = \"picture\"", day(24))
  let assert [item] = picture.items
  assert picture.display == panel.Picture
  assert item.source == Some("Ana Lima, CC BY-SA 4.0")
  assert item.image == Some("https://images.example/harbour.jpg")
}

pub fn a_language_cannot_change_the_address_test() {
  assert string.contains(
    refused("type = \"wikipedia\"\nlanguage = \"evil.example/\""),
    "must be the code of a Wikipedia",
  )
}

pub fn archive_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let ctx = support.context("archive", "[settings.panels.it]
type = \"archive\"
[settings.reader]
url = \"" <> url <> "/greader\"
user = \"demo\"
password = \"demo\"")
  let assert Ok(config) = db.with(ctx.database, config.current(ctx.boot, _))
  let state = fn(date) {
    let assert Ok(Nil) = edition.make(ctx.database, config, date, support.quiet)
    let assert Ok([entry]) = db.with(ctx.database, edition.entries(_, date))
    entry.state
  }
  let assert Fresh(panel) = state(today())
  let assert [item] = panel.items
  assert item.title == Some("The compost essay")
  assert item.url == Some("/articles/1003")
  // It can be read here, but is not news.
  let assert Ok(Ok(_)) = db.with(ctx.database, article.find(_, "1003"))
  let assert Ok([]) =
    db.with(ctx.database, article.for_edition(_, today(), clock.unix_now()))

  // The only old one there is does not come back.
  let next = clock.from_day_number(clock.day_number(today()) + 1)
  assert state(next) == Failed("there is no article that old")
}

pub fn picking_from_the_archive_test() {
  let ids = ["a", "b", "c", "d", "e"]
  assert archive.pick([], 7, 3) == []
  assert list.length(archive.pick(ids, 7, 3)) == 3
  assert list.sort(archive.pick(ids, 7, 9), string.compare) == ids
  assert archive.pick(ids, 7, 1) != archive.pick(ids, 8, 1)
}
