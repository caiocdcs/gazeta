import fake_server
import gazeta/press
import gazeta/support.{get, handle, post}
import gazeta/web
import gleam/int
import gleam/list
import gleam/string
import wisp
import wisp/simulate

@external(erlang, "gazeta_log_test_ffi", "capture")
fn capture(work: fn() -> a) -> String

@external(erlang, "gazeta_log_test_ffi", "crash_with")
fn crash_with(secret: String) -> Nil

fn count(text: String, part: String) -> Int {
  list.length(string.split(text, part)) - 1
}

pub fn a_crash_keeps_its_data_to_itself_test() {
  let log = capture(fn() { crash_with("hunter2") })
  assert !string.contains(log, "hunter2")
  assert string.contains(log, "noproc in gen_server:call")
  assert string.contains(log, "badmatch")
  assert string.contains(log, "gazeta_log_test_ffi:")
}

fn refuse(secret: String) -> Result(Nil, String) {
  Error(secret)
}

pub fn a_page_that_crashes_keeps_quiet_too_test() {
  let ctx = support.context("log-crash", "")
  let log =
    capture(fn() {
      let res =
        web.middleware(get("/broken"), ctx, fn(_) {
          let assert Ok(Nil) = refuse("hunter2")
          wisp.ok()
        })
      assert res.status == 500
    })
  assert !string.contains(log, "hunter2")
  assert string.contains(log, "/broken crashed: let_assert in gazeta/log_test")
  assert string.contains(log, "ERROR 500 GET /broken")
}

pub fn a_message_stays_on_its_line_test() {
  assert capture(fn() { wisp.log_info("one\nERROR two\u{1b}[2J") })
    == "INFO one ERROR two [2J\n"
}

pub fn failures_are_told_once_with_their_reason_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let file = fn(path) { "
[settings]
publish_at = \"00:00\"
[settings.reader]
url = \"" <> url <> "/nothing\"
[settings.notify]
url = \"" <> url <> "/nothing\"
[settings.panels.backups]
type = \"http\"
url = \"" <> url <> path <> "\"" }
  let ctx = support.context("log-failures", file("/secret-path"))
  let check = fn(ctx: web.Context) {
    capture(fn() { press.perform(ctx.boot, ctx.database, press.Check) })
  }
  let first = check(ctx)
  assert string.contains(
    first,
    "WARN panel backups failed: the server answered HTTP 404\n",
  )
  assert string.contains(first, "INFO edition published in ")
  assert string.contains(first, " s, panels: 1, failed: 1\n")
  assert count(first, "WARN sync failed: ") == 1
  assert count(first, "WARN announcement failed: ") == 1
  assert !string.contains(first, "secret-path")
  assert !string.contains(first, url)

  let again = check(ctx)
  assert string.contains(again, "DEBUG trying again: backups")
  assert !string.contains(again, "WARN")

  let mended = support.context("log-mended", file("/panel"))
  let log = check(web.Context(..mended, database: ctx.database))
  assert string.contains(log, "INFO panel backups works again")
}

pub fn requests_that_matter_test() {
  let ctx = support.context("log-requests", "")
  let _ = support.sign_up(ctx)
  let log =
    capture(fn() {
      let _ = handle(get("/health"), ctx)
      let _ = handle(get("/static/base.css"), ctx)
      let _ = handle(get("/static/nothing.css"), ctx)
      let _ = handle(get("/login"), ctx)
      post("/login", [#("username", "hunter2"), #("password", "hunter3")])
      |> simulate.header(web.peer_header, "192.0.2.7")
      |> handle(ctx)
    })
  assert string.contains(log, "DEBUG 200 GET /health\n")
  assert string.contains(log, "DEBUG 200 GET /static/base.css\n")
  assert !string.contains(log, "INFO 200 GET /static")
  assert string.contains(log, "/static/nothing.css")
  assert string.contains(log, "INFO 200 GET /login\n")
  assert string.contains(log, "WARN failed sign-in from 192.0.2.7\n")
  assert !string.contains(log, "hunter")
}
