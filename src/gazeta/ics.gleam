//// Reads iCalendar files and tells what is on a day.
////
//// Repeating events follow the parts of RFC 5545 that calendar apps offer:
//// daily, weekly, monthly and yearly, with intervals, weekdays, days of the
//// month, months, positions, a count and an end. An event with any other
//// rule only shows on its first day.

import gazeta/clock
import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order.{type Order}
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date, type DayOfWeek, Date}
import gleam/time/duration
import gleam/time/timestamp.{type Timestamp}

pub opaque type Event {
  Event(
    uid: String,
    summary: String,
    location: Option(String),
    start: Moment,
    /// Days for a whole-day event, else seconds.
    length: Int,
    rule: Option(Rule),
    excluded: List(Moment),
    /// The occurrence of a repeating event this one stands for.
    replaces: Option(Moment),
    cancelled: Bool,
  )
}

type Moment {
  Day(Date)
  /// Minutes since midnight in `zone`; without one, wherever the reader is.
  Time(date: Date, minutes: Int, zone: Option(String))
}

type Rule {
  Rule(
    frequency: Frequency,
    interval: Int,
    count: Option(Int),
    until: Option(Moment),
    /// With which one of the month, or 0 for all.
    weekdays: List(#(Int, DayOfWeek)),
    month_days: List(Int),
    months: List(Int),
    positions: List(Int),
    week_starts: DayOfWeek,
  )
}

type Frequency {
  Daily
  Weekly
  Monthly
  Yearly
}

/// What an event is to one day.
pub type Entry {
  Entry(summary: String, location: Option(String), when: When)
}

pub type When {
  AllDay
  /// Minutes since midnight.
  From(Int)
  /// It began on an earlier day.
  Until(Int)
}

// --- A day ------------------------------------------------------------------

/// What is on `date` in `zone`, whole days first, then by time.
pub fn on(events: List(Event), date: Date, zone: String) -> List(Entry) {
  let replaced =
    list.filter_map(events, fn(event) {
      use moment <- result.map(option.to_result(event.replaces, Nil))
      #(event.uid, moment)
    })
    |> list.group(fn(entry) { entry.0 })
    |> dict.map_values(fn(_, entries) { list.map(entries, fn(e) { e.1 }) })
  let day = clock.day_number(date)
  list.filter(events, fn(event) { !event.cancelled })
  |> list.flat_map(entries(_, replaced, day, zone))
  |> list.sort(fn(a, b) {
    order.break_tie(
      in: compare_when(a.when, b.when),
      with: string.compare(a.summary, b.summary),
    )
  })
}

fn compare_when(a: When, b: When) -> Order {
  let position = fn(when) {
    case when {
      AllDay -> -2
      Until(_) -> -1
      From(minutes) -> minutes
    }
  }
  int.compare(position(a), position(b))
}

fn entries(
  event: Event,
  replaced: Dict(String, List(Moment)),
  day: Int,
  zone: String,
) -> List(Entry) {
  let without = case event.replaces {
    Some(_) -> event.excluded
    None ->
      dict.get(replaced, event.uid)
      |> result.unwrap([])
      |> list.append(event.excluded)
  }
  let without = list.map(without, day_in_zone_of(_, event.start, zone))
  // The days it could have started on and still touch this one. Zones differ
  // by up to a day either way.
  let #(earliest, latest) = case event.start {
    Day(_) -> #(day - event.length + 1, day)
    Time(..) -> #(day - event.length / 86_400 - 2, day + 1)
  }
  up_to(int.max(earliest, day - longest), latest)
  |> list.filter(fn(start) {
    occurs(event, start, zone) && !list.contains(without, start)
  })
  |> list.filter_map(when(event, _, day, zone))
  |> list.map(Entry(event.summary, event.location, _))
}

/// Days an event is followed for.
const longest = 400

fn when(event: Event, start: Int, day: Int, zone: String) -> Result(When, Nil) {
  case event.start {
    Day(_) -> Ok(AllDay)
    Time(minutes:, zone: own, ..) -> {
      let date = clock.from_day_number(start)
      use starts <- result.try(moment(date, minutes, own, zone))
      let ends = timestamp.add(starts, duration.seconds(event.length))
      let #(start_day, start_minutes) = local(starts, zone)
      let #(end_day, end_minutes) = local(ends, zone)
      case int.compare(start_day, day) {
        order.Eq -> Ok(From(start_minutes))
        order.Gt -> Error(Nil)
        order.Lt if end_day > day -> Ok(AllDay)
        order.Lt if end_day == day && end_minutes > 0 -> Ok(Until(end_minutes))
        order.Lt -> Error(Nil)
      }
    }
  }
}

fn local(moment: Timestamp, zone: String) -> #(Int, Int) {
  let clock.Now(date:, minutes:) = clock.at(moment, zone)
  #(clock.day_number(date), minutes)
}

/// Some programs name zones their own way; those count as the reader's.
fn moment(
  date: Date,
  minutes: Int,
  own: Option(String),
  readers: String,
) -> Result(Timestamp, Nil) {
  clock.moment(date, minutes, option.unwrap(own, readers))
  |> result.lazy_or(fn() { clock.moment(date, minutes, readers) })
}

/// The day of `moment`, seen from the zone in which an event starts.
fn day_in_zone_of(moment: Moment, start: Moment, zone: String) -> Int {
  let day = fn(date) { clock.day_number(date) }
  case moment, start {
    Time(date:, minutes:, zone: Some(_) as own), Time(zone: Some(other), ..)
      if own != Some(other)
    ->
      case
        clock.is_zone(other),
        clock.moment(date, minutes, option.unwrap(own, zone))
      {
        True, Ok(found) -> local(found, other).0
        _, _ -> day(date)
      }
    Time(date:, ..), _ | Day(date), _ -> day(date)
  }
}

// --- Repeating --------------------------------------------------------------

fn occurs(event: Event, day: Int, zone: String) -> Bool {
  let start = clock.day_number(first_date(event.start))
  use <- bool.guard(day == start, True)
  case event.rule {
    None -> False
    Some(rule) -> {
      let in_time = case rule.until {
        Some(until) -> day <= day_in_zone_of(until, event.start, zone)
        None -> True
      }
      use <- bool.guard(day < start || !in_time, False)
      use <- bool.guard(!matches(rule, start, day), False)
      case rule.count {
        None -> True
        Some(count) ->
          // The first day counts, whether it fits the rule or not.
          1 + list.count(up_to(start + 1, day), matches(rule, start, _))
          <= count
      }
    }
  }
}

fn first_date(moment: Moment) -> Date {
  case moment {
    Day(date) | Time(date:, ..) -> date
  }
}

fn matches(rule: Rule, start: Int, day: Int) -> Bool {
  let first = clock.from_day_number(start)
  let date = clock.from_day_number(day)
  let weekday = calendar.day_of_week(date)
  let months = fn(date: Date) {
    date.year * 12 + calendar.month_to_int(date.month)
  }
  let every = fn(passed) { passed % rule.interval == 0 }
  let in_month =
    rule.months == []
    || list.contains(rule.months, calendar.month_to_int(date.month))
  let on_weekday = list.any(rule.weekdays, fn(entry) { entry.1 == weekday })
  case rule.frequency {
    Daily ->
      every(day - start)
      && in_month
      && { rule.weekdays == [] || on_weekday }
      && {
        rule.month_days == []
        || list.contains(days_of_month(rule, date, first), date.day)
      }
    Weekly -> {
      let week = fn(day) { week_number(day, rule.week_starts) }
      every(week(day) - week(start))
      && in_month
      && case rule.weekdays {
        [] -> weekday == calendar.day_of_week(first)
        _ -> on_weekday
      }
    }
    Monthly ->
      every(months(date) - months(first))
      && in_month
      && list.contains(days_of_month(rule, date, first), date.day)
    Yearly ->
      every(date.year - first.year)
      && case rule.months {
        [] -> date.month == first.month
        _ -> in_month
      }
      && list.contains(days_of_month(rule, date, first), date.day)
  }
}

/// The days a rule picks in the month of `date`.
fn days_of_month(rule: Rule, date: Date, first: Date) -> List(Int) {
  let last = last_day(date)
  let days =
    list.filter(up_to(1, last), fn(day) {
      let on_day = fn(wanted) { wanted == day || wanted == day - last - 1 }
      let is_nth = fn(entry: #(Int, DayOfWeek)) {
        let #(nth, weekday) = entry
        calendar.day_of_week(Date(..date, day:)) == weekday
        && {
          nth == 0
          || nth == { day - 1 } / 7 + 1
          || nth == { day - last } / 7 - 1
        }
      }
      case rule.month_days, rule.weekdays {
        [], [] -> day == first.day
        month_days, [] -> list.any(month_days, on_day)
        [], weekdays -> list.any(weekdays, is_nth)
        month_days, weekdays ->
          list.any(month_days, on_day) && list.any(weekdays, is_nth)
      }
    })
  case rule.positions {
    [] -> days
    positions -> {
      let count = list.length(days)
      list.index_map(days, fn(day, index) { #(index + 1, day) })
      |> list.filter(fn(entry) {
        list.contains(positions, entry.0)
        || list.contains(positions, entry.0 - count - 1)
      })
      |> list.map(fn(entry) { entry.1 })
    }
  }
}

fn last_day(date: Date) -> Int {
  list.find([31, 30, 29], fn(day) { calendar.is_valid_date(Date(..date, day:)) })
  |> result.unwrap(28)
}

/// Both ends included.
fn up_to(from: Int, to: Int) -> List(Int) {
  case from > to {
    True -> []
    False -> int.range(to, from - 1, [], list.prepend)
  }
}

fn week_number(day: Int, starts: DayOfWeek) -> Int {
  // 1 January 1970 was a Thursday; count days from a Monday before it.
  { day + 700_003 - weekday_number(starts) } / 7
}

fn weekday_number(weekday: DayOfWeek) -> Int {
  case weekday {
    calendar.Monday -> 0
    calendar.Tuesday -> 1
    calendar.Wednesday -> 2
    calendar.Thursday -> 3
    calendar.Friday -> 4
    calendar.Saturday -> 5
    calendar.Sunday -> 6
  }
}

// --- Reading ----------------------------------------------------------------

type Property {
  Property(name: String, parameters: List(#(String, String)), value: String)
}

pub fn parse(text: String) -> Result(List(Event), String) {
  let lines =
    string.replace(text, "\r\n", "\n")
    // Long lines go on after a space.
    |> string.replace("\n ", "")
    |> string.replace("\n\t", "")
    |> string.split("\n")
    |> list.map(string.trim_end)
  case list.find(lines, fn(line) { line != "" }) {
    Ok("BEGIN:VCALENDAR") | Ok("\u{feff}BEGIN:VCALENDAR") ->
      Ok(collect(lines, None, 0, []))
    _ -> Error("this is not a calendar")
  }
}

/// `inside` holds the properties of the event being read, `depth` how many
/// parts of it, such as alarms, are open.
fn collect(
  lines: List(String),
  inside: Option(List(Property)),
  depth: Int,
  events: List(Event),
) -> List(Event) {
  case lines, inside {
    [], _ -> list.reverse(events)
    ["BEGIN:VEVENT", ..rest], None -> collect(rest, Some([]), 0, events)
    ["END:VEVENT", ..rest], Some(properties) ->
      case event(properties) {
        Ok(event) -> collect(rest, None, 0, [event, ..events])
        // One bad event is no reason to lose the others.
        Error(Nil) -> collect(rest, None, 0, events)
      }
    ["BEGIN:" <> _, ..rest], Some(_) -> collect(rest, inside, depth + 1, events)
    ["END:" <> _, ..rest], Some(_) -> collect(rest, inside, depth - 1, events)
    [line, ..rest], Some(properties) if depth == 0 ->
      case property(line) {
        Ok(property) ->
          collect(rest, Some([property, ..properties]), depth, events)
        Error(Nil) -> collect(rest, inside, depth, events)
      }
    [_, ..rest], _ -> collect(rest, inside, depth, events)
  }
}

/// `NAME;PARAMETER=value;OTHER="a:b":the value`
fn property(line: String) -> Result(Property, Nil) {
  use #(head, value) <- result.try(split_value(line, ""))
  case string.split(head, ";") {
    [name, ..parameters] ->
      Ok(Property(
        name: string.uppercase(name),
        parameters: list.filter_map(parameters, fn(parameter) {
          use #(key, value) <- result.map(string.split_once(parameter, "="))
          #(string.uppercase(key), string.replace(value, "\"", ""))
        }),
        value:,
      ))
    [] -> Error(Nil)
  }
}

/// Splits at the first colon outside quotes.
fn split_value(line: String, head: String) -> Result(#(String, String), Nil) {
  use #(before, after) <- result.try(string.split_once(line, ":"))
  let head = head <> before
  case list.length(string.split(head, "\"")) % 2 {
    1 -> Ok(#(head, after))
    _ -> split_value(after, head <> ":")
  }
}

fn event(properties: List(Property)) -> Result(Event, Nil) {
  let find = fn(name) {
    list.find(properties, fn(property) { property.name == name })
  }
  let text = fn(name) {
    find(name)
    |> result.map(fn(property) { unescape(property.value) })
    |> result.unwrap("")
  }
  use start <- result.map(result.try(find("DTSTART"), read_moment))
  Event(
    uid: text("UID"),
    summary: case text("SUMMARY") {
      "" -> "Busy"
      summary -> summary
    },
    location: case text("LOCATION") {
      "" -> None
      location -> Some(location)
    },
    start:,
    length: length(start, find),
    rule: result.try(find("RRULE"), fn(property) { rule(property.value) })
      |> option.from_result,
    excluded: list.filter(properties, fn(property) { property.name == "EXDATE" })
      |> list.flat_map(fn(property) {
        string.split(property.value, ",")
        |> list.filter_map(fn(value) {
          read_moment(Property(..property, value:))
        })
      }),
    replaces: result.try(find("RECURRENCE-ID"), read_moment)
      |> option.from_result,
    cancelled: text("STATUS") == "CANCELLED",
  )
}

fn length(start: Moment, find: fn(String) -> Result(Property, Nil)) -> Int {
  let from_end = {
    use end <- result.try(result.try(find("DTEND"), read_moment))
    case start, end {
      Day(start), Day(end) ->
        Ok(clock.day_number(end) - clock.day_number(start))
      Time(..), Time(..) -> {
        use from <- result.try(moment(
          start.date,
          start.minutes,
          start.zone,
          "UTC",
        ))
        use to <- result.map(moment(end.date, end.minutes, end.zone, "UTC"))
        let #(seconds, _) =
          timestamp.difference(from, to) |> duration.to_seconds_and_nanoseconds
        seconds
      }
      _, _ -> Error(Nil)
    }
  }
  let from_duration = {
    use property <- result.try(find("DURATION"))
    use seconds <- result.map(read_duration(property.value))
    case start {
      Day(_) -> seconds / 86_400
      Time(..) -> seconds
    }
  }
  let length = result.or(from_end, from_duration) |> result.unwrap(0)
  case start {
    Day(_) -> int.max(length, 1)
    Time(..) -> int.max(length, 0)
  }
}

/// `20261224`, `20261224T093000` or `20261224T093000Z`
fn read_moment(property: Property) -> Result(Moment, Nil) {
  let value = string.trim(property.value)
  use date <- result.try(read_date(string.slice(value, 0, 8)))
  case string.slice(value, 8, 8) {
    "" -> Ok(Day(date))
    "T" <> time -> {
      use hours <- result.try(int.parse(string.slice(time, 0, 2)))
      use minutes <- result.try(int.parse(string.slice(time, 2, 2)))
      use <- bool.guard(hours > 23 || minutes > 59, Error(Nil))
      let zone = case string.ends_with(time, "Z") {
        True -> Some("UTC")
        False ->
          list.key_find(property.parameters, "TZID") |> option.from_result
      }
      Ok(Time(date:, minutes: hours * 60 + minutes, zone:))
    }
    _ -> Error(Nil)
  }
}

fn read_date(text: String) -> Result(Date, Nil) {
  let part = fn(from, length) { int.parse(string.slice(text, from, length)) }
  use year <- result.try(part(0, 4))
  use month <- result.try(result.try(part(4, 2), calendar.month_from_int))
  use day <- result.try(part(6, 2))
  let date = Date(year:, month:, day:)
  case calendar.is_valid_date(date) {
    True -> Ok(date)
    False -> Error(Nil)
  }
}

/// `P1DT2H30M`, in seconds.
fn read_duration(text: String) -> Result(Int, Nil) {
  case string.trim(text) {
    "P" <> parts | "+P" <> parts ->
      string.to_graphemes(parts)
      |> list.try_fold(#(0, ""), fn(state, character) {
        let #(total, digits) = state
        let add = fn(seconds) {
          use number <- result.map(int.parse(digits))
          #(total + number * seconds, "")
        }
        case character {
          "T" -> Ok(#(total, ""))
          "W" -> add(604_800)
          "D" -> add(86_400)
          "H" -> add(3600)
          "M" -> add(60)
          "S" -> add(1)
          digit -> Ok(#(total, digits <> digit))
        }
      })
      |> result.map(fn(state) { state.0 })
    _ -> Error(Nil)
  }
}

fn rule(text: String) -> Result(Rule, Nil) {
  let parts =
    string.split(string.uppercase(text), ";")
    |> list.filter_map(string.split_once(_, "="))
  let known = [
    "FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "BYMONTHDAY", "BYMONTH",
    "BYSETPOS", "WKST",
  ]
  use <- bool.guard(
    list.any(parts, fn(part) { !list.contains(known, part.0) }),
    Error(Nil),
  )
  let numbers = fn(name) {
    case list.key_find(parts, name) {
      Ok(value) -> list.try_map(string.split(value, ","), int.parse)
      Error(Nil) -> Ok([])
    }
  }
  let number = fn(name) {
    case numbers(name) {
      Ok([]) -> Ok(None)
      Ok([number]) if number > 0 -> Ok(Some(number))
      _ -> Error(Nil)
    }
  }
  use frequency <- result.try(case list.key_find(parts, "FREQ") {
    Ok("DAILY") -> Ok(Daily)
    Ok("WEEKLY") -> Ok(Weekly)
    Ok("MONTHLY") -> Ok(Monthly)
    Ok("YEARLY") -> Ok(Yearly)
    _ -> Error(Nil)
  })
  use interval <- result.try(number("INTERVAL"))
  use count <- result.try(number("COUNT"))
  use until <- result.try(case list.key_find(parts, "UNTIL") {
    Ok(value) -> read_moment(Property("UNTIL", [], value)) |> result.map(Some)
    Error(Nil) -> Ok(None)
  })
  use weekdays <- result.try(case list.key_find(parts, "BYDAY") {
    Ok(value) -> list.try_map(string.split(value, ","), nth_weekday)
    Error(Nil) -> Ok([])
  })
  use month_days <- result.try(numbers("BYMONTHDAY"))
  use months <- result.try(numbers("BYMONTH"))
  use positions <- result.try(numbers("BYSETPOS"))
  use week_starts <- result.map(case list.key_find(parts, "WKST") {
    Ok(name) -> read_weekday(name)
    Error(Nil) -> Ok(calendar.Monday)
  })
  Rule(
    frequency:,
    interval: option.unwrap(interval, 1),
    count:,
    until:,
    weekdays:,
    month_days:,
    months:,
    positions:,
    week_starts:,
  )
}

/// `MO`, or `-1FR` for the last Friday.
fn nth_weekday(text: String) -> Result(#(Int, DayOfWeek), Nil) {
  use weekday <- result.try(read_weekday(string.slice(text, -2, 2)))
  case string.drop_end(text, 2) {
    "" -> Ok(#(0, weekday))
    nth -> int.parse(nth) |> result.map(fn(nth) { #(nth, weekday) })
  }
}

fn read_weekday(name: String) -> Result(DayOfWeek, Nil) {
  case name {
    "MO" -> Ok(calendar.Monday)
    "TU" -> Ok(calendar.Tuesday)
    "WE" -> Ok(calendar.Wednesday)
    "TH" -> Ok(calendar.Thursday)
    "FR" -> Ok(calendar.Friday)
    "SA" -> Ok(calendar.Saturday)
    "SU" -> Ok(calendar.Sunday)
    _ -> Error(Nil)
  }
}

fn unescape(text: String) -> String {
  // A backslash is set aside first, so that it can't join what follows.
  string.replace(text, "\\\\", "\u{0}")
  |> string.replace("\\n", " ")
  |> string.replace("\\N", " ")
  |> string.replace("\\,", ",")
  |> string.replace("\\;", ";")
  |> string.replace("\u{0}", "\\")
  |> string.trim
}
