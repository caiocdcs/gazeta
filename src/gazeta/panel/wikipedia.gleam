//// Wikipedia's article or picture of the day.

import gazeta/html
import gazeta/panel.{type Item, type Job, type Panel, type PanelType, Item}
import gazeta/settings.{type Spec}
import gazeta/wikipedia.{type Source}
import gleam/dynamic/decode.{type Decoder}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

type Shows {
  Article
  Photo
}

pub fn panel_type() -> PanelType {
  panel.new(
    name: "wikipedia",
    help: "Wikipedia's article or picture of the day",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(#(Source, Shows)) {
  use source <- wikipedia.spec
  use shows <- settings.default(
    "show",
    settings.choice(#("article", Article), [#("picture", Photo)]),
    "The article or the picture of the day; not every language has both",
    "article",
  )
  settings.done(#(source, shows))
}

fn collect(settings: #(Source, Shows), job: Job) -> Result(Panel, String) {
  let #(source, shows) = settings
  let get = fn(field, decoder) {
    wikipedia.get(
      source,
      "/featured",
      wikipedia.full_date(job.date),
      decode.optional_field(
        field,
        None,
        decode.map(decoder, Some),
        decode.success,
      ),
    )
    |> result.try(option.to_result(_, "this Wikipedia has none today"))
  }
  case shows {
    Article -> {
      use item <- result.map(get("tfa", article_decoder()))
      panel.Panel("From Wikipedia", panel.Paragraphs, None, [item])
    }
    Photo -> {
      use item <- result.map(get("image", photo_decoder()))
      panel.Panel("Picture of the day", panel.Picture, None, [item])
    }
  }
}

fn article_decoder() -> Decoder(Item) {
  use title <- decode.field("normalizedtitle", decode.string)
  use text <- decode.field("extract", decode.string)
  use url <- decode.then(wikipedia.page_decoder())
  use image <- optional(["thumbnail", "source"])
  decode.success(
    Item(
      ..panel.empty_item(),
      title: Some(string.slice(title, 0, 200)),
      text: Some(html.excerpt(text, 450)),
      url: Some(url),
      image:,
    ),
  )
}

fn photo_decoder() -> Decoder(Item) {
  use image <- decode.subfield(["thumbnail", "source"], decode.string)
  use url <- decode.field("file_page", decode.string)
  use text <- optional(["description", "text"])
  use artist <- optional(["artist", "text"])
  use license <- optional(["license", "type"])
  let source =
    option.values([artist, license])
    |> string.join(", ")
    |> string.slice(0, 200)
  decode.success(
    Item(
      ..panel.empty_item(),
      text: option.map(text, html.excerpt(_, 300)),
      source: case source {
        "" -> None
        _ -> Some(source)
      },
      url: Some(url),
      image: Some(image),
    ),
  )
}

fn optional(
  path: List(String),
  next: fn(Option(String)) -> Decoder(a),
) -> Decoder(a) {
  use value <- decode.then(decode.optionally_at(
    path,
    None,
    decode.optional(decode.string),
  ))
  next(value)
}
