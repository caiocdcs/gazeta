//// `/feeds`: how much room each feed gets in the news.

import gazeta/clock
import gazeta/config.{type Config}
import gazeta/feed.{type Feed, type Treatment, Brief, Featured, Hidden, Latest}
import gazeta/web
import gazeta/web/layout
import gleam/http
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

pub fn index(req: Request, conn: Connection, config: Config) -> Response {
  case req.method {
    http.Post -> {
      use form <- wisp.require_form(req)
      let choices =
        list.map(form.values, fn(entry) {
          #(entry.0, feed.parse_treatment(entry.1) |> option.from_result)
        })
      use Nil <- web.try_db(feed.choose(conn, choices))
      wisp.redirect("/feeds")
    }
    _ -> {
      use feeds <- web.try_db(feed.all(conn, clock.unix_now()))
      show(feeds, config)
    }
  }
}

fn show(feeds: List(Feed), config: Config) -> Response {
  layout.page("Feeds", layout.Feeds, config, [
    html.h1([], [html.text("Feeds")]),
    case feeds {
      [] ->
        html.p([class("empty")], [
          html.text("No feeds yet. "),
          html.a([attribute.href("/settings/reader")], [
            html.text("Connect your feed reader"),
          ]),
        ])
      _ ->
        html.form([attribute.method("post"), attribute.action("/feeds")], [
          html.p([], [
            html.text(
              "Featured feeds come first, with excerpts; by default those that post less than once a day. Changes apply to the next edition.",
            ),
          ]),
          ..list.append(
            list.chunk(feeds, fn(feed) { feed.category })
              |> list.map(category),
            [html.button([], [html.text("Save")])],
          )
        ])
    },
  ])
}

fn category(feeds: List(Feed)) -> Element(a) {
  let name =
    list.first(feeds)
    |> result.map(fn(feed) { option.unwrap(feed.category, "Other") })
    |> result.unwrap("Other")
  html.fieldset([], [html.legend([], [html.text(name)]), ..list.map(feeds, row)])
}

fn row(feed: Feed) -> Element(a) {
  let automatic = "Automatic: " <> string.lowercase(label(feed.automatic))
  let option = fn(value, text, selected) {
    html.option([attribute.value(value), attribute.selected(selected)], text)
  }
  html.label([class("feed")], [
    html.span([], [
      html.text(feed.title),
      html.small([], [
        html.text(int.to_string(feed.recent) <> " articles in two weeks"),
      ]),
    ]),
    html.select([attribute.name(feed.id)], [
      option("", automatic, option.is_none(feed.chosen)),
      ..list.map(feed.treatments, fn(treatment) {
        option(
          feed.treatment_name(treatment),
          label(treatment),
          feed.chosen == option.Some(treatment),
        )
      })
    ]),
  ])
}

fn label(treatment: Treatment) -> String {
  case treatment {
    Featured -> "Featured"
    Brief -> "One line each"
    Latest -> "Only the newest"
    Hidden -> "Hidden"
  }
}
