//// One old article from your feed reader that you never read, or saved long
//// ago: a different one each day.

import gazeta/article.{type Article}
import gazeta/clock
import gazeta/db
import gazeta/greader.{type Item as ReaderItem, type Stream}
import gazeta/html
import gazeta/panel.{type Job, type Panel, type PanelType, Item}
import gazeta/past
import gazeta/settings.{type Spec}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp

type Source {
  Source(from: Stream, min_age: Int)
}

/// Days before an article can come back.
const memory = 365

pub fn panel_type() -> PanelType {
  panel.new(
    name: "archive",
    help: "An old article from your feed reader, unread or saved",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use from <- settings.default(
    "from",
    settings.choice(#("unread", greader.Unread), [#("saved", greader.Starred)]),
    "unread or saved articles",
    "unread",
  )
  use min_age <- settings.default(
    "min_age_days",
    settings.at_least(4),
    "How old it is at least, in days",
    "30",
  )
  settings.done(Source(from:, min_age:))
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  use account <- result.try(option.to_result(
    job.reader,
    "no feed reader is connected",
  ))
  use session <- result.try(greader.sign_in(account))
  let before = clock.unix_now() - source.min_age * 86_400
  use ids <- result.try(greader.ids_between(
    session,
    source.from,
    since: None,
    until: Some(before),
  ))
  use earlier <- result.try(past.items(job, memory))
  let shown =
    list.filter_map(earlier, fn(item) { option.to_result(item.url, Nil) })
  let fresh =
    list.filter(ids, fn(id) { !list.contains(shown, article.path(id)) })
  // A few, as a server may not know about `until`.
  let some = pick(fresh, clock.day_number(job.date), 10)
  use found <- result.try(case some {
    [] -> Ok([])
    _ -> greader.items(session, some)
  })
  use item <- result.try(
    list.find(found, fn(item: ReaderItem) { item.received <= before })
    |> result.replace_error("there is no article that old"),
  )
  use article <- result.map(keep(job.database, item))
  panel.Panel(
    title: "From the archive",
    display: panel.Paragraphs,
    link: None,
    items: [show(article, job)],
  )
}

/// Up to `count` of `ids`, from a place that changes every day.
pub fn pick(ids: List(String), day: Int, count: Int) -> List(String) {
  case list.length(ids) {
    0 -> []
    length -> {
      // A large prime spreads neighbouring days over the whole list.
      let #(before, after) = list.split(ids, day * 7919 % length)
      list.append(after, before) |> list.take(count)
    }
  }
}

/// Stores it, so that it can be read here. It is too old to join an edition.
fn keep(database: String, item: ReaderItem) -> Result(Article, String) {
  db.with(database, fn(conn) {
    use Nil <- result.try(article.save(conn, [item]))
    article.find(conn, item.id)
  })
  |> result.map_error(fn(error) { "database: " <> error.message })
  |> result.try(result.replace_error(_, "the article was not kept"))
}

fn show(article: Article, job: Job) -> panel.Item {
  let date =
    clock.at(timestamp.from_unix_seconds(article.published), job.timezone).date
  let source =
    [article.source, clock.date_text(date)]
    |> list.filter(fn(part) { part != "" })
    |> string.join(", ")
  Item(
    ..panel.empty_item(),
    title: Some(string.slice(article.headline(article), 0, 200)),
    text: case article.text(article) |> html.excerpt(300) {
      "" -> None
      text -> Some(text)
    },
    source: Some(string.slice(source, 0, 200)),
    url: Some(article.path(article.id)),
  )
}
