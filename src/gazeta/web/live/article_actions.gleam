//// Saving, marking and summing up an article while it is open.

import gazeta/ai.{type Ai}
import gazeta/article.{type Article}
import gazeta/db
import gazeta/enrich
import gazeta/web.{type Context}
import gazeta/web/article_page.{type Action, type Controls, Controls}
import gazeta/web/live/following
import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import gleam/result
import lustre
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/event

pub type Model {
  Model(ctx: Context, ai: Option(Ai), controls: Controls)
}

pub type Message {
  OwnerChose(Action)
  ArticleRead(Result(Article, Nil))
  SummaryFailed(reason: String)
}

pub fn app() -> lustre.App(#(Context, Option(Ai), Article), Model, Message) {
  lustre.application(init, update, view)
}

fn init(
  arguments: #(Context, Option(Ai), Article),
) -> #(Model, Effect(Message)) {
  let #(ctx, ai, article) = arguments
  #(
    Model(ctx:, ai:, controls: article_page.controls(article, ai)),
    effect.none(),
  )
}

pub fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  let Model(ctx:, ai:, controls:) = model
  let id = controls.article.id
  case message {
    OwnerChose(action) ->
      case article_page.mark_of(action), ai {
        Some(#(mark, value)), _ -> #(
          model,
          following.read(
            ctx,
            fn(conn, _config) {
              use Nil <- result.try(article.mark(conn, id, mark, value))
              article.find(conn, id)
            },
            ArticleRead,
          ),
        )
        None, Some(ai) -> #(
          Model(
            ..model,
            controls: Controls(..controls, is_busy: True, problem: None),
          ),
          sum_up(ctx, ai, controls.article),
        )
        None, None -> #(model, effect.none())
      }
    ArticleRead(Ok(article)) -> #(
      Model(..model, controls: article_page.controls(article, ai)),
      effect.none(),
    )
    ArticleRead(Error(Nil)) -> #(model, effect.none())
    SummaryFailed(reason) -> #(
      Model(
        ..model,
        controls: Controls(..controls, is_busy: False, problem: Some(reason)),
      ),
      effect.none(),
    )
  }
}

/// Takes a while, so it has its own process and the page stays alive.
fn sum_up(ctx: Context, ai: Ai, article: Article) -> Effect(Message) {
  use dispatch <- effect.from
  process.spawn_unlinked(fn() {
    let done = {
      use Nil <- result.try(
        enrich.summarise(ctx.database, ai, article)
        |> result.map_error(ai.describe),
      )
      db.with(ctx.database, article.find(_, article.id))
      |> result.map_error(fn(error) { "database: " <> error.message })
    }
    dispatch(case done {
      Ok(found) -> ArticleRead(found)
      Error(reason) -> SummaryFailed(reason)
    })
  })
  Nil
}

pub fn view(model: Model) -> Element(Message) {
  use action <- article_page.controls_view(model.controls)
  event.on_submit(fn(_) { OwnerChose(action) })
}
