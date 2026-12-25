//// Top stories: articles from several feeds about the same event, told once.

import gazeta/ai.{type Ai, BadAnswer, Unavailable}
import gazeta/article.{type Article}
import gazeta/html
import gazeta/together
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string

pub type Story {
  Story(title: String, summary: String, articles: List(Article))
}

/// More than a day has. The newest are looked at.
const max_articles = 200

pub const max_stories = 8

const max_sources = 6

const excerpt_length = 240

const source_length = 6000

const story_timeout_ms = 400_000

/// The stories in these articles, most important first, and what went
/// wrong if something did. Whatever is in no story is left to the caller.
pub fn tell(ai: Ai, articles: List(Article)) -> #(List(Story), Option(String)) {
  let articles = list.take(articles, max_articles)
  case articles {
    // Nothing to choose from.
    [] | [_] -> #([], None)
    _ ->
      case group(ai, articles) {
        Error(error) -> #([], Some(ai.describe(error)))
        Ok(groups) -> write_all(ai, groups)
      }
  }
}

fn group(
  ai: Ai,
  articles: List(Article),
) -> Result(List(List(Article)), ai.Error) {
  let input =
    list.index_map(articles, fn(article, index) {
      let text = article.text(article) |> html.excerpt(excerpt_length)
      "["
      <> int.to_string(index)
      <> "] "
      <> article.headline(article)
      <> " ("
      <> article.source
      <> ")\n"
      <> text
    })
    |> string.join("\n\n")
  ai.ask(
    ai,
    ai.Stories,
    shape: "{\"stories\": [[3, 0, 12], [7]]}, one list of article numbers per story, the best source first",
    input:,
    decoder: decode.at(["stories"], decode.list(decode.list(decode.int))),
  )
  |> result.map(pick(_, articles))
}

/// Takes only what makes sense from the model's answer: numbers that exist,
/// each in one story, and no empty stories.
pub fn pick(groups: List(List(Int)), articles: List(a)) -> List(List(a)) {
  let numbered =
    list.index_map(articles, fn(article, index) { #(index, article) })
  let #(_, picked) =
    list.map_fold(groups, set.new(), fn(used, group) {
      let group =
        list.unique(group)
        |> list.filter(fn(number) { !set.contains(used, number) })
      let found =
        list.filter_map(group, fn(number) { list.key_find(numbered, number) })
      #(set.union(used, set.from_list(group)), found)
    })
  list.filter(picked, fn(group) { group != [] }) |> list.take(max_stories)
}

fn write_all(
  ai: Ai,
  groups: List(List(Article)),
) -> #(List(Story), Option(String)) {
  let outcomes =
    list.map(groups, fn(articles) { fn() { write(ai, articles) } })
    |> together.run_some(ai.max_parallel, story_timeout_ms)
    |> list.map(fn(outcome) {
      result.map_error(outcome, Unavailable) |> result.flatten
    })
  let #(stories, errors) = result.partition(outcomes)
  let problem =
    list.find_map(errors, fn(error) {
      case error {
        Unavailable(reason) -> Ok(reason)
        // One odd story isn't worth writing all of them again.
        BadAnswer(_) -> Error(Nil)
      }
    })
    |> option.from_result
  #(list.reverse(stories), problem)
}

fn write(ai: Ai, articles: List(Article)) -> Result(Story, ai.Error) {
  let input =
    list.take(articles, max_sources)
    |> list.map(fn(article) {
      article.source
      <> ": "
      <> article.headline(article)
      <> "\n"
      <> string.slice(article.text(article), 0, source_length)
    })
    |> string.join("\n\n---\n\n")
  let answer = {
    use title <- decode.field("title", decode.string)
    use summary <- decode.field("summary", decode.string)
    decode.success(#(string.trim(title), string.trim(summary)))
  }
  use #(title, summary) <- result.try(ai.ask(
    ai,
    ai.Story,
    shape: json.to_string(
      json.object([
        #("title", json.string("…")),
        #("summary", json.string("…")),
      ]),
    ),
    input:,
    decoder: answer,
  ))
  case title, summary {
    "", _ | _, "" -> Error(BadAnswer("the model wrote nothing"))
    _, _ -> Ok(Story(title:, summary:, articles:))
  }
}
