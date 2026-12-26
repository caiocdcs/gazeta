import fake_server
import gazeta/announcement
import gazeta/clock
import gazeta/config
import gazeta/db
import gazeta/edition.{Entry, Failed, Fresh}
import gazeta/fetch
import gazeta/panel.{Item, Link, Panel}
import gazeta/press
import gazeta/support
import gazeta/trouble
import gleam/dict
import gleam/int
import gleam/option.{Some}
import gleam/string
import gleam/time/calendar

fn file(ntfy: String) -> String {
  "public_url = \"https://paper.example\"
[settings]
publish_at = \"00:00\"
[settings.panels.news]
type = \"news\"
" <> ntfy
}

fn sent(url: String) -> List(String) {
  let assert Ok(body) = fetch.get(url <> "/ntfy/sent", query: [], headers: [])
  case body {
    "" -> []
    _ -> string.split(body, "\n")
  }
}

pub fn an_edition_is_announced_once_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let ctx = support.context("announced", file(""))
  let perform = fn(address, message) {
    let settings = "[settings.notify]\ntopic = \"paper\"\n" <> address
    let assert Ok(boot) = config.boot(file(settings), dict.new())
    press.perform(boot, ctx.database, message)
  }
  let troubles = fn() {
    let assert Ok(troubles) = db.with(ctx.database, trouble.all)
    troubles
  }
  let right = "url = \"" <> url <> "/ntfy\""
  // Out, but there is nobody to tell.
  perform("", press.Check)
  assert sent(url) == []
  assert troubles() == []

  // The server is not there; the next one tries again.
  perform("url = \"" <> url <> "/nothing\"", press.Check)
  let assert [trouble.Trouble(topic: trouble.Announcement, ..)] = troubles()
  perform(right, press.Check)
  let assert [push] = sent(url)
  let today = calendar.to_rfc3339_full_date(clock.now("UTC").date)
  assert string.contains(push, "\"topic\":\"paper\"")
  assert string.contains(push, "https://paper.example/" <> today)
  assert troubles() == []

  // Neither a restart nor making it again is news.
  perform(right, press.Check)
  perform(right, press.MakeEdition(clock.monotonic_ms() + 1000))
  assert sent(url) == [push]
}

pub fn a_push_has_the_top_stories_test() {
  let assert Ok(boot) = config.boot(file(""), dict.new())
  let config = config.from_layers(boot, dict.new())
  let story =
    Item(..panel.empty_item(), title: Some("A story"), links: [
      Link("Wire", "/articles/1"),
    ])
  let article = Item(..panel.empty_item(), title: Some("An article"))
  let push = fn(state) {
    announcement.push(
      [Entry("news", state, "")],
      config,
      "https://paper.example",
      support.day(27),
    )
  }
  let news = fn(items) {
    push(Fresh(Panel("News", panel.Listed, option.None, items)))
  }
  let told = news([story, article])
  assert told.title == "Gazeta: Sunday 27 December"
  assert told.message == "• A story"
  assert told.click == "https://paper.example/2026-12-27"
  assert news([article]).message == "• An article"
  assert push(Failed("no feeds")).message == "Today's edition is out."
}
