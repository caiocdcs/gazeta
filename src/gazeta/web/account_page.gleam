//// Creating the account, signing in and out.

import gazeta/account
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/rate_limit
import gazeta/web.{type Context}
import gazeta/web/layout
import gleam/bool
import gleam/http
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import sqlight.{type Connection}
import wisp.{type Request, type Response}

/// The first browser to get here creates the account.
pub fn setup(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
) -> Response {
  use <- only_with_passwords(ctx)
  use exists <- web.try_db(account.exists(conn))
  use <- bool.lazy_guard(exists, fn() { wisp.redirect("/login") })
  case req.method {
    http.Post -> {
      use #(username, password) <- credentials(req)
      let problems =
        list.flatten([
          case username {
            "" -> ["Choose a name"]
            _ -> []
          },
          case string.length(password) < account.min_password {
            True -> [
              "The password needs at least "
              <> int.to_string(account.min_password)
              <> " characters",
            ]
            False -> []
          },
        ])
      case problems {
        [] -> {
          use Nil <- web.try_db(account.create(conn, username, password))
          start_session(ctx, conn)
        }
        _ -> setup_form(config, problems) |> web.with_status(422)
      }
    }
    _ -> setup_form(config, [])
  }
}

pub fn login(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
) -> Response {
  use <- only_with_passwords(ctx)
  case req.method {
    http.Post -> {
      use #(username, password) <- credentials(req)
      use <- bool.lazy_guard(!rate_limit.allow(ctx.limiter, "login"), fn() {
        wisp.log_warning("too many sign-ins, latest from " <> web.peer(req))
        login_form(config, ["Too many attempts. Wait a few minutes."])
        |> web.with_status(429)
      })
      use right <- web.try_db(account.is_right_password(
        conn,
        username,
        password,
      ))
      case right {
        True -> start_session(ctx, conn)
        False -> {
          // Not the name: people type their password there by mistake.
          wisp.log_warning("failed sign-in from " <> web.peer(req))
          login_form(config, ["Wrong name or password"]) |> web.with_status(401)
        }
      }
    }
    _ -> login_form(config, [])
  }
}

pub fn logout(req: Request, ctx: Context, conn: Connection) -> Response {
  use <- wisp.require_method(req, http.Post)
  use Nil <- web.try_db(account.end_session(conn, web.session_token(req)))
  wisp.redirect("/login") |> web.clear_session(ctx)
}

fn only_with_passwords(ctx: Context, next: fn() -> Response) -> Response {
  case ctx.boot.proxy {
    Some(_) -> wisp.not_found()
    None -> next()
  }
}

fn start_session(ctx: Context, conn: Connection) -> Response {
  use token <- web.try_db(account.start_session(conn, clock.unix_now()))
  wisp.redirect("/") |> web.set_session(ctx, token)
}

fn credentials(
  req: Request,
  next: fn(#(String, String)) -> Response,
) -> Response {
  use form <- wisp.require_form(req)
  let value = fn(name) { list.key_find(form.values, name) |> result.unwrap("") }
  next(#(string.trim(value("username")), value("password")))
}

fn setup_form(config: Config, problems: List(String)) -> Response {
  layout.bare_page("Create your account", config, [
    html.h1([], [html.text("Create your account")]),
    html.p([], [
      html.text("This is the only account. It protects your paper."),
    ]),
    layout.errors(problems),
    form("/setup", "new-password", "Create account"),
  ])
}

fn login_form(config: Config, problems: List(String)) -> Response {
  layout.bare_page("Sign in", config, [
    html.h1([], [html.text("Sign in")]),
    layout.errors(problems),
    form("/login", "current-password", "Sign in"),
  ])
}

fn form(action: String, password_kind: String, submit: String) -> Element(a) {
  html.form([attribute.method("post"), attribute.action(action)], [
    html.label([], [
      html.text("Name"),
      html.input([
        attribute.name("username"),
        attribute.autocomplete("username"),
        attribute.required(True),
      ]),
    ]),
    html.label([], [
      html.text("Password"),
      html.input([
        attribute.type_("password"),
        attribute.name("password"),
        attribute.autocomplete(password_kind),
        attribute.required(True),
      ]),
    ]),
    html.button([], [html.text(submit)]),
  ])
}
