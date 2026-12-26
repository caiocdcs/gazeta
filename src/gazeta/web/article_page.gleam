//// `/articles/<id>` and `/saved`.

import gazeta/ai.{type Ai}
import gazeta/article.{type Article}
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/enrich
import gazeta/greader.{type Mark, Read, Star}
import gazeta/html.{Picture} as _
import gazeta/web.{type Context}
import gazeta/web/edition_page
import gazeta/web/html_view
import gazeta/web/layout
import gazeta/web/live
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import lustre/attribute.{type Attribute, class}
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
      let read = article.read || !ahead
      view(article.Article(..article, read:), config, None)
    }
  }
}

fn is_prefetch(purpose: Result(String, Nil)) -> Bool {
  case purpose {
    Ok(purpose) -> string.contains(purpose, "prefetch")
    Error(Nil) -> False
  }
}

/// What can be done with an open article.
pub type Action {
  Save
  Unsave
  MarkRead
  MarkUnread
  SumUp
}

fn action_name(action: Action) -> String {
  case action {
    Save -> "star"
    Unsave -> "unstar"
    MarkRead -> "read"
    MarkUnread -> "unread"
    SumUp -> "summarise"
  }
}

/// The mark an action puts on the article or takes off.
pub fn mark_of(action: Action) -> Option(#(Mark, Bool)) {
  case action {
    Save -> Some(#(Star, True))
    Unsave -> Some(#(Star, False))
    MarkRead -> Some(#(Read, True))
    MarkUnread -> Some(#(Read, False))
    SumUp -> None
  }
}

/// POST /articles/<id>/<action>, for a page that isn't connected.
pub fn act(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
  id: String,
  name: String,
) -> Response {
  use <- wisp.require_method(req, http.Post)
  let action =
    list.find([Save, Unsave, MarkRead, MarkUnread, SumUp], fn(action) {
      action_name(action) == name
    })
  let to = case action {
    // Opening it again would mark it as read.
    Ok(MarkUnread) -> article.path(id) <> "?keep=unread"
    _ -> article.path(id)
  }
  case result.map(action, mark_of), config.ai {
    Ok(Some(#(mark, value))), _ -> {
      use Nil <- web.try_db(article.mark(conn, id, mark, value))
      wisp.redirect(to)
    }
    Ok(None), Some(ai) -> {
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
    Ok(None), None | Error(Nil), _ -> wisp.not_found()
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
      live.mount(
        article.path(article.id),
        controls_view(Controls(..controls(article, config.ai), problem:), fn(_) {
          attribute.none()
        }),
      ),
      case body {
        [] ->
          html.p([class("empty")], [
            html.text("The feed has no text for this article."),
          ])
        _ -> html.div([class("body")], html_view.view(body))
      },
      case article.picture {
        Some(Picture(caption: Some(caption), ..)) ->
          html.p([class("source")], [html.text(caption)])
        _ -> element.none()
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

/// The buttons of an article, and the summary one of them makes.
pub type Controls {
  Controls(
    article: Article,
    can_sum_up: Bool,
    is_busy: Bool,
    problem: Option(String),
  )
}

pub fn controls(article: Article, ai: Option(Ai)) -> Controls {
  let can_sum_up =
    option.is_some(ai) && article.summary == None && article.picture == None
  Controls(article:, can_sum_up:, is_busy: False, problem: None)
}

/// `on_submit` is for the live version; without it the forms are sent.
pub fn controls_view(
  controls: Controls,
  on_submit: fn(Action) -> Attribute(a),
) -> Element(a) {
  let Controls(article:, can_sum_up:, is_busy:, problem:) = controls
  let button = fn(action, label, is_busy) {
    html.form(
      [
        attribute.method("post"),
        attribute.action(article.path(article.id) <> "/" <> action_name(action)),
        on_submit(action),
      ],
      [
        html.button([class("quiet"), attribute.disabled(is_busy)], [
          html.text(label),
        ]),
      ],
    )
  }
  element.fragment([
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
        True -> button(Unsave, "Remove from saved", False)
        False -> button(Save, "Save", False)
      },
      case article.read {
        True -> button(MarkUnread, "Mark unread", False)
        False -> button(MarkRead, "Mark read", False)
      },
      case can_sum_up, is_busy {
        True, True -> button(SumUp, "Summing up…", True)
        True, False -> button(SumUp, "Sum up", False)
        False, _ -> element.none()
      },
    ]),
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
  ])
}
