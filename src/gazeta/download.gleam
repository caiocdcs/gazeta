//// Downloads pages whose address came from a feed, which anyone can write.
//// They must not make this server fetch things from its own network, so
//// every address is resolved and checked first, on redirects too, and the
//// connection goes to the address that was checked.

import gazeta/fetch
import gleam/bool
import gleam/http/response.{type Response, Response}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri.{type Uri, Uri}

pub type Address =
  #(Int, Int, Int, Int)

const max_redirects = 5

const max_bytes = 5_000_000

const timeout_ms = 20_000

/// The bytes of a web page.
pub fn page(
  url: String,
  allow_private allow_private: Bool,
) -> Result(BitArray, String) {
  use parsed <- result.try(
    uri.parse(url) |> result.replace_error("the address is not valid"),
  )
  follow(parsed, allow_private, max_redirects)
}

fn follow(
  url: Uri,
  allow_private: Bool,
  redirects: Int,
) -> Result(BitArray, String) {
  use res <- result.try(get(url, allow_private))
  let header = fn(name) { response.get_header(res, name) |> result.unwrap("") }
  case res.status {
    200 -> {
      let kind = string.lowercase(header("content-type"))
      case string.contains(kind, "html") {
        True -> Ok(res.body)
        False -> Error("it is not a web page")
      }
    }
    301 | 302 | 303 | 307 | 308 -> {
      use <- bool.guard(redirects == 0, Error("it redirects too often"))
      use next <- result.try(
        uri.parse(header("location"))
        |> result.try(uri.merge(url, _))
        |> result.replace_error("it redirects to nowhere"),
      )
      follow(next, allow_private, redirects - 1)
    }
    status -> Error("the site answered HTTP " <> int.to_string(status))
  }
}

fn get(url: Uri, allow_private: Bool) -> Result(Response(BitArray), String) {
  use host <- result.try(case url.scheme, url.host {
    Some("http"), Some(host) | Some("https"), Some(host) if host != "" ->
      Ok(host)
    _, _ -> Error("the address is not valid")
  })
  // Only IPv4: every site a feed links to has it, and it is easier to check.
  use addresses <- result.try(
    resolve(host) |> result.replace_error("the site can't be found"),
  )
  use address <- result.try(
    list.first(addresses) |> result.replace_error("the site can't be found"),
  )
  let allowed = is_public(address) && has_web_port(url)
  use <- bool.guard(
    !allowed && !allow_private,
    Error("the address is not a public one"),
  )
  let #(a, b, c, d) = address
  let direct =
    Uri(
      ..url,
      userinfo: None,
      host: Some(list.map([a, b, c, d], int.to_string) |> string.join(".")),
      path: case url.path {
        "" -> "/"
        path -> path
      },
      fragment: None,
    )
  let named = case url.port {
    Some(port) -> host <> ":" <> int.to_string(port)
    None -> host
  }
  download(
    uri.to_string(direct),
    host,
    [
      #("host", named),
      #("user-agent", fetch.user_agent),
      #("accept", "text/html"),
    ],
    timeout_ms,
    max_bytes,
  )
  |> result.map(fn(answer) { Response(answer.0, answer.1, answer.2) })
}

fn has_web_port(url: Uri) -> Bool {
  case url.port {
    None | Some(80) | Some(443) -> True
    Some(_) -> False
  }
}

/// Whether an address is on the open internet: not this machine, a private
/// network, or one of the reserved blocks (IANA special-purpose registry).
pub fn is_public(address: Address) -> Bool {
  case address {
    #(0, _, _, _) | #(10, _, _, _) | #(127, _, _, _) -> False
    #(100, b, _, _) if b >= 64 && b < 128 -> False
    #(169, 254, _, _) | #(192, 168, _, _) -> False
    #(172, b, _, _) if b >= 16 && b < 32 -> False
    #(192, 0, 0, _) | #(192, 0, 2, _) | #(192, 88, 99, _) -> False
    #(198, 18, _, _) | #(198, 19, _, _) -> False
    #(198, 51, 100, _) | #(203, 0, 113, _) -> False
    #(a, _, _, _) -> a < 224
  }
}

@external(erlang, "gazeta_ffi", "resolve")
fn resolve(host: String) -> Result(List(Address), Nil)

@external(erlang, "gazeta_ffi", "download")
fn download(
  url: String,
  name: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
  max_bytes: Int,
) -> Result(#(Int, List(#(String, String)), BitArray), String)
