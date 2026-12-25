//// Fetches a panel's JSON from an address.

import gazeta/fetch
import gazeta/panel.{type Job, type Panel, type PanelType}
import gazeta/settings.{type Spec}
import gleam/option.{type Option, None, Some}
import gleam/result

type Source {
  Source(url: String, token: Option(String))
}

pub fn panel_type() -> PanelType {
  panel.new(
    name: "http",
    help: "Panel JSON served by another program",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use url <- settings.required(
    "url",
    settings.url(),
    "Address that answers with the panel",
  )
  use token <- settings.optional(
    "token",
    settings.secret(),
    "Sent as a Bearer token",
  )
  settings.done(Source(url:, token:))
}

fn collect(source: Source, _job: Job) -> Result(Panel, String) {
  let headers = case source.token {
    Some(token) -> [#("authorization", "Bearer " <> token)]
    None -> []
  }
  fetch.get(source.url, query: [], headers:)
  |> result.try(panel.from_json)
}
