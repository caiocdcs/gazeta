//// Forgets what is older than the settings say to keep. Without that setting
//// nothing is ever deleted.

import gazeta/clock
import gazeta/db
import gazeta/panel.{type Panel}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/time/calendar.{type Date}
import gleam/time/timestamp
import sqlight.{type Connection}

/// What the panels that stay lead to, which has to stay with them.
type Used {
  Used(articles: List(String), images: List(String))
}

/// How many of each are gone.
pub type Pruned {
  Pruned(editions: Int, articles: Int, images: Int)
}

/// Deletes editions from more than `keep_days` before `today`, then the
/// articles and images that nothing needs any more.
pub fn prune(
  database: String,
  keep_days: Int,
  today: Date,
) -> Result(Pruned, sqlight.Error) {
  let first_kept = clock.from_day_number(clock.day_number(today) - keep_days)
  let day = sqlight.text(calendar.to_rfc3339_full_date(first_kept))
  use conn <- db.with(database)
  use <- db.write_transaction(conn)
  use Nil <- result.try(
    db.run(conn, "DELETE FROM panels WHERE date < ?", [day]),
  )
  use editions <- result.try(
    delete(conn, "DELETE FROM editions WHERE date < ?", [day]),
  )
  use used <- result.try(used(conn))
  use articles <- result.try(
    // The archive panel takes in articles that are years old, so age alone
    // doesn't tell which ones are done with.
    delete(
      conn,
      "DELETE FROM articles
       WHERE received < ? AND NOT starred
         AND (edition IS NULL OR edition < ?)
         AND id NOT IN (SELECT article_id FROM edits)
         AND id NOT IN (SELECT value FROM json_each(?))",
      [sqlight.int(midnight(first_kept)), day, texts(used.articles)],
    ),
  )
  use images <- result.map(
    delete(
      conn,
      "DELETE FROM images WHERE hash NOT IN (SELECT value FROM json_each(?))",
      [texts(used.images)],
    ),
  )
  Pruned(editions:, articles:, images:)
}

/// Runs a `DELETE` and counts what it took.
fn delete(
  conn: Connection,
  sql: String,
  arguments: List(sqlight.Value),
) -> Result(Int, sqlight.Error) {
  sqlight.query(
    sql <> " RETURNING 1",
    on: conn,
    with: arguments,
    expecting: decode.success(Nil),
  )
  |> result.map(list.length)
}

fn used(conn: Connection) -> Result(Used, sqlight.Error) {
  sqlight.query(
    "SELECT content FROM panels WHERE content IS NOT NULL",
    on: conn,
    with: [],
    expecting: decode.at([0], decode.string),
  )
  |> result.map(fn(contents) {
    use used, content <- list.fold(contents, Used([], []))
    case panel.from_json(content) {
      Ok(panel) -> add(used, panel)
      // Not shown either.
      Error(_) -> used
    }
  })
}

fn add(used: Used, panel: Panel) -> Used {
  use used, item <- list.fold(panel.items, used)
  let links = list.map(item.links, fn(link) { link.url })
  let articles =
    case item.url {
      Some(url) -> [url, ..links]
      None -> links
    }
    |> list.fold(used.articles, fn(ids, url) {
      case url {
        "/articles/" <> id -> [id, ..ids]
        _ -> ids
      }
    })
  let images = case item.image {
    Some("/images/" <> hash) -> [hash, ..used.images]
    Some(_) | None -> used.images
  }
  Used(articles:, images:)
}

fn midnight(date: Date) -> Int {
  let moment =
    timestamp.from_calendar(
      date,
      calendar.TimeOfDay(0, 0, 0, 0),
      calendar.utc_offset,
    )
  timestamp.to_unix_seconds_and_nanoseconds(moment).0
}

fn texts(values: List(String)) -> sqlight.Value {
  json.array(values, json.string) |> json.to_string |> sqlight.text
}
