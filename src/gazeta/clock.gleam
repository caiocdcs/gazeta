//// The date and time in the reader's time zone.

import gleam/int
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date, type DayOfWeek}
import gleam/time/timestamp.{type Timestamp}
import tzif/database.{type TzDatabase}
import tzif/tzcalendar
import zones

pub type Now {
  Now(date: Date, minutes: Int)
}

/// Today and the minutes since midnight. An unknown zone counts as UTC;
/// the settings check refuses those.
pub fn now(zone: String) -> Now {
  at(timestamp.system_time(), zone)
}

pub fn at(moment: Timestamp, zone: String) -> Now {
  let #(date, time) =
    tzcalendar.to_calendar(moment, zone, zone_data())
    |> result.lazy_unwrap(fn() {
      timestamp.to_calendar(moment, calendar.utc_offset)
    })
  Now(date:, minutes: time.hours * 60 + time.minutes)
}

/// The moment it is `minutes` past midnight on `date` in `zone`. A time
/// that daylight saving skips counts as if it did not.
pub fn moment(
  date: Date,
  minutes: Int,
  zone: String,
) -> Result(Timestamp, Nil) {
  let time = calendar.TimeOfDay(minutes / 60, minutes % 60, 0, 0)
  use found <- result.map(
    tzcalendar.from_calendar(date, time, zone, zone_data())
    |> result.replace_error(Nil),
  )
  case found {
    [moment, ..] -> moment
    [] -> timestamp.from_calendar(date, time, calendar.utc_offset)
  }
}

/// Days since 1970, to count with.
pub fn day_number(date: Date) -> Int {
  let midnight = calendar.TimeOfDay(0, 0, 0, 0)
  let moment = timestamp.from_calendar(date, midnight, calendar.utc_offset)
  timestamp.to_unix_seconds_and_nanoseconds(moment).0 / 86_400
}

pub fn from_day_number(day: Int) -> Date {
  let moment = timestamp.from_unix_seconds(day * 86_400)
  timestamp.to_calendar(moment, calendar.utc_offset).0
}

/// "24 December 2026"
pub fn date_text(date: Date) -> String {
  int.to_string(date.day)
  <> " "
  <> calendar.month_to_string(date.month)
  <> " "
  <> int.to_string(date.year)
}

pub fn is_zone(name: String) -> Bool {
  database.get_zone_parameters(timestamp.system_time(), name, zone_data())
  |> result.is_ok
}

fn zone_data() -> TzDatabase {
  once("zones", zones.database)
}

@external(erlang, "gazeta_ffi", "once")
fn once(key: String, make: fn() -> a) -> a

pub fn unix_now() -> Int {
  timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time()).0
}

/// Minutes since midnight as `06:30`.
pub fn time_text(minutes: Int) -> String {
  let two = fn(number) {
    int.to_string(number) |> string.pad_start(to: 2, with: "0")
  }
  two(minutes / 60) <> ":" <> two(minutes % 60)
}

/// Milliseconds on a clock that never jumps, for measuring waits.
pub fn monotonic_ms() -> Int {
  monotonic_time(Millisecond)
}

type TimeUnit {
  Millisecond
}

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(unit: TimeUnit) -> Int

/// `"mon"` … `"sun"`
pub fn parse_weekday(name: String) -> Result(DayOfWeek, Nil) {
  case name {
    "mon" -> Ok(calendar.Monday)
    "tue" -> Ok(calendar.Tuesday)
    "wed" -> Ok(calendar.Wednesday)
    "thu" -> Ok(calendar.Thursday)
    "fri" -> Ok(calendar.Friday)
    "sat" -> Ok(calendar.Saturday)
    "sun" -> Ok(calendar.Sunday)
    _ -> Error(Nil)
  }
}
