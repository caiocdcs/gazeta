//// The news: what the feed reader got since the last edition. Feeds that
//// post rarely come first, with excerpts; the busy ones follow by category,
//// one line per article.

import gazeta/article.{type Article}
import gazeta/clock
import gazeta/db
import gazeta/feed.{type Feed, Brief, Featured, Hidden, Latest}
import gazeta/html
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item}
import gazeta/settings.{type Spec}
import gazeta/sync
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

type Source {
  Source(excerpt_length: Int)
}

pub fn panel_type() -> PanelType {
  panel.new(
    name: "news",
    help: "New articles from your feed reader",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use excerpt_length <- settings.default(
    "excerpt_length",
    settings.whole(),
    "Characters shown of an article from a featured feed",
    "280",
  )
  settings.done(Source(excerpt_length:))
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  let now = clock.unix_now()
  use #(articles, feeds, synced) <- result.try(
    db.with(job.database, fn(conn) {
      use articles <- result.try(article.for_edition(conn, job.date, now))
      use feeds <- result.try(feed.all(conn, now))
      use outcome <- result.map(sync.latest(conn))
      #(articles, feeds, option.is_some(outcome.succeeded_at))
    })
    |> result.map_error(fn(error) { "database: " <> error.message }),
  )
  case synced {
    False -> Error("no feed reader has synced yet; see Settings, Feed reader")
    True -> Ok(lay_out(articles, feeds, source.excerpt_length))
  }
}

/// Articles come newest first, and stay that way within each part.
pub fn lay_out(
  articles: List(Article),
  feeds: List(Feed),
  excerpt_length: Int,
) -> Panel {
  let featured =
    list.flat_map(articles, fn(article) {
      case treatment_of(article, feeds) {
        Ok(#(_, Featured)) -> [featured(article, excerpt_length)]
        _ -> []
      }
    })
  let brief =
    feeds
    |> list.chunk(fn(feed) { feed.category })
    |> list.flat_map(fn(feeds) {
      list.filter(articles, fn(article) {
        case treatment_of(article, feeds) {
          Ok(#(_, Brief)) -> True
          Ok(#(_, Latest)) -> is_newest(article, articles)
          Ok(#(_, Featured)) | Ok(#(_, Hidden)) | Error(Nil) -> False
        }
      })
      |> list.map(brief(_, feeds))
    })
  let items = case list.append(featured, brief) {
    [] -> [Item(..panel.empty_item(), text: Some("Nothing new today."))]
    items -> cap(items)
  }
  panel.Panel(title: "News", display: panel.Listed, link: None, items:)
}

fn treatment_of(
  article: Article,
  feeds: List(Feed),
) -> Result(#(Feed, feed.Treatment), Nil) {
  list.find(feeds, fn(feed) { feed.id == article.feed_id })
  |> result.map(fn(feed) { #(feed, feed.treatment(feed)) })
}

fn is_newest(article: Article, articles: List(Article)) -> Bool {
  list.find(articles, fn(other) { other.feed_id == article.feed_id })
  == Ok(article)
}

fn featured(article: Article, excerpt_length: Int) -> Item {
  let text =
    html.clean(article.content, article.url)
    |> html.to_text
    |> html.excerpt(excerpt_length)
  Item(..line(article), text: case text {
    "" -> None
    _ -> Some(text)
  })
}

fn brief(article: Article, feeds: List(Feed)) -> Item {
  let category =
    list.first(feeds)
    |> result.map(fn(feed) { option.unwrap(feed.category, "Other") })
    |> result.unwrap("Other")
  Item(..line(article), group: Some(category))
}

fn line(article: Article) -> Item {
  Item(
    ..panel.empty_item(),
    title: Some(title(article)),
    source: Some(article.source),
    url: Some(article.path(article.id)),
  )
}

/// Some posts have no title.
pub fn title(article: Article) -> String {
  case string.trim(article.title) {
    "" ->
      case
        html.clean(article.content, None) |> html.to_text |> html.excerpt(80)
      {
        "" -> "Untitled"
        text -> text
      }
    title -> title
  }
}

fn cap(items: List(Item)) -> List(Item) {
  let extra = list.length(items) - panel.max_items
  case extra > 0 {
    False -> items
    True ->
      list.append(list.take(items, panel.max_items - 1), [
        Item(
          ..panel.empty_item(),
          text: Some(
            "And " <> int.to_string(extra + 1) <> " more in your reader.",
          ),
        ),
      ])
  }
}
