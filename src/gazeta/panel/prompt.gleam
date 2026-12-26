//// Asks the AI the same thing every day and remembers what it answered, so
//// that it says something new: a word of the day, a poem, a question.

import gazeta/ai
import gazeta/panel.{type Job, type Panel, type PanelType, Item}
import gazeta/past
import gazeta/settings.{type Spec}
import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar

type Source {
  Source(prompt: String)
}

/// Days whose answers are remembered.
const memory = 60

pub fn panel_type() -> PanelType {
  panel.new(
    name: "prompt",
    help: "What the AI answers to a prompt, new every day",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use prompt <- settings.required(
    "prompt",
    settings.long_text(),
    "Such as: A useful Spanish word, with its meaning and one example",
  )
  settings.done(Source(prompt:))
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  use ai <- result.try(option.to_result(job.ai, "no AI is set up"))
  use earlier <- result.try(past.items(job, memory))
  // The start of each is enough to recognise it.
  let earlier =
    list.map(earlier, fn(item) {
      option.or(item.title, item.text)
      |> option.unwrap("")
      |> string.slice(0, 120)
    })
  let input =
    "Request: "
    <> source.prompt
    <> "\n\nDate: "
    <> calendar.to_rfc3339_full_date(job.date)
    <> "\n\nEarlier answers:\n"
    <> case earlier {
      [] -> "none"
      _ -> list.map(earlier, string.append("- ", _)) |> string.join("\n")
    }
  let answer = {
    use title <- decode.optional_field("title", "", decode.string)
    use text <- decode.field("text", decode.string)
    decode.success(#(string.trim(title), string.trim(text)))
  }
  use #(title, text) <- result.try(
    ai.ask(
      ai,
      ai.Prompt,
      shape: "{\"title\": \"the word, name or subject; may be empty\", \"text\": \"…\"}",
      input:,
      decoder: answer,
    )
    |> result.map_error(ai.describe),
  )
  Ok(
    panel.Panel(title: job.id, display: panel.Paragraphs, link: None, items: [
      Item(..panel.empty_item(), title: some(title), text: some(text)),
    ]),
  )
}

fn some(text: String) -> option.Option(String) {
  case text {
    "" -> None
    _ -> Some(text)
  }
}
