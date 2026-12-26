//// What a panel showed on earlier days, so that it can show something else.

import gazeta/db
import gazeta/panel.{type Item, type Job}
import gleam/dynamic/decode
import gleam/list
import gleam/result
import gleam/time/calendar
import sqlight

/// The items of its last `days` editions, newest first.
pub fn items(job: Job, days: Int) -> Result(List(Item), String) {
  db.with(job.database, sqlight.query(
    "SELECT content FROM panels
     WHERE id = ? AND date < ? AND content IS NOT NULL
     ORDER BY date DESC LIMIT ?",
    on: _,
    with: [
      sqlight.text(job.id),
      sqlight.text(calendar.to_rfc3339_full_date(job.date)),
      sqlight.int(days),
    ],
    expecting: decode.at([0], decode.string),
  ))
  |> result.map_error(fn(error) { "database: " <> error.message })
  |> result.map(
    list.flat_map(_, fn(content) {
      panel.from_json(content)
      |> result.map(fn(panel) { panel.items })
      |> result.unwrap([])
    }),
  )
}
