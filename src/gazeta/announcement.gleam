//// Tells the reader, once, that the day's edition is out.

import gazeta/config.{type Config}
import gazeta/db
import gazeta/edition.{type Entry, Failed, Fresh, Stale}
import gazeta/ntfy.{type Ntfy, type Push, Push}
import gazeta/panel.{type Item}
import gazeta/trouble
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}
import sqlight

const max_titles = 5

/// A server that can't be reached is only noted, to be tried again.
pub fn send(
  database: String,
  config: Config,
  ntfy: Ntfy,
  public_url: String,
  date: Date,
) -> Result(Nil, sqlight.Error) {
  use entries <- result.try(db.with(database, edition.entries(_, date)))
  let sent = ntfy.send(ntfy, push(entries, config, public_url, date))
  use conn <- db.with(database)
  use Nil <- result.try(trouble.note(conn, trouble.Announcement, date, sent))
  case sent {
    Ok(Nil) -> edition.set_announced(conn, date)
    Error(_) -> Ok(Nil)
  }
}

/// The titles of the top stories, or of the first articles without any.
pub fn push(
  entries: List(Entry),
  config: Config,
  public_url: String,
  date: Date,
) -> Push {
  let items = list.flat_map(entries, news(_, config))
  let titles =
    case list.filter(items, fn(item) { item.links != [] }) {
      [] -> items
      stories -> stories
    }
    |> list.filter_map(fn(item) { option.to_result(item.title, Nil) })
    |> list.take(max_titles)
  Push(
    title: config.general.title <> ": " <> day_text(date),
    message: case titles {
      [] -> "Today's edition is out."
      _ -> list.map(titles, string.append("• ", _)) |> string.join("\n")
    },
    click: public_url <> "/" <> calendar.to_rfc3339_full_date(date),
  )
}

fn news(entry: Entry, config: Config) -> List(Item) {
  let is_news = case config.panel(config, entry.id) {
    Ok(Ok(declared)) -> declared.options.kind == "news"
    Ok(Error(_)) | Error(Nil) -> False
  }
  case entry.state {
    Fresh(panel) | Stale(panel:, ..) if is_news -> panel.items
    Fresh(_) | Stale(..) | Failed(_) -> []
  }
}

/// "Sunday 27 December"
fn day_text(date: Date) -> String {
  string.inspect(calendar.day_of_week(date))
  <> " "
  <> int.to_string(date.day)
  <> " "
  <> calendar.month_to_string(date.month)
}
