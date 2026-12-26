//// `/articles/<id>` and `/saved`.

import gazeta/ai
import gazeta/article.{type Article}
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/enrich
import gazeta/greader.{type Mark, Read, Star}
import gazeta/web.{type Context}
import gazeta/web/edition_page
import gazeta/web/html_view
import gazeta/web/layout
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

/// Opening an article marks it as read, but not when the browser only
/// loads it ahead.
pub fn show(
  req: Request,
  conn: Connection,
  config: Config,
  id: String,
) -> Response {
  use <- wisp.require_method(req, http.Get)
  use found <- web.try_db(article.find(conn, id))
  case found {
    Error(Nil) -> wisp.not_found()
    Ok(article) -> {
      let ahead =
        request.get_header(req, "sec-purpose") |> is_prefetch
        || list.key_find(wisp.get_query(req), "keep") == Ok("unread")
      use Nil <- web.try_db(case ahead {
        True -> Ok(Nil)
        False -> article.mark(conn, id, Read, True)
      })
      view(article, config, None)
    }
  }
}

fn is_prefetch(purpose: Result(String, Nil)) -> Bool {
  case purpose {
    Ok(purpose) -> string.contains(purpose, "prefetch")
    Error(Nil) -> False
  }
}

/// POST /articles/<id>/<star|unstar|unread|summarise>
pub fn act(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
  id: String,
  action: String,
) -> Response {
  use <- wisp.require_method(req, http.Post)
  let to = article.path(id)
  let mark = fn(mark: Mark, value, to) {
    use Nil <- web.try_db(article.mark(conn, id, mark, value))
    wisp.redirect(to)
  }
  case action, config.ai {
    "star", _ -> mark(Star, True, to)
    "unstar", _ -> mark(Star, False, to)
    "unread", _ -> mark(Read, False, to <> "?keep=unread")
    "summarise", Some(ai) -> {
      use found <- web.try_db(article.find(conn, id))
      case found {
        Error(Nil) -> wisp.not_found()
        Ok(article) ->
          case enrich.summarise(ctx.database, ai, article) {
            Ok(Nil) -> wisp.redirect(to)
            Error(error) ->
              view(article, config, Some(ai.describe(error)))
              |> web.with_status(502)
          }
      }
    }
    _, _ -> wisp.not_found()
  }
}

/// GET /saved: every starred article.
pub fn saved(conn: Connection, config: Config) -> Response {
  use articles <- web.try_db(article.starred(conn))
  layout.page("Saved", layout.Saved, config, [
    html.h1([], [html.text("Saved")]),
    case articles {
      [] ->
        html.p([class("empty")], [
          html.text("Star an article to keep it here and in your reader."),
        ])
      _ ->
        html.ul(
          [class("lines")],
          list.map(articles, fn(article) {
            html.li([], [
              html.a([attribute.href(article.path(article.id))], [
                html.text(article.headline(article)),
              ]),
              html.text(" "),
              html.span([class("source")], [html.text(article.source)]),
            ])
          }),
        )
    },
  ])
}

fn view(article: Article, config: Config, problem: Option(String)) -> Response {
  let title = article.headline(article)
  let date =
    clock.at(
      timestamp.from_unix_seconds(article.published),
      config.general.timezone,
    ).date
  let byline =
    [Some(article.source), article.author, Some(edition_page.long_date(date))]
    |> option.values
    |> list.filter(fn(part) { part != "" })
    |> string.join(", ")
  let body = article.body(article)
  layout.page(title, layout.Elsewhere, config, [
    html.article([class("article")], [
      html.h1([], [html.text(title)]),
      html.p([class("source")], [html.text(byline)]),
      actions(article, option.is_some(config.ai)),
      case problem {
        Some(problem) -> layout.errors(["No summary: " <> problem])
        None -> element.none()
      },
      case article.summary {
        Some(summary) ->
          html.div([class("summary")], [
            html.h2([], [html.text("In short")]),
            html.p([], [html.text(summary)]),
          ])
        None -> element.none()
      },
      case body {
        [] ->
          html.p([class("empty")], [
            html.text("The feed has no text for this article."),
          ])
        _ -> html.div([class("body")], html_view.view(body))
      },
      case article.full_text {
        Some(_) ->
          html.p([class("source")], [
            html.text("The feed had only a part; this text is from the site."),
          ])
        None -> element.none()
      },
    ]),
  ])
}

fn actions(article: Article, has_ai: Bool) -> Element(a) {
  let button = fn(action, label) {
    html.form(
      [
        attribute.method("post"),
        attribute.action(article.path(article.id) <> "/" <> action),
      ],
      [html.button([class("quiet")], [html.text(label)])],
    )
  }
  html.div([class("actions")], [
    case article.url {
      Some(url) ->
        html.a(
          [
            class("button"),
            attribute.href(url),
            attribute.rel("noreferrer noopener"),
          ],
          [html.text("Read the original")],
        )
      None -> element.none()
    },
    case article.starred {
      True -> button("unstar", "Remove from saved")
      False -> button("star", "Save")
    },
    button("unread", "Mark unread"),
    case has_ai && article.summary == None {
      True -> button("summarise", "Sum up")
      False -> element.none()
    },
  ])
}
