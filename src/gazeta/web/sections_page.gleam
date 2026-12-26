//// `/settings/reader`, `/settings/extract`, `/settings/notify`, `/settings/ai` and
//// `/settings/ai/<task>`: groups of settings with a page of their own.

import gazeta/ai
import gazeta/config.{type Config}
import gazeta/extract
import gazeta/ntfy
import gazeta/settings.{type Field, type Problem}
import gazeta/sync
import gazeta/web.{type Context}
import gazeta/web/layout
import gazeta/web/settings_form
import gazeta/web/theme_page
import gleam/http
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import lustre/attribute.{class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

type Section {
  Section(
    title: String,
    help: String,
    /// Where its settings are, and its address after `/settings`.
    path: List(String),
    fields: List(Field),
    /// Tries the saved settings, and says how it went.
    check: Option(fn(Config) -> List(Result(String, String))),
    more: Element(Nil),
  )
}

pub fn handle(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
  path: List(String),
) -> Response {
  case path {
    ["appearance"] -> {
      let res = save(req, conn, config, appearance(config))
      // Or this browser would seem to ignore what was just set.
      case req.method {
        http.Post -> web.forget_mode(res, ctx)
        _ -> res
      }
    }
    ["appearance", name] ->
      case list.contains(config.themes, name) {
        True -> theme_page.preview(config, name)
        False -> wisp.not_found()
      }
    ["reader"] -> save(req, conn, config, reader())
    ["reader", "test"] -> test_saved(req, config, reader())
    ["extract"] -> save(req, conn, config, extract())
    ["notify"] -> save(req, conn, config, notify(ctx))
    ["notify", "test"] -> test_saved(req, config, notify(ctx))
    ["ai"] -> save(req, conn, config, ai())
    ["ai", "test"] -> test_saved(req, config, ai())
    ["ai", name] ->
      case ai.find_task(name) {
        Ok(task) -> save(req, conn, config, ai_task(task))
        Error(Nil) -> wisp.not_found()
      }
    _ -> wisp.not_found()
  }
}

fn appearance(config: Config) -> Section {
  Section(
    title: "Appearance",
    help: "Themes of your own go in the themes folder of the data folder. Each browser can also switch between light and dark at the end of an edition.",
    path: ["appearance"],
    fields: settings.fields(config.appearance_spec(config.themes)),
    check: None,
    more: element.fragment([
      html.h2([], [html.text("Previews")]),
      html.ul(
        [class("declared")],
        list.map(config.themes, fn(name) {
          html.li([], [
            html.a([attribute.href("/settings/appearance/" <> name)], [
              html.text(name),
            ]),
          ])
        }),
      ),
    ]),
  )
}

fn reader() -> Section {
  Section(
    title: "Feed reader",
    help: "FreshRSS, Miniflux or any server with the Google Reader API. It fetches the feeds; add a news panel to see them in the edition.",
    path: ["reader"],
    fields: settings.fields(config.reader_spec()),
    check: Some(fn(config: Config) {
      case config.reader {
        Some(reader) -> [sync.check(reader.account)]
        None -> [Error("Set its address first")]
      }
    }),
    more: element.none(),
  )
}

fn extract() -> Section {
  Section(
    title: "Full articles",
    help: "Many feeds carry only the start of an article. The rest is fetched from its site, for reading here and for better summaries.",
    path: ["extract"],
    fields: settings.fields(extract.spec()),
    check: None,
    more: element.none(),
  )
}

fn notify(ctx: Context) -> Section {
  Section(
    title: "Notification",
    help: "A push to your phone when the day's edition is out, with its top stories and a link. It goes through ntfy, a free app and server you can also run yourself.",
    path: ["notify"],
    fields: settings.fields(ntfy.spec()),
    check: Some(fn(config: Config) {
      case config.ntfy {
        None -> [Error("Set its address first")]
        Some(ntfy) -> [
          ntfy.send(
            ntfy,
            ntfy.Push(
              title: config.general.title,
              message: "This is a test.",
              click: ctx.boot.public_url,
            ),
          )
          |> result.replace("Sent: look at your phone"),
        ]
      }
    }),
    more: element.none(),
  )
}

fn ai() -> Section {
  Section(
    title: "AI",
    help: "Sums up articles, tells the top stories and answers prompt panels. Works with any OpenAI-compatible API, on your own machine or not; the text of your articles is sent there.",
    path: ["ai"],
    fields: ai.fields(),
    check: Some(fn(config: Config) {
      case config.ai {
        None -> [Error("Set its address first")]
        Some(ai) ->
          list.map(ai.check(ai), fn(outcome) {
            let name = label(ai.task_name(outcome.0))
            outcome.1
            |> result.replace(name <> ": it works")
            |> result.map_error(string.append(name <> ": ", _))
          })
      }
    }),
    more: element.fragment([
      html.h2([], [html.text("Tasks")]),
      html.p([], [
        html.text("Each can have its own prompt, model and server."),
      ]),
      html.ul(
        [class("declared")],
        list.map(ai.tasks, fn(task) {
          let name = ai.task_name(task)
          html.li([], [
            html.a([attribute.href("/settings/ai/" <> name)], [
              html.text(label(name)),
            ]),
            html.span([class("note")], [html.text(ai.task_help(task))]),
          ])
        }),
      ),
    ]),
  )
}

fn ai_task(task: ai.Task) -> Section {
  Section(
    title: "AI: " <> ai.task_name(task),
    help: ai.task_help(task) <> ".",
    path: ["ai", "tasks", ai.task_name(task)],
    fields: ai.task_fields(task),
    check: None,
    more: element.none(),
  )
}

fn label(name: String) -> String {
  string.capitalise(name)
}

fn address(section: Section) -> String {
  let path = list.filter(section.path, fn(part) { part != "tasks" })
  "/settings/" <> string.join(path, "/")
}

fn save(
  req: Request,
  conn: Connection,
  config: Config,
  section: Section,
) -> Response {
  case req.method {
    http.Post -> {
      use form <- wisp.require_form(req)
      case
        config.save_form(
          conn,
          config,
          section.path,
          section.fields,
          form.values,
        )
      {
        Ok(saved) -> {
          use Nil <- web.try_db(saved)
          wisp.redirect(address(section))
        }
        Error(problems) ->
          page(config, section, problems, []) |> web.with_status(422)
      }
    }
    _ -> page(config, section, [], [])
  }
}

/// POST …/test
fn test_saved(req: Request, config: Config, section: Section) -> Response {
  use <- wisp.require_method(req, http.Post)
  let outcomes = case section.check {
    Some(check) -> check(config)
    None -> []
  }
  page(config, section, [], outcomes)
}

fn page(
  config: Config,
  section: Section,
  problems: List(Problem),
  tested: List(Result(String, String)),
) -> Response {
  let #(worked, failed) = result.partition(tested)
  let parent = case section.path {
    ["ai", _, ..] -> #("/settings/ai", "AI")
    _ -> #("/settings", "Settings")
  }
  layout.page(section.title, layout.Settings, config, [
    html.p([], [html.a([attribute.href(parent.0)], [html.text(parent.1)])]),
    html.h1([], [html.text(section.title)]),
    html.p([], [html.text(section.help)]),
    layout.errors(list.map(problems, settings.describe)),
    settings_form.view(config, address(section), section.path, section.fields),
    case section.check {
      None -> element.none()
      Some(_) ->
        html.form(
          [
            attribute.method("post"),
            attribute.action(address(section) <> "/test"),
          ],
          [html.button([class("quiet")], [html.text("Test saved settings")])],
        )
    },
    html.div(
      [attribute.role("status")],
      list.map(list.reverse(worked), fn(message) {
        html.p([], [html.text(message)])
      }),
    ),
    layout.errors(list.reverse(failed)),
    section.more,
  ])
}
