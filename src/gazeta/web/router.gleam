import gazeta/db
import gazeta/image
import gazeta/web.{type Context}
import gazeta/web/account_page
import gazeta/web/api
import gazeta/web/article_page
import gazeta/web/edition_page
import gazeta/web/feeds_page
import gazeta/web/sections_page
import gazeta/web/settings_page
import gazeta/web/status_page
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/http
import gleam/time/calendar
import sqlight.{type Connection}
import wisp.{type Request, type Response}

pub fn handle_request(req: Request, ctx: Context) -> Response {
  use req <- web.middleware(req, ctx)
  use <- web.switch_mode(req, ctx)
  case wisp.path_segments(req) {
    ["health"] -> wisp.ok() |> wisp.string_body("ok")
    ["health", "ready"] -> ready(ctx)
    path -> {
      use conn, config <- web.with_config(req, ctx)
      case path {
        ["api", ..path] -> api.handle(req, ctx, conn, config, path)
        ["setup"] -> account_page.setup(req, ctx, conn, config)
        ["login"] -> account_page.login(req, ctx, conn, config)
        _ -> {
          use <- web.require_owner(req, ctx, conn)
          case path {
            [] -> edition_page.latest(conn, config)
            ["publish"] -> edition_page.publish(req, ctx)
            ["status"] -> status_page.show(req, conn, config)
            ["logout"] -> account_page.logout(req, ctx, conn)
            ["images", hash] -> show_image(req, conn, hash)
            ["settings"] -> settings_page.index(req, ctx, conn, config)
            ["saved"] -> article_page.saved(conn, config)
            ["articles", id] -> article_page.show(req, conn, config, id)
            ["articles", id, action] ->
              article_page.act(req, ctx, conn, config, id, action)
            ["feeds"] -> feeds_page.index(req, conn, config)
            ["sync"] -> status_page.sync(req, ctx)

            ["settings", "api-key"] ->
              settings_page.new_api_key(req, ctx, conn, config)
            ["settings", "panels"] ->
              settings_page.add_panel(req, ctx, conn, config)
            ["settings", "panels", id] ->
              settings_page.panel(req, conn, config, id)
            ["settings", "panels", id, "test"] ->
              settings_page.test_panel(req, ctx, config, id)
            ["settings", "panels", id, "remove"] ->
              settings_page.remove_panel(req, conn, id)
            ["settings", ..path] ->
              sections_page.handle(req, ctx, conn, config, path)
            [date, "finish"] ->
              case calendar.parse_rfc3339_full_date(date) {
                Ok(date) -> edition_page.finish(req, conn, date)
                Error(Nil) -> wisp.not_found()
              }
            [date] ->
              case calendar.parse_rfc3339_full_date(date) {
                Ok(date) -> edition_page.day(conn, config, date)
                Error(Nil) -> wisp.not_found()
              }
            _ -> wisp.not_found()
          }
        }
      }
    }
  }
}

fn ready(ctx: Context) -> Response {
  let answer = {
    use conn <- db.with(ctx.database)
    sqlight.query("SELECT 1", on: conn, with: [], expecting: decode.dynamic)
  }
  case answer {
    Ok(_) -> wisp.ok() |> wisp.string_body("ready")
    Error(_) -> wisp.response(503) |> wisp.string_body("no database")
  }
}

/// Named by its content, so a browser may keep it for good.
fn show_image(req: Request, conn: Connection, hash: String) -> Response {
  use <- wisp.require_method(req, http.Get)
  use found <- web.try_db(image.find(conn, hash))
  case found {
    [#(mime, bytes), ..] ->
      wisp.ok()
      |> wisp.set_header("content-type", mime)
      |> wisp.set_header(
        "cache-control",
        "private, max-age=31536000, immutable",
      )
      |> wisp.set_body(wisp.Bytes(bytes_tree.from_bit_array(bytes)))
    [] -> wisp.not_found()
  }
}
