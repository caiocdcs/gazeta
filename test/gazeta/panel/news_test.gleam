import gazeta/article.{type Article, Article}
import gazeta/feed.{type Feed, Feed}
import gazeta/panel/news
import gazeta/story.{Story}
import gleam/list
import gleam/option.{None, Some}

fn feed(id: String, category: String) -> Feed {
  Feed(
    id:,
    title: id,
    category: Some(category),
    recent: 1,
    chosen: None,
    automatic: feed.Featured,
  )
}

fn post(id: String, feed_id: String) -> Article {
  Article(
    id:,
    feed_id:,
    source: feed_id,
    title: id,
    url: None,
    author: None,
    content: "Text",
    full_text: None,
    summary: None,
    published: 0,
    read: False,
    starred: False,
    picture: None,
  )
}

fn groups(stories, featured, feeds) {
  news.lay_out(stories, featured, [], feeds, 100).items
  |> list.filter(fn(item) { item.links == [] })
  |> list.map(fn(item) { #(item.group, item.title) })
}

pub fn worth_reading_has_a_section_per_category_test() {
  let feeds = [feed("a", "dev"), feed("b", "dev"), feed("c", "news")]
  let posts = [post("1", "c"), post("2", "a"), post("3", "b"), post("4", "a")]
  // The posts of a feed are next to each other.
  assert groups([], posts, feeds)
    == [
      #(Some("Worth reading: dev"), Some("2")),
      #(Some("Worth reading: dev"), Some("4")),
      #(Some("Worth reading: dev"), Some("3")),
      #(Some("Worth reading: news"), Some("1")),
    ]
}

pub fn one_category_needs_no_name_test() {
  let feeds = [feed("a", "dev")]
  let posts = [post("1", "a")]
  assert groups([], posts, feeds) == [#(None, Some("1"))]
  assert groups([Story("S", "Told", [post("2", "a")])], posts, feeds)
    == [#(Some("Worth reading"), Some("1"))]
}

pub fn a_story_names_each_source_once_test() {
  let story =
    Story("S", "Told", [post("1", "a"), post("2", "b"), post("3", "a")])
  let assert [item, ..] = news.lay_out([story], [], [], [], 100).items
  assert list.map(item.links, fn(link) { link.title }) == ["a", "2", "b"]
}
