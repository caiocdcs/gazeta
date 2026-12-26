import gazeta/activity
import gazeta/config
import gazeta/db
import gazeta/db/migrate
import gazeta/press
import gazeta/rate_limit
import gazeta/web.{type Context, Context}
import gazeta/web/router
import gleam/dict
import gleam/http
import gleam/list
import gleam/option.{None}
import gleam/string
import gleam/time/calendar
import simplifile
import sqlight
import wisp.{type Request, type Response}
import wisp/simulate

pub const api_key = "0123456789abcdef01234567"

/// A context with its own empty database.
pub fn context(name: String, file: String) -> Context {
  context_with(name, file, [])
}

pub fn context_with(
  name: String,
  file: String,
  env: List(#(String, String)),
) -> Context {
  let directory = "build/test-data"
  let database = directory <> "/" <> name <> ".db"
  let assert Ok(Nil) = simplifile.create_directory_all(directory)
  list.each(["", "-wal", "-shm"], fn(suffix) {
    simplifile.delete(database <> suffix)
  })
  let assert Ok(conn) = db.connect(database)
  let assert Ok(_) = migrate.run(conn, "priv/migrations")
  let assert Ok(Nil) = sqlight.close(conn)
  let assert Ok(boot) = config.boot(file, dict.from_list(env))
  let assert Ok(limiter) =
    rate_limit.start(rate_limit.Limit(max: 5, window_ms: 60_000), None)
  let assert Ok(activity) = activity.start(None)
  Context(
    boot:,
    database:,
    static_directory: "priv/static",
    limiter: limiter.data,
    ask: press.perform(boot, database, _),
    activity: activity.data,
  )
}

/// For work whose progress nobody follows.
pub fn quiet(_change) -> Nil {
  Nil
}

pub fn handle(req: Request, ctx: Context) -> Response {
  router.handle_request(req, ctx)
}

pub fn get(path: String) -> Request {
  simulate.browser_request(http.Get, path)
}

pub fn post(path: String, form: List(#(String, String))) -> Request {
  simulate.browser_request(http.Post, path) |> simulate.form_body(form)
}

pub fn push(path: String, body: String) -> Request {
  simulate.request(http.Put, path)
  |> simulate.header("authorization", "Bearer " <> api_key)
  |> simulate.string_body(body)
}

/// A day in December 2026.
pub fn day(number: Int) -> calendar.Date {
  calendar.Date(2026, calendar.December, number)
}

/// Creates the account and gives its session cookie.
pub fn sign_up(ctx: Context) -> String {
  let res =
    post("/setup", [#("username", "ana"), #("password", "correct horse")])
    |> handle(ctx)
  assert res.status == 303
  session_of(res)
}

pub fn session_of(res: Response) -> String {
  let assert Ok(cookie) = list.key_find(res.headers, "set-cookie")
  let assert Ok(value) = split_cookie(cookie)
  value
}

pub fn as_owner(req: Request, session: String) -> Request {
  simulate.header(req, "cookie", session)
}

fn split_cookie(header: String) -> Result(String, Nil) {
  string.split(header, ";") |> list.first
}
