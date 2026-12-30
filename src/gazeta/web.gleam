//// Request context and what every request goes through.

import exception
import gazeta/account
import gazeta/activity
import gazeta/clock
import gazeta/config.{type Boot, type Config, Proxy}
import gazeta/db
import gazeta/log
import gazeta/press
import gazeta/rate_limit
import gazeta/theme
import gleam/bool
import gleam/erlang/application
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/cookie
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import sqlight.{type Connection}
import wisp.{type Request, type Response}

pub type Context {
  Context(
    boot: Boot,
    database: String,
    static_directory: String,
    /// Counts attempts to sign in.
    limiter: Subject(rate_limit.Message),
    /// Hands work to the press, without waiting for it.
    ask: fn(press.Message) -> Nil,
    /// What the press is doing, for pages that show it.
    activity: Subject(activity.Message),
  )
}

/// A panel may carry a few photos.
const max_body_size = 10_000_000

/// Set by the server from the connection itself, never by the client.
pub const peer_header = "x-gazeta-peer"

const session_cookie = "gazeta_session"

/// Images may come from any https site, since panels link to them; nothing
/// else leaves our own origin and no inline script runs.
const content_security_policy =
  "default-src 'self'; img-src 'self' https:; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"

pub fn middleware(
  req: Request,
  ctx: Context,
  handle: fn(Request) -> Response,
) -> Response {
  let req =
    req
    |> wisp.set_max_body_size(max_body_size)
    |> wisp.set_max_files_size(0)
  use <- log_request(req)
  use <- security_headers
  use <- rescue_crashes(req)
  use req <- wisp.handle_head(req)
  use <- wisp.serve_static(req, under: "/static/lustre", from: lustre_files())
  use <- wisp.serve_static(req, under: "/static", from: ctx.static_directory)
  use <- serve_themes(req, theme.folders(ctx.boot.data_dir))
  use <- refuse_other_sites(req)
  handle(req)
}

/// Files and health checks would bury the rest, so they only count when
/// something is wrong with them.
fn log_request(req: Request, handle: fn() -> Response) -> Response {
  let res = handle()
  let line =
    int.to_string(res.status)
    <> " "
    <> string.uppercase(http.method_to_string(req.method))
    <> " "
    <> req.path
  let is_routine = case wisp.path_segments(req) {
    ["static", ..] | ["themes", ..] | ["health", ..] -> True
    _ -> False
  }
  case res.status {
    status if status >= 500 -> wisp.log_error(line)
    status if status < 400 && is_routine -> wisp.log_debug(line)
    _ -> wisp.log_info(line)
  }
  res
}

/// Not wisp's own, which logs everything a crash had at hand.
fn rescue_crashes(req: Request, handle: fn() -> Response) -> Response {
  case exception.rescue(handle) {
    Ok(res) -> res
    Error(crash) -> {
      wisp.log_error(req.path <> " crashed: " <> log.describe_crash(crash))
      wisp.internal_server_error()
    }
  }
}

/// Where the connection comes from: behind a proxy, that is the proxy.
pub fn peer(req: request.Request(body)) -> String {
  request.get_header(req, peer_header) |> result.unwrap("")
}

/// What connects a page to its live parts comes with Lustre.
fn lustre_files() -> String {
  application.priv_directory("lustre")
  |> result.map(string.append(_, "/static"))
  |> result.unwrap("")
}

/// Anyone may read these: the page to sign in needs them too.
fn serve_themes(
  req: Request,
  folders: List(String),
  next: fn() -> Response,
) -> Response {
  case folders {
    [] -> next()
    [folder, ..others] ->
      wisp.serve_static(req, under: "/themes/", from: folder, next: fn() {
        serve_themes(req, others, next)
      })
  }
}

/// A day, so that text doesn't jump on every page while its font is checked.
fn keep_fonts(res: Response) -> Response {
  case response.get_header(res, "content-type") {
    Ok("font/" <> _) ->
      wisp.set_header(res, "cache-control", "public, max-age=86400")
    _ -> res
  }
}

fn security_headers(handle: fn() -> Response) -> Response {
  handle()
  |> keep_fonts
  |> wisp.set_header("content-security-policy", content_security_policy)
  |> wisp.set_header("x-content-type-options", "nosniff")
  |> wisp.set_header("referrer-policy", "no-referrer")
}

/// Refuses changes sent by a page of another site. This also holds when a
/// proxy signs people in, where dropping our cookie would not help.
fn refuse_other_sites(req: Request, next: fn() -> Response) -> Response {
  let is_change = req.method != http.Get
  let from_here = case
    request.get_header(req, "sec-fetch-site"),
    request.get_header(req, "origin")
  {
    Ok("same-origin"), _ | Ok("none"), _ -> True
    Ok(_), _ -> False
    Error(Nil), Ok(_) -> is_own_origin(req)
    // Not a browser: no cookies to abuse.
    Error(Nil), Error(Nil) -> True
  }
  case is_change && !from_here {
    True -> wisp.response(403) |> wisp.string_body("Sent from another site")
    False -> next()
  }
}

/// Whether a browser says that one of our own pages sent this. For live parts
/// it is the only guard: browsers let any site open a WebSocket here.
pub fn is_own_origin(req: request.Request(body)) -> Bool {
  case request.get_header(req, "origin") {
    Ok(origin) -> origin_host(origin) == Ok(host(req))
    Error(Nil) -> False
  }
}

fn origin_host(origin: String) -> Result(String, Nil) {
  use parsed <- result.try(uri.parse(origin))
  use host <- result.map(option.to_result(parsed.host, Nil))
  string.lowercase(host)
}

fn host(req: request.Request(body)) -> String {
  case request.get_header(req, "host") {
    Ok(host) -> host
    Error(Nil) -> req.host
  }
  |> string.split(":")
  |> list.first
  |> result.unwrap("")
  |> string.lowercase
}

// --- Database ---------------------------------------------------------------

/// Opens a connection for one request, with the settings as they are now.
pub fn with_config(
  req: Request,
  ctx: Context,
  handle: fn(Connection, Config) -> Response,
) -> Response {
  let response = {
    use conn <- db.with(ctx.database)
    use config <- result.map(config.current(ctx.boot, conn))
    handle(conn, with_own_mode(config, req))
  }
  use response <- try_db(response)
  response
}

pub fn try_db(
  outcome: Result(a, sqlight.Error),
  next: fn(a) -> Response,
) -> Response {
  case outcome {
    Ok(value) -> next(value)
    Error(error) -> server_error(error)
  }
}

fn server_error(error: sqlight.Error) -> Response {
  wisp.log_error("database: " <> error.message)
  wisp.internal_server_error()
}

// --- Light and dark ---------------------------------------------------------

const mode_cookie = "gazeta_mode"

/// This browser's choice of light or dark comes before the settings.
fn with_own_mode(config: Config, req: Request) -> Config {
  let own =
    request.get_cookies(req)
    |> list.key_find(mode_cookie)
    |> result.try(config.parse_mode)
  case own {
    Ok(mode) ->
      config.Config(
        ..config,
        appearance: config.Appearance(..config.appearance, mode:),
      )
    Error(Nil) -> config
  }
}

/// `POST <page>?mode=dark` keeps the choice and goes back to the page.
pub fn switch_mode(
  req: Request,
  ctx: Context,
  next: fn() -> Response,
) -> Response {
  let mode =
    list.key_find(wisp.get_query(req), "mode")
    |> result.try(config.parse_mode)
  case req.method, mode {
    http.Post, Ok(mode) -> {
      // Built from its parts, so it can't lead to another site.
      let page = "/" <> string.join(wisp.path_segments(req), "/")
      wisp.redirect(page)
      |> cookie(ctx, mode_cookie, config.mode_name(mode), a_year)
    }
    _, _ -> next()
  }
}

/// Back to what the settings say.
pub fn forget_mode(res: Response, ctx: Context) -> Response {
  cookie(res, ctx, mode_cookie, "", 0)
}

const a_year = 31_536_000

// --- Signing in -------------------------------------------------------------

pub fn is_owner(
  req: request.Request(body),
  ctx: Context,
  conn: Connection,
) -> Result(Bool, sqlight.Error) {
  case ctx.boot.proxy {
    Some(proxy) -> Ok(is_from_proxy(req, proxy))
    None -> account.is_session(conn, session_token(req), clock.unix_now())
  }
}

/// Lets only the owner through. Everyone else goes to sign in, or to create
/// the account when there is none yet.
pub fn require_owner(
  req: Request,
  ctx: Context,
  conn: Connection,
  next: fn() -> Response,
) -> Response {
  case ctx.boot.proxy {
    Some(_) -> {
      use signed_in <- try_db(is_owner(req, ctx, conn))
      case signed_in {
        True -> next()
        False ->
          wisp.response(401)
          |> wisp.string_body("Sign in through the reverse proxy")
      }
    }
    None -> {
      use signed_in <- try_db(is_owner(req, ctx, conn))
      use <- bool.lazy_guard(signed_in, next)
      use exists <- try_db(account.exists(conn))
      case exists {
        True -> wisp.redirect("/login")
        False -> wisp.redirect("/setup")
      }
    }
  }
}

fn is_from_proxy(req: request.Request(body), proxy: config.Proxy) -> Bool {
  let Proxy(header:, addresses:) = proxy
  let named = request.get_header(req, header) |> result.unwrap("") != ""
  named && list.contains(addresses, peer(req))
}

pub fn set_session(res: Response, ctx: Context, token: String) -> Response {
  cookie(res, ctx, session_cookie, token, account.session_seconds)
}

pub fn clear_session(res: Response, ctx: Context) -> Response {
  cookie(res, ctx, session_cookie, "", 0)
}

/// The cookie is https-only when that is how the site is reached. wisp's own
/// helper would also demand https on a plain http LAN address.
fn cookie(
  res: Response,
  ctx: Context,
  name: String,
  value: String,
  age: Int,
) -> Response {
  let scheme = case string.starts_with(ctx.boot.public_url, "https://") {
    True -> http.Https
    False -> http.Http
  }
  response.set_cookie(
    res,
    name,
    value,
    cookie.Attributes(..cookie.defaults(scheme), max_age: Some(age)),
  )
}

pub fn session_token(req: request.Request(body)) -> String {
  request.get_cookies(req)
  |> list.key_find(session_cookie)
  |> result.unwrap("")
}

pub fn with_status(res: Response, status: Int) -> Response {
  response.Response(..res, status:)
}
