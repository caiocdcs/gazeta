import fake_server
import gazeta/activity.{
  ArticleDone, Began, Idle, Making, PanelDone, SummingUp, Syncing,
}
import gazeta/clock
import gazeta/config
import gazeta/db
import gazeta/edition.{Failed, Fresh}
import gazeta/press
import gazeta/support
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string

fn file(url: String, password: String, forecast: String) -> String {
  string.replace("
[settings]
publish_at = \"00:00\"
[settings.reader]
url = \"URL/greader\"
user = \"demo\"
password = \"" <> password <> "\"
[settings.extract]
enabled = false
[settings.panels.news]
type = \"news\"
[settings.panels.weather]
type = \"weather\"
latitude = 1
longitude = 1
url = \"" <> forecast <> "\"
[settings.panels.broken]
type = \"weather\"
", "URL", url)
}

pub fn an_edition_mends_itself_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let good = url <> "/forecast"
  let ctx = support.context("mends", file(url, "wrong", good))
  let check = fn(password, forecast) {
    let assert Ok(boot) = config.boot(file(url, password, forecast), dict.new())
    press.perform(boot, ctx.database, press.Check)
  }
  let state = fn(id) {
    let today = clock.now("UTC").date
    let assert Ok(entries) = db.with(ctx.database, edition.entries(_, today))
    let assert Ok(entry) = list.find(entries, fn(entry) { entry.id == id })
    entry.state
  }
  check("wrong", good)
  let assert Failed("no feed reader has synced yet" <> _) = state("news")
  let assert Fresh(_) = state("weather")

  // The weather would fail now, but it was fine and is left alone.
  check("demo", url <> "/nothing")
  let assert Fresh(_) = state("news")
  let assert Fresh(_) = state("weather")

  let assert Ok(boot) = config.boot(file(url, "demo", good), dict.new())
  let assert Ok(config) = db.with(ctx.database, config.current(boot, _))
  let today = clock.now("UTC").date
  let assert Ok(entries) = db.with(ctx.database, edition.entries(_, today))
  // Nothing left to try: settings don't mend themselves.
  assert edition.broken(entries, config, today) == []
  assert edition.broken([], config, today) == ["news", "weather"]
}

pub fn mending_has_its_pace_test() {
  assert press.is_mend_due(None, 0)
  assert !press.is_mend_due(Some(0), 899_999)
  assert press.is_mend_due(Some(0), 900_000)
}

pub fn work_can_be_followed_test() {
  let assert Ok(started) = activity.start(None)
  let follower = process.new_subject()
  activity.tell(started.data, Began(Syncing))
  activity.follow(started.data, follower)
  assert process.receive(follower, 500) == Ok(Syncing)
  activity.tell(started.data, Began(Making(["news", "word"])))
  activity.tell(started.data, PanelDone("word"))
  assert process.receive(follower, 500) == Ok(Making(["news", "word"]))
  assert process.receive(follower, 500) == Ok(Making(["news"]))
}

pub fn late_news_changes_nothing_test() {
  assert activity.apply(SummingUp(2), ArticleDone) == SummingUp(1)
  assert activity.apply(SummingUp(0), ArticleDone) == SummingUp(0)
  assert activity.apply(Idle, ArticleDone) == Idle
  assert activity.apply(Idle, PanelDone("news")) == Idle
}
