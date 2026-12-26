import gazeta/ics.{AllDay, Entry, From, Until}
import gazeta/support.{day}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar.{type Date, Date}

fn events(of: List(String)) -> List(ics.Event) {
  let event = fn(lines) { "BEGIN:VEVENT\r\n" <> lines <> "\r\nEND:VEVENT\r\n" }
  let assert Ok(events) =
    ics.parse(
      "BEGIN:VCALENDAR\r\n"
      <> string.concat(list.map(of, event))
      <> "END:VCALENDAR\r\n",
    )
  events
}

fn on(of: List(String), date: Date) -> List(ics.Entry) {
  ics.on(events(of), date, "Europe/Paris")
}

/// The days of December 2026 on which it happens.
fn december(lines: String) -> List(Int) {
  let events = events([lines])
  list.filter(days(1, []), fn(number) {
    ics.on(events, day(number), "Europe/Paris") != []
  })
}

fn days(from: Int, found: List(Int)) -> List(Int) {
  case from > 31 {
    True -> list.reverse(found)
    False -> days(from + 1, [from, ..found])
  }
}

pub fn a_day_is_told_in_the_readers_time_test() {
  let of = [
    "SUMMARY:Late\r\nDTSTART:20261224T190000Z\r\nDTEND:20261224T200000Z",
    "SUMMARY:Lisbon\r\nDTSTART;TZID=Europe/Lisbon:20261224T090000",
    "SUMMARY:Anywhere\r\nDTSTART:20261224T080000",
    "SUMMARY:Unknown zone\r\nDTSTART;TZID=\"Some: Office Time\":20261224T070000",
    "SUMMARY:Holiday\r\nDTSTART;VALUE=DATE:20261224\r\nDTEND;VALUE=DATE:20261225",
    "SUMMARY:Tomorrow in Paris\r\nDTSTART:20261224T233000Z",
  ]
  assert list.map(on(of, day(24)), fn(entry) { #(entry.summary, entry.when) })
    == [
      #("Holiday", AllDay),
      #("Unknown zone", From(420)),
      #("Anywhere", From(480)),
      #("Lisbon", From(600)),
      #("Late", From(1200)),
    ]
  assert on(of, day(25)) == [Entry("Tomorrow in Paris", None, From(30))]
}

pub fn long_events_show_on_every_day_test() {
  let trip = [
    "SUMMARY:Trip\r\nDTSTART:20261222T170000Z\r\nDTEND:20261224T090000Z",
  ]
  let when = fn(number) { list.map(on(trip, day(number)), fn(e) { e.when }) }
  assert list.map([21, 22, 23, 24, 25], when)
    == [[], [From(1080)], [AllDay], [Until(600)], []]
  assert december("DTSTART;VALUE=DATE:20261230\r\nDTEND;VALUE=DATE:20270103")
    == [30, 31]
  // It ends as the day begins, so it is not part of that day.
  assert december("DTSTART:20261210T200000\r\nDURATION:PT4H") == [10]
}

pub fn text_is_unfolded_and_unescaped_test() {
  assert on(
      [
        "SUMMARY:Dinner\\, at\r\n  Ana\\'s\r\nLOCATION:Here\\nThere\r\nDTSTART:20261224T200000\r\nBEGIN:VALARM\r\nSUMMARY:Alarm\r\nEND:VALARM",
      ],
      day(24),
    )
    == [Entry("Dinner, at Ana\\'s", Some("Here There"), From(1200))]
}

pub fn repeating_test() {
  let repeats = fn(start, rule) {
    december("DTSTART:" <> start <> "T100000\r\nRRULE:" <> rule)
  }
  assert repeats("20261220", "FREQ=DAILY;COUNT=3") == [20, 21, 22]
  assert repeats("20261220", "FREQ=DAILY;INTERVAL=5") == [20, 25, 30]
  assert repeats("20261201", "FREQ=WEEKLY;BYDAY=TU,TH;UNTIL=20261211")
    == [1, 3, 8, 10]
  assert repeats("20261130", "FREQ=WEEKLY;INTERVAL=2") == [14, 28]
  assert repeats("20260131", "FREQ=MONTHLY") == [31]
  assert repeats("20260130", "FREQ=MONTHLY;BYDAY=-1FR") == [25]
  assert repeats("20260113", "FREQ=MONTHLY;BYDAY=2TU") == [8]
  assert repeats("20260131", "FREQ=MONTHLY;BYMONTHDAY=-1") == [31]
  assert repeats("20260130", "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1")
    == [31]
  assert repeats("20001224", "FREQ=YEARLY") == [24]
  assert repeats("20261226", "FREQ=YEARLY;COUNT=1") == [26]
  // Not understood: only its first day is certain.
  assert repeats("20261220", "FREQ=DAILY;BYHOUR=3") == [20]
}

pub fn single_occurrences_can_move_or_go_test() {
  let of = [
    "UID:a\r\nSUMMARY:Class\r\nDTSTART;TZID=Europe/Paris:20261221T100000\r\nRRULE:FREQ=DAILY\r\nEXDATE;TZID=Europe/Paris:20261222T100000",
    "UID:a\r\nSUMMARY:Class, later\r\nRECURRENCE-ID:20261223T090000Z\r\nDTSTART;TZID=Europe/Paris:20261223T150000",
    "UID:a\r\nSTATUS:CANCELLED\r\nRECURRENCE-ID;TZID=Europe/Paris:20261224T100000\r\nDTSTART;TZID=Europe/Paris:20261224T100000",
  ]
  let titles = fn(number) { list.map(on(of, day(number)), fn(e) { e.summary }) }
  assert list.map([21, 22, 23, 24, 25], titles)
    == [["Class"], [], ["Class, later"], [], ["Class"]]
}

pub fn times_follow_daylight_saving_test() {
  let of = [
    "SUMMARY:Call\r\nDTSTART;TZID=America/New_York:20260105T090000\r\nRRULE:FREQ=DAILY",
  ]
  let when = fn(month, number) {
    list.map(on(of, Date(2026, month, number)), fn(entry) { entry.when })
  }
  assert when(calendar.February, 2) == [From(900)]
  // New York changes its clocks three weeks before Paris.
  assert when(calendar.March, 16) == [From(840)]
  assert when(calendar.April, 6) == [From(900)]
}

pub fn anything_else_is_refused_test() {
  let assert Error(_) = ics.parse("<html>Sign in</html>")
  let assert Error(_) = ics.parse("")
  // One event without a start does not cost the others.
  assert on(["SUMMARY:No start", "DTSTART:20261224T100000"], day(24))
    == [Entry("Busy", None, From(600))]
}
