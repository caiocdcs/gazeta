//// Looks words up in a Wiktionary, to know that they exist and where to read
//// more about them.

import gazeta/fetch
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import gleam/uri

pub type Answer {
  Found
  /// It has no such word in that language.
  Missing
}

/// `server` is the English Wiktionary or one that names languages alike.
pub fn look_up(
  server: String,
  word: String,
  language: String,
) -> Result(Answer, String) {
  use res <- result.try(
    fetch.get_any(
      server <> "/w/index.php",
      query: [#("title", word), #("action", "raw")],
      headers: [],
    ),
  )
  case res.status {
    200 -> Ok(answer(res.body, language))
    404 -> Ok(Missing)
    status -> Error("the dictionary answered HTTP " <> int.to_string(status))
  }
}

/// An entry has a section for each language the word is in.
fn answer(entry: String, language: String) -> Answer {
  let heading = "==" <> string.lowercase(language) <> "=="
  let has_section =
    string.split(entry, "\n")
    |> list.any(fn(line) {
      string.lowercase(line) |> string.replace(" ", "") |> string.trim
      == string.replace(heading, " ", "")
    })
  case has_section {
    True -> Found
    False -> Missing
  }
}

/// The page of a word, at its language.
pub fn page(server: String, word: String, language: String) -> String {
  server
  <> "/wiki/"
  <> uri.percent_encode(string.replace(word, " ", "_"))
  <> "#"
  <> uri.percent_encode(string.replace(language, " ", "_"))
}
