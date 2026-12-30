import fake_server
import gazeta/clock.{Now}
import gazeta/config
import gazeta/db
import gazeta/edition
import gazeta/panel
import gazeta/support.{as_owner, get, handle}
import gazeta/together
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar.{Date, December, October}
import gleam/time/timestamp
import wisp/simulate

const thursday = Date(2026, December, 24)

fn make(name: String, file: String) {
  let ctx = support.context(name, file)
  let assert Ok(result) =
    db.with(ctx.database, fn(conn) {
      use config <- result.try(config.current(ctx.boot, conn))
      use Nil <- result.try(edition.make(
        ctx.database,
        config,
        thursday,
        support.quiet,
      ))
      use entries <- result.map(edition.entries(conn, thursday))
      #(entries, edition.arrange(entries, config, thursday))
    })
  result
}

pub fn a_failing_panel_does_not_stop_the_others_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let #(entries, shown) = make("failing", "
[settings]
layout = [\"weather\"]
[settings.panels.a-broken]
type = \"http\"
url = \"" <> url <> "/not-a-panel\"
[settings.panels.b-missing]
type = \"http\"
url = \"" <> url <> "/secret-in-the-path\"
[settings.panels.c-incomplete]
type = \"weather\"
[settings.panels.d-fine]
type = \"http\"
url = \"" <> url <> "/private\"
token = \"right\"
title = \"Renamed\"
[settings.panels.e-friday]
type = \"http\"
url = \"" <> url <> "/panel\"
days = [\"fri\"]
[settings.panels.f-off]
type = \"http\"
url = \"" <> url <> "/panel\"
enabled = false
[settings.panels.weather]
type = \"weather\"
latitude = 1
longitude = 2
url = \"" <> url <> "/forecast\"
")
  assert list.map(shown, fn(placed) { #(placed.id, placed.panel.title) })
    == [#("weather", "Weather"), #("d-fine", "Renamed")]
  let reason = fn(entry: edition.Entry) {
    case entry.state {
      edition.Failed(reason) -> Some(reason)
      edition.Fresh(_) | edition.Stale(..) -> None
    }
  }
  assert list.map(entries, fn(entry) { #(entry.id, reason(entry)) })
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
    == [
      #("a-broken", Some("not valid JSON")),
      // Never the address.
      #("b-missing", Some("the server answered HTTP 404")),
      #("c-incomplete", Some("latitude: is required; longitude: is required")),
      #("d-fine", None),
      #("weather", None),
    ]
}

pub fn a_failure_keeps_the_last_good_panel_test() {
  let ctx = support.context("keeps", "")
  let assert Ok(panel) = panel.from_json(fake_server.panel)
  let assert Ok([entry]) =
    db.with(ctx.database, fn(conn) {
      let assert Ok(Nil) = edition.save(conn, thursday, "a", Ok(panel))
      let assert Ok(Nil) = edition.save(conn, thursday, "a", Error("down"))
      edition.entries(conn, thursday)
    })
  assert entry.state == edition.Stale(panel, "down")
}

pub fn panels_are_as_wide_as_told_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let source = "\ntype = \"http\"\nurl = \"" <> url <> "/panel\"\n"
  let #(_, shown) =
    make(
      "widths",
      "[settings.panels.a]"
        <> source
        <> "[settings.panels.b]"
        <> source
        <> "width = \"narrow\"\n[settings.panels.c]\ntype = \"weather\"\nlatitude = 1\nlongitude = 2\nurl = \""
        <> url
        <> "/forecast\"",
    )
  assert list.map(shown, fn(placed) { #(placed.id, placed.is_wide) })
    == [#("a", True), #("b", False), #("c", False)]
}

pub fn order_test() {
  let entries = [#("a", 1), #("b", 2), #("c", 3)]
  assert edition.order(entries, ["c", "gone", "a", "c"])
    == [#("c", 3), #("a", 1), #("b", 2)]
}

pub fn an_edition_is_due_once_its_time_has_come_test() {
  assert !edition.is_due(Now(thursday, 389), 390, False)
  assert edition.is_due(Now(thursday, 390), 390, False)
  assert edition.is_due(Now(thursday, 1000), 390, False)
  assert !edition.is_due(Now(thursday, 1000), 390, True)
}

pub fn the_clock_follows_daylight_saving_test() {
  let at = fn(text) {
    let assert Ok(moment) = timestamp.parse_rfc3339(text)
    clock.at(moment, "Europe/Lisbon")
  }
  // Clocks go back on 25 October 2026 at 02:00.
  assert at("2026-10-24T05:30:00Z") == Now(Date(2026, October, 24), 390)
  assert at("2026-10-25T06:30:00Z") == Now(Date(2026, October, 25), 390)
  assert at("2026-10-24T23:30:00Z") == Now(Date(2026, October, 25), 30)
}

pub fn work_that_crashes_or_hangs_is_contained_test() {
  assert together.run(
      [
        fn() { 1 },
        fn() { panic as "expected in this test" },
        fn() {
          process.sleep(5000)
          3
        },
        fn() { 4 },
      ],
      300,
    )
    == [Ok(1), Error("crashed"), Error("took too long"), Ok(4)]
  // Nothing is left behind for whoever asked.
  let leftover =
    process.new_selector() |> process.select_other(fn(message) { message })
  assert process.selector_receive(leftover, 50) == Error(Nil)
}

pub fn what_is_missing_is_said_today_test() {
  let ctx =
    support.context(
      "missing",
      "
[settings.panels.backups]
type = \"push\"
title = \"Last night's backups\"
[settings.panels.incomplete]
type = \"weather\"
[settings.panels.late]
type = \"push\"
[settings.panels.off]
type = \"push\"
enabled = false
",
    )
  let session = support.sign_up(ctx)
  let today = clock.now("UTC").date
  let yesterday = clock.from_day_number(clock.day_number(today) - 1)
  let assert Ok(good) = panel.from_json(fake_server.panel)
  let assert Ok(Nil) =
    db.with(ctx.database, fn(conn) {
      use date <- list.try_each([yesterday, today])
      use Nil <- result.try(edition.save(conn, date, "fine", Ok(good)))
      use Nil <- result.try(edition.save(conn, date, "late", Ok(good)))
      use Nil <- result.try(
        list.try_each(["late", "backups", "incomplete", "off", "gone"], fn(id) {
          edition.save(conn, date, id, Error("down"))
        }),
      )
      edition.publish(conn, date)
    })
  let page = fn(path) {
    handle(get(path) |> as_owner(session), ctx) |> simulate.read_body
  }
  let assert Ok(config) = db.with(ctx.database, config.current(ctx.boot, _))
  let assert Ok(entries) = db.with(ctx.database, edition.entries(_, today))
  assert edition.missing(entries, config, today)
    == ["Last night's backups", "incomplete"]
  assert string.contains(page("/"), "class=\"missing\"")
  assert !string.contains(
    page("/" <> calendar.to_rfc3339_full_date(yesterday)),
    "class=\"missing\"",
  )
}
