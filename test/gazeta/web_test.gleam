import fake_server
import gazeta/account
import gazeta/config
import gazeta/db
import gazeta/edition
import gazeta/support.{as_owner, get, handle, post, push}
import gazeta/web
import gleam/bit_array
import gleam/http
import gleam/int
import gleam/list
import gleam/string
import gleam/time/calendar.{Date, December}
import wisp/simulate

const day = Date(2026, December, 24)

const with_key = "[settings]\napi_key = \"0123456789abcdef01234567\""

fn body(res) {
  simulate.read_body(res)
}

fn publish(ctx: web.Context) {
  let assert Ok(Nil) = db.with(ctx.database, edition.publish(_, day))
  Nil
}

pub fn everything_needs_signing_in_test() {
  let ctx = support.context("closed", "")
  let closed = [
    "/", "/2026-12-24", "/settings", "/settings/panels/x", "/status",
    "/images/x", "/whatever",
  ]
  list.each(closed, fn(path) {
    let res = handle(get(path), ctx)
    assert #(res.status, list.key_find(res.headers, "location"))
      == #(303, Ok("/setup"))
  })
  let assert "gazeta_session=" <> _ = support.sign_up(ctx)
  list.each(closed, fn(path) {
    let res = handle(get(path), ctx)
    assert list.key_find(res.headers, "location") == Ok("/login")
  })
  assert handle(get("/health"), ctx).status == 200
  assert handle(get("/health/ready"), ctx).status == 200
}

pub fn only_one_account_can_be_created_test() {
  let ctx = support.context("one-account", "")
  let form = [#("username", "eve"), #("password", "long enough")]
  assert handle(
      post("/setup", [#("username", "a"), #("password", "short")]),
      ctx,
    ).status
    == 422
  let _ = support.sign_up(ctx)
  let res = handle(post("/setup", form), ctx)
  assert list.key_find(res.headers, "location") == Ok("/login")
  assert handle(post("/login", form), ctx).status == 401
}

pub fn signing_in_and_out_test() {
  let ctx = support.context("sign-in", "")
  let _ = support.sign_up(ctx)
  let res =
    post("/login", [#("username", "ana"), #("password", "correct horse")])
    |> handle(ctx)
  let session = support.session_of(res)
  assert handle(get("/status") |> as_owner(session), ctx).status == 200
  let _ = handle(post("/logout", []) |> as_owner(session), ctx)
  assert handle(get("/status") |> as_owner(session), ctx).status == 303
}

pub fn guessing_passwords_is_limited_test() {
  let ctx = support.context("guessing", "")
  let _ = support.sign_up(ctx)
  let attempt = fn() {
    handle(post("/login", [#("username", "ana"), #("password", "x")]), ctx).status
  }
  assert list.map(list.repeat(Nil, 6), fn(_) { attempt() })
    == [401, 401, 401, 401, 401, 429]
}

pub fn the_cookie_is_secure_on_https_only_test() {
  let cookie = fn(name, file) {
    let ctx = support.context(name, file)
    let res =
      post("/setup", [#("username", "ana"), #("password", "correct horse")])
      |> handle(ctx)
    let assert Ok(cookie) = list.key_find(res.headers, "set-cookie")
    assert string.contains(cookie, "HttpOnly")
    assert string.contains(cookie, "SameSite=Lax")
    string.contains(cookie, "Secure")
  }
  assert cookie("cookie-https", "public_url = \"https://paper.example\"")
  assert !cookie("cookie-http", "public_url = \"http://192.0.2.1:8000\"")
}

pub fn a_password_is_stored_as_a_salted_hash_test() {
  let hash = account.hash_password("correct horse")
  assert hash != account.hash_password("correct horse")
  assert account.verify_password("correct horse", hash)
  assert !account.verify_password("Correct horse", hash)
  assert !account.verify_password("", "")
}

pub fn a_proxy_is_only_trusted_from_its_address_test() {
  let ctx =
    support.context(
      "proxy",
      "proxy_header = \"Remote-User\"\nproxy_addresses = [\"192.0.2.10\"]",
    )
  let from = fn(peer, user) {
    let req = get("/status") |> simulate.header(web.peer_header, peer)
    let req = case user {
      "" -> req
      _ -> simulate.header(req, "remote-user", user)
    }
    handle(req, ctx).status
  }
  assert from("192.0.2.10", "ana") == 200
  assert from("192.0.2.10", "") == 401
  assert from("192.0.2.11", "ana") == 401
  // No second way in.
  assert handle(get("/setup"), ctx).status == 404
  assert handle(get("/login"), ctx).status == 404
}

pub fn changes_from_other_sites_are_refused_test() {
  let ctx = support.context("csrf", "")
  let session = support.sign_up(ctx)
  let status = fn(headers) {
    list.fold(
      headers,
      simulate.request(http.Post, "/publish") |> as_owner(session),
      fn(req, header: #(String, String)) {
        simulate.header(req, header.0, header.1)
      },
    )
    |> handle(ctx)
    |> fn(res) { res.status }
  }
  assert status([#("origin", "https://evil.example")]) == 403
  assert status([#("sec-fetch-site", "cross-site")]) == 403
  assert status([#("sec-fetch-site", "same-site")]) == 403
  assert status([#("sec-fetch-site", "same-origin")]) == 303
}

pub fn a_pushed_panel_needs_no_settings_test() {
  let ctx = support.context("push", with_key)
  let session = support.sign_up(ctx)
  let png = <<0x89, "PNG\r\n":utf8, 0x1A, 0x0A>>
  let sent =
    "{\"title\":\"<b>Memories</b>\",\"display\":\"cards\",\"items\":[{\"title\":\"3 years ago\",\"image\":\"data:image/png;base64,"
    <> bit_array.base64_encode(png, True)
    <> "\"}]}"
  let res = push("/api/panels/memories?date=2026-12-24", sent) |> handle(ctx)
  assert res.status == 204
  // Not visible until the edition is out.
  assert handle(get("/2026-12-24") |> as_owner(session), ctx).status == 404
  publish(ctx)
  let page = handle(get("/2026-12-24") |> as_owner(session), ctx) |> body
  assert string.contains(page, "3 years ago")
  assert string.contains(page, "&lt;b&gt;Memories&lt;/b&gt;")
  assert !string.contains(page, "<b>Memories")
  let assert Ok(#(_, rest)) = string.split_once(page, "src=\"/images/")
  let assert Ok(#(hash, _)) = string.split_once(rest, "\"")
  let image = handle(get("/images/" <> hash) |> as_owner(session), ctx)
  assert list.key_find(image.headers, "content-type") == Ok("image/png")
  assert simulate.read_body_bits(image) == png
}

pub fn the_api_checks_its_key_and_input_test() {
  let ctx = support.context("api", with_key)
  let fine = fake_server.panel
  let wrong =
    simulate.request(http.Put, "/api/panels/a")
    |> simulate.header("authorization", "Bearer nope")
    |> simulate.string_body(fine)
  assert handle(wrong, ctx).status == 401
  let bad = handle(push("/api/panels/a", "{\"title\":\"T\"}"), ctx)
  assert bad.status == 422
  assert string.contains(body(bad), "items: ")
  assert handle(push("/api/panels/A!", fine), ctx).status == 422
  assert handle(push("/api/panels/a?date=tomorrow", fine), ctx).status == 422
  assert handle(push("/api/panels/a", fine), ctx).status == 204
  // The key opens the API only.
  let page =
    get("/settings")
    |> simulate.header("authorization", "Bearer " <> support.api_key)
  assert handle(page, ctx).status == 303
}

pub fn the_api_is_off_without_a_key_test() {
  let ctx = support.context("api-off", "")
  let req =
    simulate.request(http.Put, "/api/panels/a")
    |> simulate.header("authorization", "Bearer ")
    |> simulate.string_body(fake_server.panel)
  assert handle(req, ctx).status == 401
}

pub fn headlines_test() {
  let ctx = support.context("headlines", with_key)
  let read = fn(date) {
    simulate.request(http.Get, "/api/editions/" <> date)
    |> simulate.header("authorization", "Bearer " <> support.api_key)
    |> handle(ctx)
  }
  let _ = handle(push("/api/panels/a?date=2026-12-24", fake_server.panel), ctx)
  assert read("latest").status == 404
  publish(ctx)
  let text = body(read("latest"))
  assert string.contains(text, "http://localhost:8000/2026-12-24")
  assert string.contains(text, "From another program")
  assert body(read("2026-12-24")) == text
  assert read("nonsense").status == 404
}

pub fn a_panel_can_be_set_up_in_the_ui_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let ctx = support.context("ui", "")
  let session = support.sign_up(ctx)
  let send = fn(path, form) {
    handle(post(path, form) |> as_owner(session), ctx)
  }
  let page = fn(path) { body(handle(get(path) |> as_owner(session), ctx)) }
  assert send("/settings/panels", [#("id", "sys"), #("type", "http")]).status
    == 303
  assert send("/settings/panels", [#("id", "sys"), #("type", "http")]).status
    == 422
  assert send("/settings/panels", [#("id", "x"), #("type", "nope")]).status
    == 422
  assert string.contains(page("/settings"), "needs attention")

  let bad = send("/settings/panels/sys", [#("url", "nonsense")])
  assert bad.status == 422
  assert string.contains(body(bad), "url: must be an http")

  assert send("/settings/panels/sys", [
      #("url", url <> "/private"),
      #("token", "right"),
    ]).status
    == 303
  let form = page("/settings/panels/sys")
  assert string.contains(form, url)
  assert !string.contains(form, "right")
  // A blank secret keeps the saved one.
  let _ = send("/settings/panels/sys", [#("token", ""), #("title", "Mine")])
  let tested = body(send("/settings/panels/sys/test", []))
  assert string.contains(tested, "Backups")

  assert send("/publish", []).status == 303
  assert string.contains(page("/"), "Mine")

  assert send("/settings/panels/sys/remove", []).status == 303
  assert string.contains(page("/settings"), "No panels yet")
}

pub fn what_the_file_sets_is_locked_test() {
  let ctx = support.context("locked", "[settings]\ntitle = \"The File\"")
  let session = support.sign_up(ctx)
  let res =
    post("/settings", [#("title", "Changed"), #("publish_at", "09:00")])
    |> as_owner(session)
    |> handle(ctx)
  assert res.status == 303
  let assert Ok(config) = db.with(ctx.database, config.current(ctx.boot, _))
  assert string.contains(
    body(handle(get("/settings") |> as_owner(session), ctx)),
    "Set in the config file or the environment",
  )
  assert config.general.title == "The File"
  assert config.general.publish_at == 540
}
