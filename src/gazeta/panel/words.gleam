//// A word a day in each language someone is learning. The AI picks them, and
//// sees the earlier ones of that language so that it doesn't repeat itself. A
//// dictionary has to know each word before it is printed.

import gazeta/ai.{type Ai}
import gazeta/dictionary.{Found, Missing}
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item}
import gazeta/past
import gazeta/settings.{type Kind, type Spec}
import gazeta/together
import gleam/dynamic/decode
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

type Source {
  Source(
    languages: List(Learning),
    explain_in: String,
    request: String,
    dictionary: String,
  )
}

type Learning {
  Learning(language: String, level: Option(String))
}

type Pick {
  Pick(word: String, entry: String, meaning: String, example: String)
}

const levels = ["A1", "A2", "B1", "B2", "C1", "C2"]

/// Words asked for before giving up on finding one the dictionary has.
const tries = 3

const unchecked = "(The dictionary could not be reached to check this word.)"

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
    "The languages, each with your level if you like: Spanish: B1, Italian: A1",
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
    "A useful word. Prefer words that can't be guessed from the language of the explanations, and false friends.",
  )
  use dictionary <- settings.default(
    "dictionary",
    settings.url(),
    "The Wiktionary every word is looked up in. Languages need the names it uses",
    "https://en.wiktionary.org",
  )
  let dictionary = ai.trim_slash(dictionary)
  settings.done(Source(languages:, explain_in:, request:, dictionary:))
}

fn languages() -> Kind(List(Learning)) {
  use languages <- settings.refine(settings.texts(), [])
  case languages {
    [] -> Error("must name at least one language")
    _ -> list.try_map(list.unique(languages), learning)
  }
}

/// `Italian`, or with a level: `Italian: A1`.
fn learning(text: String) -> Result(Learning, String) {
  case string.split(text, ":") |> list.map(string.trim) {
    [language] if language != "" -> Ok(Learning(language:, level: None))
    [language, level] if language != "" -> {
      let level = string.uppercase(level)
      case list.contains(levels, level) {
        True -> Ok(Learning(language:, level: Some(level)))
        False ->
          Error("has a level that is none of " <> string.join(levels, ", "))
      }
    }
    _ -> Error("must be languages such as Italian, or Italian: A1")
  }
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  use ai <- result.try(option.to_result(job.ai, "no AI is set up"))
  use earlier <- result.try(past.items(job, memory))
  use words <- result.map(
    list.map(source.languages, fn(learning) {
      fn() { word(ai, source, learning, earlier) }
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

/// Asks until the dictionary has the word.
fn word(
  ai: Ai,
  source: Source,
  learning: Learning,
  earlier: List(Item),
) -> Result(Item, String) {
  let known =
    list.filter(earlier, fn(item) { item.source == Some(learning.language) })
    |> list.filter_map(fn(item) { option.to_result(item.title, Nil) })
  find(ai, source, learning, known, tries)
  |> result.map_error(fn(reason) { learning.language <> ": " <> reason })
}

fn find(
  ai: Ai,
  source: Source,
  learning: Learning,
  known: List(String),
  tries: Int,
) -> Result(Item, String) {
  use pick <- result.try(
    pick(ai, source, learning, known) |> result.map_error(ai.describe),
  )
  let language = learning.language
  let item =
    Item(
      ..panel.empty_item(),
      title: Some(pick.word),
      text: Some(pick.meaning <> "\n\n" <> pick.example),
      source: Some(language),
      url: Some(dictionary.page(source.dictionary, pick.entry, language)),
    )
  case dictionary.look_up(source.dictionary, pick.entry, language) {
    Ok(Found) -> Ok(item)
    Ok(Missing) if tries > 1 ->
      find(ai, source, learning, [pick.word, ..known], tries - 1)
    Ok(Missing) -> Error("the dictionary has none of the words the AI chose")
    // Better a word nobody checked than none, as long as it says so.
    Error(_) -> {
      let text = option.map(item.text, string.append(_, "\n\n" <> unchecked))
      Ok(Item(..item, text:))
    }
  }
}

fn pick(
  ai: Ai,
  source: Source,
  learning: Learning,
  known: List(String),
) -> Result(Pick, ai.Error) {
  let level = case learning.level {
    Some(level) -> " at level " <> level <> " of the CEFR"
    None -> ""
  }
  let input =
    "Request: one word in "
    <> learning.language
    <> " for someone learning it"
    <> level
    <> ". "
    <> source.request
    <> "\n\nGive its meaning in "
    <> source.explain_in
    <> ", briefly, and one short example sentence in "
    <> learning.language
    <> " with its translation in brackets. For a noun, give the word with its article."
    <> " The entry is the form a dictionary lists it under, without an article."
    <> "\n\nEarlier answers:\n"
    <> case known {
      [] -> "none"
      _ -> string.join(known, ", ")
    }
  let answer = {
    use word <- decode.field("word", filled())
    use entry <- decode.field("entry", filled())
    use meaning <- decode.field("meaning", filled())
    use example <- decode.field("example", filled())
    decode.success(Pick(word:, entry:, meaning:, example:))
  }
  ai.ask(
    ai,
    ai.Prompt,
    shape: "{\"word\": \"…\", \"entry\": \"…\", \"meaning\": \"…\", \"example\": \"…\"}",
    input:,
    decoder: answer,
  )
}

fn filled() -> decode.Decoder(String) {
  use text <- decode.then(decode.string)
  case string.trim(text) {
    "" -> decode.failure("", "some text")
    text -> decode.success(text)
  }
}
