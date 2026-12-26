import gazeta/together
import gleam/erlang/process
import gleam/list

pub fn results_keep_their_order_test() {
  let work = fn(wait, value) {
    fn() {
      process.sleep(wait)
      value
    }
  }
  assert together.run([work(40, 1), work(0, 2)], 2000) == [Ok(1), Ok(2)]
  assert together.run_some([work(20, 1), work(0, 2), work(0, 3)], 2, 2000)
    == [Ok(1), Ok(2), Ok(3)]
}

pub fn a_crash_stays_alone_test() {
  let crash = fn() {
    process.kill(process.self())
    0
  }
  assert together.run([crash, fn() { 2 }], 2000) == [Error("crashed"), Ok(2)]
}

/// Work that is given up on takes along what it had started itself.
pub fn giving_up_ends_everything_below_test() {
  let started = process.new_subject()
  let inner = fn() {
    process.send(started, process.self())
    process.sleep(5000)
  }
  let outer = fn() { together.run([inner, inner], 5000) }
  assert together.run([outer], 200) == [Error("took too long")]
  let assert Ok(first) = process.receive(started, 0)
  let assert Ok(second) = process.receive(started, 0)
  process.sleep(100)
  assert list.map([first, second], process.is_alive) == [False, False]
}
