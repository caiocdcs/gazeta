//// Today's weather from Open-Meteo, or anything serving its forecast API.

import gazeta/fetch
import gazeta/panel.{type Job, type Panel, Item}
import gazeta/settings.{type Spec}
import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result

type Source {
  Source(
    latitude: Float,
    longitude: Float,
    place: Option(String),
    /// As Open-Meteo names it.
    unit: String,
    url: String,
  )
}

type Forecast {
  Forecast(code: Int, high: Float, low: Float, rain: Option(Int))
}

pub fn panel_type() -> panel.PanelType {
  panel.new(
    name: "weather",
    help: "Today's forecast from Open-Meteo; needs no account",
    spec: spec(),
    collect:,
  )
}

fn spec() -> Spec(Source) {
  use latitude <- settings.required(
    "latitude",
    settings.decimal(),
    "Such as 38.72",
  )
  use longitude <- settings.required(
    "longitude",
    settings.decimal(),
    "Such as -9.14",
  )
  use place <- settings.optional(
    "place",
    settings.text(),
    "Name shown with the forecast",
  )
  use unit <- settings.default(
    "units",
    settings.choice(#("celsius", "celsius"), [#("fahrenheit", "fahrenheit")]),
    "Temperature unit",
    "celsius",
  )
  use url <- settings.default(
    "url",
    settings.url(),
    "Forecast API",
    "https://api.open-meteo.com/v1/forecast",
  )
  settings.done(Source(latitude:, longitude:, place:, unit:, url:))
}

fn collect(source: Source, job: Job) -> Result(Panel, String) {
  fetch.get(
    source.url,
    query: [
      #("latitude", float.to_string(source.latitude)),
      #("longitude", float.to_string(source.longitude)),
      #(
        "daily",
        "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
      ),
      #("timezone", job.timezone),
      #("temperature_unit", source.unit),
      #("forecast_days", "1"),
    ],
    headers: [],
  )
  |> result.try(parse(_, source.place))
}

pub fn parse(body: String, place: Option(String)) -> Result(Panel, String) {
  json.parse(body, forecast_decoder())
  |> result.map(to_panel(_, place))
  |> result.replace_error("the forecast could not be read")
}

fn to_panel(forecast: Forecast, place: Option(String)) -> Panel {
  let today =
    Item(
      ..panel.empty_item(),
      title: Some(condition(forecast.code)),
      value: Some(degrees(forecast.low) <> " – " <> degrees(forecast.high)),
      text: place,
    )
  let rain = case forecast.rain {
    Some(chance) -> [
      Item(
        ..panel.empty_item(),
        title: Some("Chance of rain"),
        value: Some(int.to_string(chance) <> "%"),
      ),
    ]
    None -> []
  }
  panel.Panel(title: "Weather", display: panel.Stats, link: None, items: [
    today,
    ..rain
  ])
}

fn forecast_decoder() -> decode.Decoder(Forecast) {
  let number =
    decode.one_of(decode.float, [decode.int |> decode.map(int.to_float)])
  use code <- decode.subfield(["daily", "weather_code"], first(decode.int))
  use high <- decode.subfield(["daily", "temperature_2m_max"], first(number))
  use low <- decode.subfield(["daily", "temperature_2m_min"], first(number))
  use rain <- decode.subfield(
    ["daily", "precipitation_probability_max"],
    first(decode.optional(decode.int)),
  )
  decode.success(Forecast(code:, high:, low:, rain:))
}

fn first(inner: decode.Decoder(a)) -> decode.Decoder(a) {
  decode.at([0], inner)
}

fn degrees(value: Float) -> String {
  int.to_string(float.round(value)) <> "°"
}

/// WMO weather codes, as Open-Meteo documents them.
fn condition(code: Int) -> String {
  case code {
    0 -> "Clear sky"
    1 | 2 -> "Partly cloudy"
    3 -> "Overcast"
    45 | 48 -> "Fog"
    51 | 53 | 55 | 56 | 57 -> "Drizzle"
    61 | 63 | 65 | 66 | 67 -> "Rain"
    71 | 73 | 75 | 77 -> "Snow"
    80 | 81 | 82 -> "Showers"
    85 | 86 -> "Snow showers"
    95 | 96 | 99 -> "Thunderstorm"
    _ -> "Unsettled"
  }
}
