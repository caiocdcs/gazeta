//// HTTP requests to addresses that come from the settings. Errors never
//// contain the address: it can hold a key.

import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/httpc
import gleam/int
import gleam/list
import gleam/result
import gleam/uri

const timeout_ms = 30_000

pub const user_agent = "gazeta (self-hosted daily newspaper)"

/// The body of `url`, with `query` added to any query it already has.
pub fn get(
  url: String,
  query query: List(#(String, String)),
  headers headers: List(#(String, String)),
) -> Result(String, String) {
  get_any(url, query:, headers:) |> result.try(body)
}

/// Like `get`, but gives whatever is answered.
pub fn get_any(
  url: String,
  query query: List(#(String, String)),
  headers headers: List(#(String, String)),
) -> Result(Response(String), String) {
  use req <- result.try(request(url))
  let present = request.get_query(req) |> result.unwrap([])
  case query {
    [] -> req
    _ -> request.set_query(req, list.append(present, query))
  }
  |> send(headers, timeout_ms)
}

/// Sends a form and gives whatever is answered.
pub fn post(
  url: String,
  form form: List(#(String, String)),
  headers headers: List(#(String, String)),
) -> Result(Response(String), String) {
  use req <- result.try(request(url))
  req
  |> request.set_method(http.Post)
  |> request.set_body(uri.query_to_string(form))
  |> send(
    [#("content-type", "application/x-www-form-urlencoded"), ..headers],
    timeout_ms,
  )
}

/// Sends JSON and gives whatever is answered.
pub fn post_json(
  url: String,
  body body: String,
  headers headers: List(#(String, String)),
  timeout_ms timeout_ms: Int,
) -> Result(Response(String), String) {
  use req <- result.try(request(url))
  req
  |> request.set_method(http.Post)
  |> request.set_body(body)
  |> send([#("content-type", "application/json"), ..headers], timeout_ms)
}

/// The body of an answer that went well.
pub fn body(res: Response(String)) -> Result(String, String) {
  case res.status {
    200 -> Ok(res.body)
    status -> Error("the server answered HTTP " <> int.to_string(status))
  }
}

fn request(url: String) -> Result(Request(String), String) {
  request.to(url) |> result.replace_error("the address is not valid")
}

fn send(
  req: Request(String),
  headers: List(#(String, String)),
  timeout_ms: Int,
) -> Result(Response(String), String) {
  let req =
    list.fold([#("user-agent", user_agent), ..headers], req, fn(req, header) {
      request.set_header(req, header.0, header.1)
    })
  httpc.configure()
  |> httpc.timeout(timeout_ms)
  // A header with a token must not follow a redirect to another host.
  |> httpc.follow_redirects(headers == [])
  |> httpc.dispatch(req)
  |> result.map_error(describe)
}

fn describe(error: httpc.HttpError) -> String {
  case error {
    httpc.ResponseTimeout -> "no answer in time"
    httpc.FailedToConnect(..) -> "can't connect"
    httpc.InvalidUtf8Response -> "the answer is not text"
  }
}
