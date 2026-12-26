//// A word a day in each language someone is learning. The AI picks them, and
//// sees the earlier ones of that language so that it doesn't repeat itself.

import gazeta/ai.{type Ai}
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item}
import gazeta/past
import gazeta/settings.{type Kind, type Spec}
import gazeta/together
import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

type Source {
  Source(languages: List(String), explain_in: String, request: String)
}

/// Days whose words are remembered.
const memory = 120

const timeout_ms = 600_000

pub fn panel_type() -> PanelType {
  panel.new(
    name: "words",
    help: "A word a day in each language you are learning, from the AI",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use languages <- settings.required(
    "languages",
    languages(),
    "The languages, such as: Spanish, Italian",
  )
  use explain_in <- settings.default(
    "explain_in",
    settings.text(),
    "The language of the explanations",
    "English",
  )
  use request <- settings.default(
    "request",
    settings.long_text(),
    "What kind of words, for all the languages",
    "A useful everyday word. Prefer words that can't be guessed from the language of the explanations, and false friends.",
  )
  settings.done(Source(languages:, explain_in:, request:))
}

fn languages() -> Kind(List(String)) {
  use languages <- settings.refine(settings.texts(), [])
  case languages {
    [] -> Error("must name at least one language")
    _ -> Ok(list.unique(languages))
  }
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  use ai <- result.try(option.to_result(job.ai, "no AI is set up"))
  use earlier <- result.try(past.items(job, memory))
  use words <- result.map(
    list.map(source.languages, fn(language) {
      fn() { word(ai, source, language, earlier) }
    })
    |> together.run_some(ai.max_parallel, timeout_ms)
    |> list.map(result.flatten)
    |> result.all,
  )
  panel.Panel(
    title: case words {
      [_] -> "Word of the day"
      _ -> "Words of the day"
    },
    display: panel.Paragraphs,
    link: None,
    items: words,
  )
}

fn word(
  ai: Ai,
  source: Source,
  language: String,
  earlier: List(Item),
) -> Result(Item, String) {
  let known =
    list.filter(earlier, fn(item) { item.source == Some(language) })
    |> list.filter_map(fn(item) { option.to_result(item.title, Nil) })
  let input =
    "Request: one word in "
    <> language
    <> " for someone learning it. "
    <> source.request
    <> "\n\nGive its meaning in "
    <> source.explain_in
    <> ", briefly, and one short example sentence in "
    <> language
    <> " with its translation in brackets. For a noun, give the word with its article."
    <> "\n\nEarlier answers:\n"
    <> case known {
      [] -> "none"
      _ -> string.join(known, ", ")
    }
  let answer = {
    use word <- decode.field("word", filled())
    use meaning <- decode.field("meaning", filled())
    use example <- decode.field("example", filled())
    decode.success(
      Item(
        ..panel.empty_item(),
        title: Some(word),
        text: Some(meaning <> "\n\n" <> example),
        source: Some(language),
      ),
    )
  }
  ai.ask(
    ai,
    ai.Prompt,
    shape: "{\"word\": \"…\", \"meaning\": \"…\", \"example\": \"…\"}",
    input:,
    decoder: answer,
  )
  |> result.map_error(fn(error) { language <> ": " <> ai.describe(error) })
}

fn filled() -> decode.Decoder(String) {
  use text <- decode.then(decode.string)
  case string.trim(text) {
    "" -> decode.failure("", "some text")
    text -> decode.success(text)
  }
}
