//// Stands in for every outside service, for the demo and the tests. Its feed
//// reader remembers what is marked, so both directions can be tested.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/set.{type Set}
import gleam/string
import gleam/time/timestamp
import gleam/uri
import mist

pub const forecast =
  "{\"daily\":{\"time\":[\"2026-12-24\"],\"weather_code\":[61],\"temperature_2m_max\":[14.6],\"temperature_2m_min\":[8.2],\"precipitation_probability_max\":[80]}}"

pub const panel =
  "{\"title\":\"From another program\",\"display\":\"table\",\"items\":[{\"title\":\"Disk\",\"text\":\"tank\",\"value\":\"61%\"},{\"title\":\"Backups\",\"text\":\"last night\",\"value\":\"ok\"}]}"

/// Starts on `port`; 0 picks a free one. Gives the port in use.
pub fn start(port: Int) -> Int {
  let started = process.new_subject()
  let assert Ok(marks) =
    actor.new(set.from_list([#("starred", "1003")]))
    |> actor.on_message(remember)
    |> actor.start
  let assert Ok(_) =
    mist.new(handle(_, marks.data))
    |> mist.bind("127.0.0.1")
    |> mist.port(port)
    |> mist.after_start(fn(port, _, _) { process.send(started, port) })
    |> mist.start
  let assert Ok(port) = process.receive(started, 5000)
  port
}

fn handle(req: request.Request(mist.Connection), marks: Subject(Message)) {
  case request.path_segments(req) {
    ["greader", ..path] -> reader(req, path, marks)
    ["forecast"] -> answer(200, forecast)
    ["panel"] -> answer(200, panel)
    ["private"] ->
      case request.get_header(req, "authorization") |> result.unwrap("") {
        "Bearer right" -> answer(200, panel)
        _ -> answer(401, "")
      }
    ["not-a-panel"] -> answer(200, "<html>")
    ["slow"] -> {
      process.sleep(2000)
      answer(200, panel)
    }
    _ -> answer(404, "")
  }
}

fn answer(status: Int, body: String) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}

// --- The feed reader --------------------------------------------------------

type Marks =
  Set(#(String, String))

type Message {
  Change(ids: List(String), mark: String, value: Bool)
  Get(reply: Subject(Marks))
}

fn remember(marks: Marks, message: Message) -> actor.Next(Marks, Message) {
  case message {
    Change(ids:, mark:, value:) ->
      list.fold(ids, marks, fn(marks, id) {
        case value {
          True -> set.insert(marks, #(mark, id))
          False -> set.delete(marks, #(mark, id))
        }
      })
      |> actor.continue
    Get(reply:) -> {
      process.send(reply, marks)
      actor.continue(marks)
    }
  }
}

type Post {
  Post(id: Int, feed: Int, hours: Int, title: String, content: String)
}

const feeds = [
  #(1, "A small garden", Some("Blogs")),
  #(2, "Notes on tools & such", Some("Blogs")),
  #(3, "The Daily Wire Service", Some("World")),
  #(4, "City Weather", None),
]

fn posts() -> List(Post) {
  let long =
    "<p>The frost came early this year, and with it the question every gardener puts off: what is worth saving? I went out with a lantern and a stack of old sheets.</p><p>By morning the <em>brassicas</em> had shrugged it off. The basil had not.</p><h2>What I would do again</h2><ul><li>Water the evening before</li><li>Cover before sunset</li></ul><blockquote>Cold does not kill plants, dry cold does.</blockquote><p>More in <a href=\"/cold-frames\">last year's notes</a>.</p><script>alert(1)</script>"
  let busy =
    list.map([5, 6, 7, 8, 9, 10], fn(n) {
      Post(1000 + n, 3, n, "Wire report number " <> int.to_string(n), "")
    })
  [
    Post(1001, 1, 2, "Saving what the frost leaves", long),
    Post(
      1002,
      2,
      4,
      "A smaller editor ＆ a quieter day",
      "<p>I removed eleven plugins and nothing broke.</p>",
    ),
    Post(1003, 1, 24 * 40, "The compost essay", "<p>An old favourite.</p>"),
    Post(1004, 4, 1, "Tomorrow: rain", "Rain from noon."),
    Post(1011, 4, 13, "Today: clouds", "Clouds."),
    ..busy
  ]
}

fn reader(
  req: request.Request(mist.Connection),
  path: List(String),
  marks: Subject(Message),
) {
  let form = case mist.read_body(req, 1_000_000) {
    Ok(req) ->
      bit_array.to_string(req.body)
      |> result.try(uri.parse_query)
      |> result.unwrap([])
    Error(_) -> []
  }
  let query = request.get_query(req) |> result.unwrap([])
  let signed_in =
    request.get_header(req, "authorization") == Ok("GoogleLogin auth=demo/1")
  let now = timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time()).0
  let received = fn(post: Post) { now - post.hours * 3600 }
  let has = fn(marks, mark, post: Post) {
    set.contains(marks, #(mark, int.to_string(post.id)))
  }
  case path, signed_in {
    ["accounts", "ClientLogin"], _ ->
      case list.key_find(form, "Email"), list.key_find(form, "Passwd") {
        Ok("demo"), Ok("demo") -> answer(200, "SID=x\nAuth=demo/1\n")
        _, _ -> answer(401, "Unauthorized!")
      }
    _, False -> answer(401, "")
    ["reader", "api", "0", "token"], _ -> answer(200, "token-1\n")
    ["reader", "api", "0", "subscription", "list"], _ ->
      json.object([
        #(
          "subscriptions",
          json.array(feeds, fn(feed) {
            json.object([
              #("id", json.string("feed/" <> int.to_string(feed.0))),
              #("title", json.string(feed.1)),
              #("categories", json.array(labels(feed.2), label)),
            ])
          }),
        ),
      ])
      |> json_answer
    ["reader", "api", "0", "stream", "items", "ids"], _ -> {
      let marks = process.call(marks, 1000, Get)
      let since =
        list.key_find(query, "ot") |> result.try(int.parse) |> result.unwrap(0)
      let only_starred =
        list.key_find(query, "s") == Ok("user/-/state/com.google/starred")
      let only_unread = list.key_find(query, "xt") |> result.is_ok
      let found =
        list.filter(posts(), fn(post) {
          received(post) >= since
          && { !only_starred || has(marks, "starred", post) }
          && { !only_unread || !has(marks, "read", post) }
        })
      // Pages of four, to exercise continuation.
      let from =
        list.key_find(query, "c") |> result.try(int.parse) |> result.unwrap(0)
      let page = list.drop(found, from) |> list.take(4)
      let ref = fn(post: Post) {
        json.object([#("id", json.string(int.to_string(post.id)))])
      }
      json.object([
        #("itemRefs", json.array(page, ref)),
        ..case list.length(found) > from + 4 {
          True -> [#("continuation", json.string(int.to_string(from + 4)))]
          False -> []
        }
      ])
      |> json_answer
    }
    ["reader", "api", "0", "stream", "items", "contents"], _ -> {
      let marks = process.call(marks, 1000, Get)
      let ids = form_ids(form)
      json.object([
        #(
          "items",
          list.filter(posts(), fn(post) {
            list.contains(ids, int.to_string(post.id))
          })
            |> json.array(fn(post) {
              let time = received(post)
              let tags =
                list.filter(["read", "starred"], has(marks, _, post))
                |> list.map(string.append("user/-/state/com.google/", _))
              json.object([
                #(
                  "id",
                  json.string(
                    "tag:google.com,2005:reader/item/"
                    <> string.pad_start(int.to_base16(post.id), 16, "0"),
                  ),
                ),
                #("title", json.string(post.title)),
                #("published", json.int(time)),
                #("crawlTimeMsec", json.string(int.to_string(time * 1000))),
                #("categories", json.array(tags, json.string)),
                #(
                  "origin",
                  json.object([
                    #(
                      "streamId",
                      json.string("feed/" <> int.to_string(post.feed)),
                    ),
                  ]),
                ),
                #(
                  "canonical",
                  json.array([post.id], fn(id) {
                    json.object([
                      #(
                        "href",
                        json.string(
                          "https://example.com/posts/" <> int.to_string(id),
                        ),
                      ),
                    ])
                  }),
                ),
                #(
                  "summary",
                  json.object([#("content", json.string(post.content))]),
                ),
              ])
            }),
        ),
      ])
      |> json_answer
    }
    ["reader", "api", "0", "edit-tag"], _ ->
      case list.key_find(form, "T") {
        Ok("token-1") -> {
          list.each(form, fn(entry) {
            let value = entry.0 == "a"
            case entry {
              #("a", "user/-/state/com.google/" <> mark)
              | #("r", "user/-/state/com.google/" <> mark) ->
                process.send(marks, Change(form_ids(form), mark, value))
              _ -> Nil
            }
          })
          answer(200, "OK")
        }
        _ -> answer(401, "")
      }
    _, _ -> answer(404, "")
  }
}

fn form_ids(form: List(#(String, String))) -> List(String) {
  list.filter_map(form, fn(entry) {
    case entry {
      #("i", "tag:google.com,2005:reader/item/" <> hex) ->
        int.base_parse(hex, 16) |> result.map(int.to_string)
      _ -> Error(Nil)
    }
  })
}

fn labels(category: Option(String)) -> List(String) {
  case category {
    Some(category) -> [category]
    None -> []
  }
}

fn label(name: String) -> json.Json {
  json.object([#("label", json.string(name))])
}

fn json_answer(body: json.Json) {
  answer(200, json.to_string(body))
}
