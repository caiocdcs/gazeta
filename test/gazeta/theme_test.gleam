import gazeta/config
import gazeta/settings
import gazeta/support.{as_owner, get, handle, post}
import gazeta/theme
import gleam/dict
import gleam/http/response
import gleam/list
import gleam/string
import simplifile
import wisp
import wisp/simulate

fn own_theme(name: String, theme: String) -> String {
  let data = "build/test-data/" <> name
  let folder = data <> "/themes/" <> theme
  let assert Ok(Nil) = simplifile.create_directory_all(folder)
  let assert Ok(Nil) = simplifile.write(folder <> "/theme.css", "/* own */")
  "data_dir = \"" <> data <> "\"\n"
}

fn location(res: wisp.Response) {
  response.get_header(res, "location")
}

pub fn a_folder_is_a_theme_test() {
  let file = own_theme("themes", "evening")
  let assert Ok(Nil) =
    simplifile.create_directory_all("build/test-data/themes/themes/empty")
  let assert Ok(boot) = config.boot(file, dict.new())
  let themes = fn() { config.from_layers(boot, dict.new()).themes }
  assert themes() == ["gazette", "evening", "plain"]
  // Without a restart.
  let _ = own_theme("themes", "morning")
  assert themes() == ["gazette", "evening", "morning", "plain"]
  let assert Ok(Nil) =
    simplifile.delete("build/test-data/themes/themes/morning")
}

pub fn a_theme_that_does_not_exist_is_named_at_startup_test() {
  let assert Error([problem]) =
    config.boot("[settings.appearance]\ntheme = \"nope\"", dict.new())
  assert settings.describe(problem)
    == "settings.appearance.theme: must be one of gazette, plain"
}

pub fn themes_are_served_to_anyone_test() {
  let ctx = support.context("themes-served", own_theme("served", "plain"))
  let own = handle(get("/themes/plain/theme.css"), ctx)
  // The owner's comes before the built-in one of that name.
  assert own.status == 200
  assert simulate.read_body(own) == "/* own */"
  assert handle(get("/themes/gazette/theme.css"), ctx).status == 200
  let font = handle(get("/themes/gazette/fell.woff2"), ctx)
  assert response.get_header(font, "content-type") == Ok("font/woff2")
  assert response.get_header(font, "cache-control")
    == Ok("public, max-age=86400")
  // Nothing outside the folders, such as the database next to them.
  assert handle(get("/themes/../gazeta.db"), ctx).status != 200
  assert handle(get("/themes/%2e%2e/gazeta.db"), ctx).status != 200
}

pub fn every_theme_only_uses_its_own_files_test() {
  let themes = theme.all(["priv/themes"])
  assert themes == ["gazette", "plain"]
  use name <- list.each(themes)
  let folder = "priv/themes/" <> name
  let assert Ok(css) = simplifile.read(folder <> "/theme.css")
  assert !string.contains(css, "//")
  let assert [_, ..files] = string.split(css, "url(")
    as "split always gives a first part"
  use rest <- list.each(files)
  // From the root: Safari resolves them against the page in a live part.
  let assert Ok(#("/themes/" <> file, _)) = string.split_once(rest, ")")
  assert string.starts_with(file, name <> "/")
  assert simplifile.is_file("priv/themes/" <> file) == Ok(True)
}

pub fn the_chosen_theme_is_on_every_page_test() {
  let ctx =
    support.context(
      "theme-chosen",
      "[settings.appearance]\ntheme = \"plain\"\nmode = \"dark\"",
    )
  let has_theme = fn(page) {
    string.contains(page, "/themes/plain/theme.css")
    && string.contains(page, "data-mode=\"dark\"")
  }
  assert has_theme(simulate.read_body(handle(get("/setup"), ctx)))
  let session = support.sign_up(ctx)
  use path <- list.each(["/", "/saved", "/settings", "/status"])
  assert has_theme(
    handle(get(path) |> as_owner(session), ctx) |> simulate.read_body,
  )
}

pub fn a_browser_keeps_its_own_mode_test() {
  let ctx = support.context("theme-mode", "")
  let session = support.sign_up(ctx)
  let switched = handle(post("/?mode=dark", []) |> as_owner(session), ctx)
  assert switched.status == 303
  assert location(switched) == Ok("/")
  let assert Ok(cookie) = response.get_header(switched, "set-cookie")
  assert string.starts_with(cookie, "gazeta_mode=dark;")

  let with_cookie = fn(value) {
    get("/")
    |> as_owner(session)
    |> simulate.header("cookie", session <> "; gazeta_mode=" <> value)
    |> handle(ctx)
    |> simulate.read_body
  }
  assert string.contains(with_cookie("dark"), "data-mode=\"dark\"")
  assert string.contains(with_cookie("\"><script>"), "data-mode=\"system\"")

  // Never to another site.
  let away = handle(post("//evil.example/?mode=dark", []), ctx)
  assert location(away) == Ok("/evil.example")

  // Choosing in the settings starts over.
  let saved =
    handle(
      post("/settings/appearance", [#("theme", "plain"), #("mode", "light")])
        |> as_owner(session),
      ctx,
    )
  let assert Ok(cookie) = response.get_header(saved, "set-cookie")
  assert string.starts_with(cookie, "gazeta_mode=;")
  assert string.contains(with_cookie(""), "/themes/plain/theme.css")
}

pub fn a_theme_can_be_seen_before_it_is_chosen_test() {
  let ctx = support.context("theme-preview", "")
  let session = support.sign_up(ctx)
  let see = fn(path) { handle(get(path) |> as_owner(session), ctx) }
  let page = simulate.read_body(see("/settings/appearance/plain"))
  assert string.contains(page, "/themes/plain/theme.css")
  assert string.contains(page, "Use this theme")
  assert string.contains(simulate.read_body(see("/")), "/themes/gazette/")
  assert see("/settings/appearance/nope").status == 404
  let chosen =
    post("/settings/appearance", [#("theme", "plain")])
    |> as_owner(session)
    |> handle(ctx)
  assert chosen.status == 303
  assert string.contains(simulate.read_body(see("/")), "/themes/plain/")
}
