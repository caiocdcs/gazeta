//// Counts recent attempts per key in memory, so nobody can guess passwords
//// at full speed. Nothing is written to disk and old entries are forgotten.

import gazeta/clock
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Name, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result

pub type Limit {
  Limit(max: Int, window_ms: Int)
}

pub type Message {
  /// Answers `Ok(Nil)` within the limit, else `Error(ms)`: how long until
  /// the oldest attempt leaves the window.
  Check(key: String, reply: Subject(Result(Nil, Int)))
}

type State {
  State(limit: Limit, hits: Dict(String, List(Int)))
}

/// Past this many keys, a hit also drops every key with no recent hits.
const prune_above = 10_000

pub fn start(
  limit: Limit,
  name: Option(Name(Message)),
) -> Result(actor.Started(Subject(Message)), actor.StartError) {
  let builder =
    actor.new(State(limit:, hits: dict.new()))
    |> actor.on_message(handle)
  case name {
    Some(name) -> actor.named(builder, name)
    None -> builder
  }
  |> actor.start
}

/// Records an attempt for `key` and says whether it is within the limit.
pub fn allow(limiter: Subject(Message), key: String) -> Bool {
  check(limiter, key) == Ok(Nil)
}

/// Like `allow`, but when over the limit says how many milliseconds to
/// wait before the next attempt can pass.
pub fn check(limiter: Subject(Message), key: String) -> Result(Nil, Int) {
  actor.call(limiter, waiting: 1000, sending: Check(key, _))
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  let Check(key:, reply:) = message
  let now = clock.monotonic_ms()
  let since = now - state.limit.window_ms
  let recent =
    dict.get(state.hits, key)
    |> result.unwrap([])
    |> list.filter(fn(at) { at > since })
  let allowed = list.length(recent) < state.limit.max
  let recent = case allowed {
    True -> [now, ..recent]
    False -> recent
  }
  process.send(reply, case allowed {
    True -> Ok(Nil)
    // Attempts are newest first: the last one leaves the window first.
    False ->
      case list.last(recent) {
        Ok(oldest) -> Error(oldest + state.limit.window_ms - now)
        Error(Nil) -> Error(state.limit.window_ms)
      }
  })
  let hits = dict.insert(state.hits, key, recent)
  let hits = case dict.size(hits) > prune_above {
    True ->
      dict.filter(hits, fn(_, times) { list.any(times, fn(at) { at > since }) })
    False -> hits
  }
  actor.continue(State(..state, hits:))
}
