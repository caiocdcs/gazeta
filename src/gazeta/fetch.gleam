//// HTTP requests to addresses that come from the settings. Errors never
//// contain the address: it can hold a key.

import gleam/http/request
import gleam/httpc
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/uri

const timeout_ms = 30_000

const user_agent = "gazeta (self-hosted daily newspaper)"

/// The body of `url`, with `query` added to any query it already has.
pub fn get(
  url: String,
  query query: List(#(String, String)),
  headers headers: List(#(String, String)),
) -> Result(String, String) {
  use req <- result.try(
    request.to(url) |> result.replace_error("the address is not valid"),
  )
  let present = request.get_query(req) |> result.unwrap([])
  let req = case query {
    [] -> req
    _ -> request.set_query(req, list.append(present, query))
  }
  let req =
    list.fold([#("user-agent", user_agent), ..headers], req, fn(req, header) {
      request.set_header(req, header.0, header.1)
    })
  use res <- result.try(
    httpc.configure()
    |> httpc.timeout(timeout_ms)
    // A header with a token must not follow a redirect to another host.
    |> httpc.follow_redirects(headers == [])
    |> httpc.dispatch(req)
    |> result.map_error(describe),
  )
  case res.status {
    200 -> Ok(res.body)
    status -> Error(host(url) <> " answered HTTP " <> int.to_string(status))
  }
}

fn describe(error: httpc.HttpError) -> String {
  case error {
    httpc.ResponseTimeout -> "no answer in time"
    httpc.FailedToConnect(..) -> "can't connect"
    httpc.InvalidUtf8Response -> "the answer is not text"
  }
}

/// Only the host, which never holds a key.
fn host(url: String) -> String {
  case uri.parse(url) {
    Ok(parsed) ->
      case parsed.host {
        option.Some(host) -> host
        option.None -> "the server"
      }
    Error(Nil) -> "the server"
  }
}
