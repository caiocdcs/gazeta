//// `/settings`: the general settings and every panel's own. Forms are drawn
//// from the fields, so a new panel type needs nothing here.

import gazeta/account
import gazeta/clock
import gazeta/config.{type Config, Collected, Pushed}
import gazeta/edition
import gazeta/panel
import gazeta/panel/registry
import gazeta/settings.{
  type Field, type Problem, type Value, ChoiceInput, Invalid, LongTextInput,
  NumberInput, Problem, SecretInput, TextInput, TimeInput, UrlInput,
}
import gazeta/sync
import gazeta/web.{type Context}
import gazeta/web/layout
import gazeta/web/panel_view
import gleam/http
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import lustre/attribute.{attribute as attr, class}
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

// --- Pages ------------------------------------------------------------------

pub fn index(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
) -> Response {
  case req.method {
    http.Post -> {
      use form <- wisp.require_form(req)
      case config.save_form(conn, config, [], general_fields(), form.values) {
        Ok(saved) -> {
          use Nil <- web.try_db(saved)
          wisp.redirect("/settings")
        }
        Error(problems) ->
          index_page(ctx, config, problems, None) |> web.with_status(422)
      }
    }
    _ -> index_page(ctx, config, [], None)
  }
}

/// POST /settings/api-key: makes a new key and shows it this once.
pub fn new_api_key(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
) -> Response {
  use <- wisp.require_method(req, http.Post)
  case config.is_locked(config, ["api_key"]) {
    True -> wisp.response(409)
    False -> {
      let key = account.new_token()
      use Nil <- web.try_db(config.save(conn, [], [#("api_key", Some(key))]))
      index_page(ctx, config, [], Some(key))
      |> wisp.set_header("cache-control", "no-store")
    }
  }
}

/// POST /settings/panels: declares a panel, then opens its settings.
pub fn add_panel(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
) -> Response {
  use <- wisp.require_method(req, http.Post)
  use form <- wisp.require_form(req)
  let id = value_of(form.values, "id") |> string.trim |> string.lowercase
  let kind = value_of(form.values, "type")
  let known = kind == "push" || result.is_ok(registry.find(kind))
  case panel.valid_id(id), config.panel(config, id), known {
    True, Error(Nil), True -> {
      use Nil <- web.try_db(
        config.save(conn, ["panels", id], [#("type", Some(kind))]),
      )
      wisp.redirect("/settings/panels/" <> id)
    }
    False, _, _ ->
      refuse(ctx, config, "The id uses only a-z, 0-9, - and _, 40 at most")
    _, Ok(_), _ -> refuse(ctx, config, "There is already a panel " <> id)
    _, _, False -> refuse(ctx, config, "Choose what makes the panel")
  }
}

fn refuse(ctx: Context, config: Config, message: String) -> Response {
  index_page(ctx, config, [Problem(["New panel"], Invalid(message))], None)
  |> web.with_status(422)
}

pub fn panel(
  req: Request,
  conn: Connection,
  config: Config,
  id: String,
) -> Response {
  use fields <- with_fields(config, id)
  case req.method {
    http.Post -> {
      use form <- wisp.require_form(req)
      case config.save_form(conn, config, ["panels", id], fields, form.values) {
        Ok(saved) -> {
          use Nil <- web.try_db(saved)
          wisp.redirect("/settings/panels/" <> id)
        }
        Error(problems) ->
          panel_page(config, id, fields, problems, element.none())
          |> web.with_status(422)
      }
    }
    _ -> panel_page(config, id, fields, [], element.none())
  }
}

/// POST /settings/panels/<id>/test: makes the panel now, with its saved
/// settings, and shows it without touching the edition.
pub fn test_panel(
  req: Request,
  ctx: Context,
  config: Config,
  id: String,
) -> Response {
  use <- wisp.require_method(req, http.Post)
  use fields <- with_fields(config, id)
  let today = clock.now(config.general.timezone).date
  let outcome = case config.panel(config, id) {
    Ok(Ok(panel)) ->
      case panel.source {
        Collected(collect) ->
          collect(edition.job(ctx.database, config, id, today))
          |> result.try(panel.check)
        Pushed -> Error("This panel waits for another program to push it")
      }
    Ok(Error(problems)) -> Error(edition.describe(problems))
    Error(Nil) -> Error("There is no such panel")
  }
  panel_page(config, id, fields, [], case outcome {
    Ok(made) -> panel_view.view(id, made)
    Error(reason) -> layout.errors([reason])
  })
}

pub fn remove_panel(req: Request, conn: Connection, id: String) -> Response {
  use <- wisp.require_method(req, http.Post)
  use Nil <- web.try_db(config.remove_panel(conn, id))
  wisp.redirect("/settings")
}

pub fn reader(req: Request, conn: Connection, config: Config) -> Response {
  let fields = settings.fields(config.reader_spec())
  case req.method {
    http.Post -> {
      use form <- wisp.require_form(req)
      case config.save_form(conn, config, ["reader"], fields, form.values) {
        Ok(saved) -> {
          use Nil <- web.try_db(saved)
          wisp.redirect("/settings/reader")
        }
        Error(problems) ->
          reader_page(config, problems, element.none())
          |> web.with_status(422)
      }
    }
    _ -> reader_page(config, [], element.none())
  }
}

/// POST /settings/reader/test: signs in with the saved settings.
pub fn test_reader(req: Request, config: Config) -> Response {
  use <- wisp.require_method(req, http.Post)
  let outcome = case config.reader {
    Some(reader) -> sync.check(reader.account)
    None -> Error("Set its address first")
  }
  reader_page(config, [], case outcome {
    Ok(message) -> html.p([attribute.role("status")], [html.text(message)])
    Error(reason) -> layout.errors([reason])
  })
}

fn reader_page(
  config: Config,
  problems: List(Problem),
  tested: Element(a),
) -> Response {
  let fields = settings.fields(config.reader_spec())
  layout.page("Feed reader", config.general.title, [
    html.p([], [
      html.a([attribute.href("/settings")], [html.text("Settings")]),
    ]),
    html.h1([], [html.text("Feed reader")]),
    html.p([], [
      html.text(
        "FreshRSS, Miniflux or any server with the Google Reader API. It fetches the feeds; add a news panel to see them in the edition.",
      ),
    ]),
    layout.errors(list.map(problems, settings.describe)),
    settings_form(config, "/settings/reader", ["reader"], fields),
    html.form(
      [attribute.method("post"), attribute.action("/settings/reader/test")],
      [html.button([class("quiet")], [html.text("Test saved settings")])],
    ),
    tested,
  ])
}

/// The fields of a declared panel; 404 when there is none.
fn with_fields(
  config: Config,
  id: String,
  next: fn(List(Field)) -> Response,
) -> Response {
  case settings.get(config.all, ["panels", id]) {
    Ok(settings.Table(values)) ->
      next(settings.fields(config.panel_spec(values)))
    _ -> wisp.not_found()
  }
}

fn value_of(form: List(#(String, String)), key: String) -> String {
  list.key_find(form, key) |> result.unwrap("")
}

// --- Views ------------------------------------------------------------------

/// The API key has its own button.
fn general_fields() -> List(Field) {
  list.filter(settings.fields(config.general_spec()), fn(field) {
    field.key != "api_key"
  })
}

fn index_page(
  ctx: Context,
  config: Config,
  problems: List(Problem),
  new_key: Option(String),
) -> Response {
  let site = config.general.title
  layout.page("Settings", site, [
    html.h1([], [html.text("Settings")]),
    layout.errors(list.map(problems, settings.describe)),
    html.h2([], [html.text("Panels")]),
    panel_list(config),
    new_panel_form(),
    html.h2([], [html.text("Feed reader")]),
    html.p([], [
      html.text(case config.reader {
        Some(_) -> "Connected. "
        None -> "Not connected. "
      }),
      html.a([attribute.href("/settings/reader")], [html.text("Change")]),
    ]),
    html.h2([], [html.text("General")]),
    settings_form(config, "/settings", [], general_fields()),
    html.h2([], [html.text("API key")]),
    api_key(config, new_key),
    case ctx.boot.proxy {
      Some(_) -> element.none()
      None ->
        html.form([attribute.method("post"), attribute.action("/logout")], [
          html.button([class("quiet")], [html.text("Sign out")]),
        ])
    },
  ])
}

fn panel_list(config: Config) -> Element(a) {
  case config.panels(config) {
    [] -> html.p([class("empty")], [html.text("No panels yet.")])
    panels ->
      html.ul(
        [class("declared")],
        list.map(panels, fn(entry) {
          let #(id, panel) = entry
          html.li([], [
            html.a([attribute.href("/settings/panels/" <> id)], [html.text(id)]),
            html.span([class("note")], [
              html.text(case panel {
                Error(_) -> "needs attention"
                Ok(panel) -> {
                  let options = panel.options
                  case options.enabled, options.days {
                    False, _ -> options.kind <> ", off"
                    True, [] -> options.kind
                    True, _ -> options.kind <> ", some days"
                  }
                }
              }),
            ]),
          ])
        }),
      )
  }
}

fn new_panel_form() -> Element(a) {
  let kinds = [
    #("push", "Sent by another program"),
    ..list.map(registry.all(), fn(panel_type) {
      #(panel.name(panel_type), panel.help(panel_type))
    })
  ]
  html.form(
    [
      class("inline"),
      attribute.method("post"),
      attribute.action("/settings/panels"),
    ],
    [
      html.label([], [
        html.text("Id"),
        html.input([
          attribute.name("id"),
          attribute.required(True),
          attribute.placeholder("weather"),
          attribute.pattern("[a-z0-9_-]{1,40}"),
        ]),
      ]),
      html.label([], [
        html.text("Type"),
        html.select(
          [attribute.name("type")],
          list.map(kinds, fn(kind) {
            html.option([attribute.value(kind.0)], kind.0 <> ": " <> kind.1)
          }),
        ),
      ]),
      html.button([], [html.text("Add panel")]),
    ],
  )
}

fn api_key(config: Config, new_key: Option(String)) -> Element(a) {
  let locked = config.is_locked(config, ["api_key"])
  let exists = option.is_some(config.general.api_key)
  html.div([], [
    case new_key {
      Some(key) ->
        html.p([class("new-key"), attribute.role("status")], [
          html.text("Copy it now, it is not shown again: "),
          html.code([], [html.text(key)]),
        ])
      None ->
        html.p([], [
          html.text(case locked, exists {
            True, _ -> "Set in the config file or the environment."
            False, True -> "There is a key. A new one replaces it."
            False, False -> "Programs need a key to push panels."
          }),
        ])
    },
    case locked {
      True -> element.none()
      False ->
        html.form(
          [attribute.method("post"), attribute.action("/settings/api-key")],
          [html.button([class("quiet")], [html.text("New API key")])],
        )
    },
  ])
}

fn panel_page(
  config: Config,
  id: String,
  fields: List(Field),
  problems: List(Problem),
  tested: Element(a),
) -> Response {
  let site = config.general.title
  let path = ["panels", id]
  let action = "/settings/panels/" <> id
  layout.page(id, site, [
    html.p([], [
      html.a([attribute.href("/settings")], [html.text("Settings")]),
    ]),
    html.h1([], [html.text(id)]),
    layout.errors(list.map(problems, settings.describe)),
    settings_form(config, action, path, fields),
    html.form([attribute.method("post"), attribute.action(action <> "/test")], [
      html.button([class("quiet")], [html.text("Test saved settings")]),
    ]),
    tested,
    case config.is_locked(config, path) {
      True -> element.none()
      False ->
        html.form(
          [attribute.method("post"), attribute.action(action <> "/remove")],
          [html.button([class("quiet danger")], [html.text("Remove panel")])],
        )
    },
  ])
}

fn settings_form(
  config: Config,
  action: String,
  path: List(String),
  fields: List(Field),
) -> Element(a) {
  html.form(
    [attribute.method("post"), attribute.action(action)],
    list.append(
      list.map(fields, fn(field) {
        field_view(
          field,
          settings.get(config.all, list.append(path, [field.key]))
            |> option.from_result,
          config.is_locked(config, list.append(path, [field.key])),
        )
      }),
      [html.button([], [html.text("Save")])],
    ),
  )
}

fn field_view(field: Field, value: Option(Value), locked: Bool) -> Element(a) {
  let current = option.map(value, settings.to_text) |> option.unwrap("")
  let is_saved_secret = field.input == SecretInput && value != None
  let common = [
    attribute.name(field.key),
    attribute.disabled(locked),
    attribute.required(field.required && !is_saved_secret),
  ]
  let input = fn(kind, more) {
    html.input([
      attribute.type_(kind),
      attribute.value(current),
      attribute.placeholder(field.default),
      ..list.append(more, common)
    ])
  }
  html.label([], [
    html.text(string.replace(field.key, "_", " ") |> string.capitalise),
    case field.input {
      ChoiceInput(choices) -> choice(common, choices, current, field.default)
      LongTextInput ->
        html.textarea(
          [attribute.rows(6), attribute.placeholder(field.default), ..common],
          current,
        )
      SecretInput ->
        html.input([
          attribute.type_("password"),
          attribute.autocomplete("off"),
          attribute.placeholder(case is_saved_secret {
            True -> "Saved; leave blank to keep it"
            False -> ""
          }),
          ..common
        ])
      TextInput -> input("text", [])
      UrlInput -> input("url", [])
      NumberInput -> input("number", [attr("inputmode", "numeric")])
      // A time input shows no placeholder.
      TimeInput if current == "" ->
        html.input([
          attribute.type_("time"),
          attribute.value(field.default),
          ..common
        ])
      TimeInput -> input("time", [])
    },
    html.small([], [
      html.text(field.help),
      case locked {
        True -> html.text(". Set in the config file or the environment.")
        False -> element.none()
      },
    ]),
  ])
}

fn choice(
  common: List(attribute.Attribute(a)),
  choices: List(String),
  current: String,
  default: String,
) -> Element(a) {
  let current = case current {
    "" -> default
    _ -> current
  }
  html.select(
    common,
    list.map(choices, fn(name) {
      html.option(
        [attribute.value(name), attribute.selected(name == current)],
        name,
      )
    }),
  )
}
