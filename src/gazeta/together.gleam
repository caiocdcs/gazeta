//// Runs several pieces of work at the same time.

import gazeta/clock
import gleam/erlang/process.{type Pid}
import gleam/list
import gleam/result

/// Runs every function in its own process and gives their results in order.
/// One that crashes or takes longer than `timeout_ms` gives an `Error`; the
/// others are not affected. When the caller ends, so does all of it.
pub fn run(work: List(fn() -> a), timeout_ms: Int) -> List(Result(a, String)) {
  let deadline = clock.monotonic_ms() + timeout_ms
  list.map(work, start)
  |> list.map(fn(running) {
    let #(pid, monitor, selector) = running
    let left = case deadline - clock.monotonic_ms() {
      left if left > 0 -> left
      _ -> 0
    }
    let outcome =
      process.selector_receive(selector, left)
      |> result.lazy_unwrap(fn() {
        process.kill(pid)
        Error("took too long")
      })
    // Or its end would arrive later, as a message nobody expects.
    process.demonitor_process(monitor)
    outcome
  })
}

fn start(work: fn() -> a) {
  let done = process.new_subject()
  let caller = process.self()
  let pid =
    process.spawn_unlinked(fn() {
      end_with(caller, process.self())
      process.send(done, work())
    })
  let monitor = process.monitor(pid)
  let selector =
    process.new_selector()
    |> process.select_map(done, Ok)
    |> process.select_specific_monitor(monitor, fn(_) { Error("crashed") })
  #(pid, monitor, selector)
}

/// Kills `worker` when `caller` ends. A link would do that too, but would also
/// take the caller down with a worker that crashes.
fn end_with(caller: Pid, worker: Pid) -> Nil {
  process.spawn_unlinked(fn() {
    let selector =
      process.new_selector()
      |> process.select_specific_monitor(process.monitor(caller), fn(_) {
        process.kill(worker)
      })
      |> process.select_specific_monitor(process.monitor(worker), fn(_) { Nil })
    process.selector_receive_forever(selector)
  })
  Nil
}

/// Like `run`, with at most `at_once` at the same time. The time allowed is
/// for each of them.
pub fn run_some(
  work: List(fn() -> a),
  at_once: Int,
  timeout_ms: Int,
) -> List(Result(a, String)) {
  list.sized_chunk(work, at_once) |> list.flat_map(run(_, timeout_ms))
}
