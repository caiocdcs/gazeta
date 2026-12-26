//// The news: what the feed reader got since the last edition. With AI, the
//// top stories of the busy feeds come first. Feeds that post rarely follow,
//// with a summary or an excerpt, then one line for each other article.

import gazeta/article.{type Article}
import gazeta/clock
import gazeta/db
import gazeta/feed.{type Feed, Brief, Featured, Hidden, Latest}
import gazeta/html
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item, Link}
import gazeta/settings.{type Spec}
import gazeta/story.{type Story}
import gazeta/sync
import gazeta/trouble
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/pair
import gleam/result
import gleam/set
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
    "Characters shown of an article from a featured feed that has no summary",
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
  use <- bool.guard(
    !synced,
    Error("no feed reader has synced yet; see Settings, Feed reader"),
  )
  let #(featured, brief) = sort(articles, feeds)
  let #(stories, problem) = case job.ai {
    Some(ai) -> story.tell(ai, brief)
    None -> #([], None)
  }
  use Nil <- result.map(
    db.with(job.database, trouble.note(
      _,
      trouble.Stories,
      job.date,
      option.map(problem, Error) |> option.unwrap(Ok(Nil)),
    ))
    |> result.map_error(fn(error) { "database: " <> error.message }),
  )
  lay_out(stories, featured, brief, feeds, source.excerpt_length)
}

/// The articles of featured feeds, and those that get a line or are part
/// of a story. Both stay newest first.
pub fn sort(
  articles: List(Article),
  feeds: List(Feed),
) -> #(List(Article), List(Article)) {
  list.filter_map(articles, fn(article) {
    case feed.treatment_of(feeds, article.feed_id) {
      Ok(Featured) -> Ok(#(True, article))
      Ok(Brief) -> Ok(#(False, article))
      Ok(Latest) ->
        case is_newest(article, articles) {
          True -> Ok(#(False, article))
          False -> Error(Nil)
        }
      Ok(Hidden) | Error(Nil) -> Error(Nil)
    }
  })
  |> list.partition(fn(entry) { entry.0 })
  |> pair.map_first(list.map(_, pair.second))
  |> pair.map_second(list.map(_, pair.second))
}

fn is_newest(article: Article, articles: List(Article)) -> Bool {
  list.find(articles, fn(other) { other.feed_id == article.feed_id })
  == Ok(article)
}

pub fn lay_out(
  stories: List(Story),
  featured: List(Article),
  brief: List(Article),
  feeds: List(Feed),
  excerpt_length: Int,
) -> Panel {
  let told =
    list.flat_map(stories, fn(story) { story.articles })
    |> list.map(fn(article) { article.id })
    |> set.from_list
  let rest = list.filter(brief, fn(article) { !set.contains(told, article.id) })
  let sections = by_category(together_by_feed(featured), feeds)
  let featured =
    list.flat_map(sections, fn(section) {
      let #(category, articles) = section
      let group = case stories, sections {
        // Only worth a heading when something comes before.
        [], [_] -> None
        _, [_] -> Some("Worth reading")
        _, _ -> Some("Worth reading: " <> category)
      }
      use article <- list.map(articles)
      Item(..featured_item(article, excerpt_length), group:)
    })
  let rest =
    list.flat_map(by_category(rest, feeds), fn(section) {
      let #(category, articles) = section
      use article <- list.map(articles)
      Item(..line(article), group: Some(category))
    })
  let items = case
    list.flatten([list.index_map(stories, story_item), featured, rest])
  {
    [] -> [Item(..panel.empty_item(), text: Some("Nothing new today."))]
    items -> cap(items)
  }
  panel.Panel(title: "News", display: panel.Listed, link: None, items:)
}

/// The articles of each category that has any, in the order of the feeds.
fn by_category(
  articles: List(Article),
  feeds: List(Feed),
) -> List(#(String, List(Article))) {
  list.chunk(feeds, fn(feed) { feed.category })
  |> list.filter_map(fn(feeds) {
    let ids = list.map(feeds, fn(feed) { feed.id })
    case
      list.filter(articles, fn(article) { list.contains(ids, article.feed_id) })
    {
      [] -> Error(Nil)
      articles -> Ok(#(category_of(feeds), articles))
    }
  })
}

/// Articles of one feed next to each other, where its newest was.
fn together_by_feed(articles: List(Article)) -> List(Article) {
  list.map(articles, fn(article) { article.feed_id })
  |> list.unique
  |> list.flat_map(fn(id) {
    list.filter(articles, fn(article) { article.feed_id == id })
  })
}

fn category_of(feeds: List(Feed)) -> String {
  list.first(feeds)
  |> result.map(fn(feed) { option.unwrap(feed.category, "Other") })
  |> result.unwrap("Other")
}

fn story_item(story: Story, index: Int) -> Item {
  // Each source by name once; its other articles are numbered after it.
  let links =
    list.take(story.articles, 20)
    |> together_by_feed
    |> list.chunk(fn(article) { article.feed_id })
    |> list.flat_map(fn(articles) {
      use article, index <- list.index_map(articles)
      let title = case index, article.source {
        0, "" -> article.headline(article)
        0, source -> source
        _, _ -> int.to_string(index + 1)
      }
      Link(title: string.slice(title, 0, 200), url: article.path(article.id))
    })
  Item(
    ..panel.empty_item(),
    title: Some(string.slice(story.title, 0, 200)),
    text: Some(string.slice(story.summary, 0, 5000)),
    links:,
    lead: index == 0,
  )
}

fn featured_item(article: Article, excerpt_length: Int) -> Item {
  let text = case article.picture, article.summary {
    Some(picture), _ ->
      option.unwrap(picture.caption, "") |> html.excerpt(excerpt_length)
    None, Some(summary) -> string.slice(summary, 0, 5000)
    None, None -> article.text(article) |> html.excerpt(excerpt_length)
  }
  Item(
    ..line(article),
    image: option.map(article.picture, fn(picture) { picture.source }),
    text: case text {
      "" -> None
      _ -> Some(text)
    },
  )
}

fn line(article: Article) -> Item {
  Item(
    ..panel.empty_item(),
    title: Some(article.headline(article)),
    source: Some(article.source),
    url: Some(article.path(article.id)),
  )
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
