//// Pushes to phones through an ntfy server.

import gazeta/fetch
import gazeta/settings.{type Spec}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Ntfy {
  Ntfy(url: String, topic: String, token: Option(String))
}

pub type Push {
  Push(
    title: String,
    message: String,
    /// What a tap opens.
    click: String,
  )
}

const timeout_ms = 15_000

/// Without an address nothing is sent.
pub fn spec() -> Spec(Option(Ntfy)) {
  use url <- settings.optional(
    "url",
    settings.url(),
    "The ntfy server, such as https://ntfy.sh",
  )
  use topic <- settings.default(
    "topic",
    topic(),
    "The topic your phone follows. On a public server anyone who knows it can read it",
    "gazeta",
  )
  use token <- settings.optional(
    "token",
    settings.secret(),
    "An access token, if the server asks for one",
  )
  settings.done(option.map(url, Ntfy(_, topic:, token:)))
}

fn topic() -> settings.Kind(String) {
  use topic <- settings.refine(settings.text(), "")
  let letters =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
  let is_topic =
    topic != ""
    && string.length(topic) <= 64
    && string.to_graphemes(topic) |> list.all(string.contains(letters, _))
  case is_topic {
    True -> Ok(topic)
    False -> Error("uses only letters, digits, - and _, 64 at most")
  }
}

pub fn send(ntfy: Ntfy, push: Push) -> Result(Nil, String) {
  let body =
    json.object([
      #("topic", json.string(ntfy.topic)),
      #("title", json.string(push.title)),
      #("message", json.string(push.message)),
      #("click", json.string(push.click)),
      #("tags", json.array(["newspaper"], json.string)),
    ])
    |> json.to_string
  let headers = case ntfy.token {
    Some(token) -> [#("authorization", "Bearer " <> token)]
    None -> []
  }
  fetch.post_json(ntfy.url, body:, headers:, timeout_ms:)
  |> result.try(fetch.body)
  |> result.replace(Nil)
}
