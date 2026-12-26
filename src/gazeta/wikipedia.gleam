//// The feeds Wikipedia makes for each day, in any of its languages.

import gazeta/fetch
import gazeta/settings.{type Spec}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}

pub type Source {
  Source(language: String, url: Option(String))
}

/// The settings its panels share.
pub fn spec(next: fn(Source) -> Spec(a)) -> Spec(a) {
  use language <- settings.default(
    "language",
    language(),
    "Which Wikipedia, such as en, es or pt",
    "en",
  )
  use url <- settings.optional(
    "wikipedia_url",
    settings.url(),
    "Another server for it, up to and including /feed",
  )
  next(Source(language:, url:))
}

/// It becomes part of an address.
fn language() -> settings.Kind(String) {
  use code <- settings.refine(settings.text(), "en")
  let letters = "abcdefghijklmnopqrstuvwxyz-"
  let is_code =
    string.length(code) <= 16
    && string.to_graphemes(code)
    |> list.all(string.contains(letters, _))
  case is_code {
    True -> Ok(code)
    False -> Error("must be the code of a Wikipedia, such as en")
  }
}

/// `path` is what comes before the date.
pub fn get(
  source: Source,
  path: String,
  date: String,
  decoder: Decoder(a),
) -> Result(a, String) {
  let base =
    option.unwrap(
      source.url,
      "https://" <> source.language <> ".wikipedia.org/api/rest_v1/feed",
    )
  use body <- result.try(
    fetch.get(base <> path <> date, query: [], headers: []),
  )
  json.parse(body, decoder)
  |> result.replace_error("Wikipedia's answer could not be read")
}

/// `/2026/12/24`
pub fn full_date(date: Date) -> String {
  "/" <> string.replace(calendar.to_rfc3339_full_date(date), "-", "/")
}

/// `/12/24`
pub fn month_and_day(date: Date) -> String {
  full_date(date) |> string.drop_start(5)
}

/// Where the page of an article is.
pub fn page_decoder() -> Decoder(String) {
  decode.at(["content_urls", "desktop", "page"], decode.string)
}
