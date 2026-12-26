//// The API for other programs: push a panel, read an edition's headlines.
//// Every request needs `Authorization: Bearer <api key>`.

import gazeta/clock
import gazeta/config.{type Config}
import gazeta/edition
import gazeta/panel.{type Panel, Item, Link, Panel}
import gazeta/web.{type Context}
import gleam/bool
import gleam/crypto
import gleam/http
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/time/calendar.{type Date}
import sqlight.{type Connection}
import wisp.{type Request, type Response}

pub fn handle(
  req: Request,
  ctx: Context,
  conn: Connection,
  config: Config,
  path: List(String),
) -> Response {
  use <- require_key(req, config)
  case path, req.method {
    ["panels", id], http.Put -> push(req, conn, config, id)
    ["editions", date], http.Get -> headlines(ctx, conn, config, date)
    ["panels", _], _ -> wisp.method_not_allowed([http.Put])
    ["editions", _], _ -> wisp.method_not_allowed([http.Get])
    _, _ -> error("there is nothing here", 404)
  }
}

/// PUT /api/panels/<id>?date=YYYY-MM-DD, today without a date. Sending it
/// again replaces it.
fn push(
  req: Request,
  conn: Connection,
  config: Config,
  id: String,
) -> Response {
  use <- bool.lazy_guard(!panel.valid_id(id), fn() {
    error("the id uses only a-z, 0-9, - and _, 40 at most", 422)
  })
  let date = case list.key_find(wisp.get_query(req), "date") {
    Ok(date) -> calendar.parse_rfc3339_full_date(date)
    Error(Nil) -> Ok(today(config))
  }
  use body <- wisp.require_string_body(req)
  case date, panel.from_json(body) {
    Error(Nil), _ -> error("date: must be YYYY-MM-DD", 422)
    _, Error(reason) -> error(reason, 422)
    Ok(date), Ok(panel) -> {
      use Nil <- web.try_db(edition.save(conn, date, id, Ok(panel)))
      wisp.no_content()
    }
  }
}

/// GET /api/editions/<YYYY-MM-DD|today|latest>
fn headlines(
  ctx: Context,
  conn: Connection,
  config: Config,
  date: String,
) -> Response {
  use date <- web.try_db(case date {
    "latest" -> edition.latest(conn)
    "today" -> Ok(Some(today(config)))
    _ -> Ok(calendar.parse_rfc3339_full_date(date) |> option.from_result)
  })
  case date {
    None -> error("there is no such edition", 404)
    Some(date) -> {
      use published <- web.try_db(edition.is_published(conn, date))
      use <- bool.lazy_guard(!published, fn() {
        error("there is no such edition", 404)
      })
      use entries <- web.try_db(edition.entries(conn, date))
      let day = calendar.to_rfc3339_full_date(date)
      json.object([
        #("date", json.string(day)),
        #("url", json.string(ctx.boot.public_url <> "/" <> day)),
        #(
          "panels",
          json.array(edition.arrange(entries, config, date), fn(placed) {
            json.object([
              #("id", json.string(placed.id)),
              #(
                "panel",
                panel.to_json(absolute(placed.panel, ctx.boot.public_url)),
              ),
            ])
          }),
        ),
      ])
      |> json.to_string
      |> wisp.json_response(200)
    }
  }
}

/// Our own addresses, made to work from elsewhere.
fn absolute(panel: Panel, public_url: String) -> Panel {
  let complete = fn(url) {
    case url {
      "/" <> _ -> public_url <> url
      _ -> url
    }
  }
  let items =
    list.map(panel.items, fn(item) {
      Item(
        ..item,
        url: option.map(item.url, complete),
        image: option.map(item.image, complete),
        links: list.map(item.links, fn(link) {
          Link(..link, url: complete(link.url))
        }),
      )
    })
  Panel(..panel, items:)
}

fn today(config: Config) -> Date {
  clock.now(config.general.timezone).date
}

fn require_key(
  req: Request,
  config: Config,
  next: fn() -> Response,
) -> Response {
  let given = request.get_header(req, "authorization")
  let right = case config.general.api_key, given {
    Some(expected), Ok("Bearer " <> given) ->
      crypto.secure_compare(<<given:utf8>>, <<expected:utf8>>)
    _, _ -> False
  }
  use <- bool.lazy_guard(right, next)
  error("the API key is missing or wrong", 401)
}

fn error(message: String, status: Int) -> Response {
  json.object([#("error", json.string(message))])
  |> json.to_string
  |> wisp.json_response(status)
}
