//// The Google Reader API, which FreshRSS, Miniflux and others speak. Only
//// the calls they share: list ids, fetch items by id, change marks.

import gazeta/fetch
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string

pub type Account {
  Account(
    /// Up to and including `greader.php`, or the server's own path.
    url: String,
    user: String,
    password: String,
  )
}

pub opaque type Session {
  Session(url: String, headers: List(#(String, String)))
}

pub type Subscription {
  Subscription(
    id: String,
    title: String,
    category: Option(String),
    site_url: Option(String),
  )
}

pub type Item {
  Item(
    /// A decimal number, as text.
    id: String,
    feed_id: String,
    title: String,
    url: Option(String),
    author: Option(String),
    content: String,
    /// Unix seconds.
    published: Int,
    /// When the server got it.
    received: Int,
    read: Bool,
    starred: Bool,
  )
}

pub type Stream {
  All
  Unread
  Starred
}

pub type Mark {
  Read
  Star
}

const read_tag = "user/-/state/com.google/read"

const starred_tag = "user/-/state/com.google/starred"

const id_prefix = "tag:google.com,2005:reader/item/"

pub fn sign_in(account: Account) -> Result(Session, String) {
  use res <- result.try(
    fetch.post(
      account.url <> "/accounts/ClientLogin",
      form: [#("Email", account.user), #("Passwd", account.password)],
      headers: [],
    ),
  )
  use <- bool.guard(
    res.status == 401 || res.status == 403,
    Error("the reader refused the user or password"),
  )
  use body <- result.try(fetch.body(res))
  string.split(body, "\n")
  |> list.find_map(fn(line) {
    case line {
      "Auth=" <> token -> Ok(string.trim(token))
      _ -> Error(Nil)
    }
  })
  |> result.map(fn(token) {
    Session(account.url, [#("authorization", "GoogleLogin auth=" <> token)])
  })
  |> result.replace_error("this is not a Google Reader API address")
}

pub fn subscriptions(session: Session) -> Result(List(Subscription), String) {
  let category = {
    use label <- decode.field("label", decode.string)
    decode.success(label)
  }
  let subscription = {
    use id <- decode.field("id", decode.string)
    use title <- decode.field("title", decode.string)
    use categories <- decode.optional_field(
      "categories",
      [],
      decode.list(category),
    )
    use site_url <- optional("htmlUrl")
    decode.success(Subscription(
      id:,
      title: plain(title),
      category: list.first(categories) |> option.from_result,
      site_url:,
    ))
  }
  get(
    session,
    "/subscription/list",
    [],
    decode.at(["subscriptions"], decode.list(subscription)),
  )
}

const page_size = 1000

/// Far more than a month of news; past it something is wrong.
const max_pages = 50

/// Ids in a stream, of what the server got since then when given.
pub fn ids(
  session: Session,
  stream: Stream,
  since since: Option(Int),
) -> Result(List(String), String) {
  ids_between(session, stream, since:, until: None)
}

/// Not every server knows about `until`.
pub fn ids_between(
  session: Session,
  stream: Stream,
  since since: Option(Int),
  until until: Option(Int),
) -> Result(List(String), String) {
  let query = case stream {
    All -> [#("s", "user/-/state/com.google/reading-list")]
    Unread -> [
      #("s", "user/-/state/com.google/reading-list"),
      #("xt", read_tag),
    ]
    Starred -> [#("s", starred_tag)]
  }
  let query = case since {
    option.Some(time) -> [#("ot", int.to_string(time)), ..query]
    None -> query
  }
  let query = case until {
    option.Some(time) -> [#("nt", int.to_string(time)), ..query]
    None -> query
  }
  ids_loop(session, [#("n", int.to_string(page_size)), ..query], None, [], 1)
}

fn ids_loop(
  session: Session,
  query: List(#(String, String)),
  continuation: Option(String),
  found: List(List(String)),
  page: Int,
) -> Result(List(String), String) {
  use <- bool.guard(page > max_pages, Error("the reader never stops answering"))
  let page_query = case continuation {
    option.Some(continuation) -> [#("c", continuation), ..query]
    None -> query
  }
  let answer = {
    use refs <- decode.optional_field(
      "itemRefs",
      [],
      decode.list(decode.at(["id"], decode.string)),
    )
    use continuation <- optional("continuation")
    decode.success(#(refs, continuation))
  }
  use #(refs, next) <- result.try(get(
    session,
    "/stream/items/ids",
    page_query,
    answer,
  ))
  let found = [refs, ..found]
  case next, refs {
    option.Some(_), [_, ..] -> ids_loop(session, query, next, found, page + 1)
    _, _ -> Ok(list.flatten(list.reverse(found)))
  }
}

/// Fetch these a few dozen at a time.
pub fn items(
  session: Session,
  ids: List(String),
) -> Result(List(Item), String) {
  use res <- result.try(fetch.post(
    session.url <> "/reader/api/0/stream/items/contents?output=json",
    form: list.map(ids, fn(id) { #("i", long_id(id)) }),
    headers: session.headers,
  ))
  use body <- result.try(fetch.body(res))
  parse(body, decode.at(["items"], decode.list(item_decoder())))
}

/// Sets or removes one mark on some items.
pub fn edit(
  session: Session,
  ids: List(String),
  mark: Mark,
  value: Bool,
) -> Result(Nil, String) {
  use token <- result.try(fetch.get(
    session.url <> "/reader/api/0/token",
    query: [],
    headers: session.headers,
  ))
  let action = case value {
    True -> "a"
    False -> "r"
  }
  let tag = case mark {
    Read -> read_tag
    Star -> starred_tag
  }
  use res <- result.try(fetch.post(
    session.url <> "/reader/api/0/edit-tag",
    form: [
      #("T", string.trim(token)),
      #(action, tag),
      ..list.map(ids, fn(id) { #("i", long_id(id)) })
    ],
    headers: session.headers,
  ))
  fetch.body(res) |> result.replace(Nil)
}

fn get(
  session: Session,
  path: String,
  query: List(#(String, String)),
  decoder: Decoder(a),
) -> Result(a, String) {
  fetch.get(
    session.url <> "/reader/api/0" <> path,
    query: [#("output", "json"), ..query],
    headers: session.headers,
  )
  |> result.try(parse(_, decoder))
}

fn parse(body: String, decoder: Decoder(a)) -> Result(a, String) {
  json.parse(body, decoder)
  |> result.replace_error("the reader's answer could not be read")
}

fn item_decoder() -> Decoder(Item) {
  let href = decode.at(["href"], decode.string)
  let body = decode.optionally_at(["content"], "", decode.string)
  use id <- decode.field("id", id_decoder())
  use feed_id <- decode.subfield(["origin", "streamId"], decode.string)
  use title <- optional("title")
  use canonical <- decode.optional_field("canonical", [], decode.list(href))
  use alternate <- decode.optional_field("alternate", [], decode.list(href))
  use author <- optional("author")
  use content <- decode.optional_field("content", "", body)
  use summary <- decode.optional_field("summary", "", body)
  use published <- decode.optional_field("published", 0, decode.int)
  use crawled <- decode.optional_field("crawlTimeMsec", "", decode.string)
  use categories <- decode.optional_field(
    "categories",
    [],
    decode.list(decode.string),
  )
  // Some servers name the user instead of "-".
  let has = fn(name) {
    list.any(categories, string.ends_with(_, "/state/com.google/" <> name))
  }
  decode.success(Item(
    id:,
    feed_id:,
    title: option.unwrap(title, "") |> plain,
    url: list.append(canonical, alternate) |> list.first |> option.from_result,
    author: option.map(author, plain),
    content: case content {
      "" -> summary
      _ -> content
    },
    published:,
    received: int.parse(crawled)
      |> result.map(fn(ms) { ms / 1000 })
      |> result.unwrap(published),
    read: has("read"),
    starred: has("starred"),
  ))
}

/// An optional text; `null` and `""` count as missing.
fn optional(key: String, next: fn(Option(String)) -> Decoder(a)) -> Decoder(a) {
  use value <- decode.optional_field(key, None, decode.optional(decode.string))
  next(case value {
    option.Some("") -> None
    _ -> value
  })
}

/// FreshRSS swaps these for lookalikes, to protect careless apps.
fn plain(text: String) -> String {
  text
  |> string.replace("＆", "&")
  |> string.replace("＜", "<")
  |> string.replace("＞", ">")
}

/// Lists give ids as signed decimals, items as 16 hexadecimal digits.
fn id_decoder() -> Decoder(String) {
  use id <- decode.then(decode.string)
  case id {
    "tag:google.com,2005:reader/item/" <> hex ->
      case int.base_parse(hex, 16) {
        Ok(number) if number >= 0x8000000000000000 ->
          decode.success(int.to_string(number - 0x10000000000000000))
        Ok(number) -> decode.success(int.to_string(number))
        Error(Nil) -> decode.failure("", "an item id")
      }
    _ -> decode.success(id)
  }
}

/// Sent in the long form: a server could take 16 decimal digits for
/// hexadecimal.
fn long_id(id: String) -> String {
  case int.parse(id) {
    Ok(number) -> {
      let number = case number < 0 {
        True -> number + 0x10000000000000000
        False -> number
      }
      let hex = int.to_base16(number) |> string.lowercase
      id_prefix <> string.pad_start(hex, to: 16, with: "0")
    }
    Error(Nil) -> id
  }
}
