//// Makes the edition when its time comes: checks twice a minute, so an
//// edition missed while the app was down comes out at the next start.

import gazeta/clock
import gazeta/config.{type Boot}
import gazeta/db
import gazeta/edition
import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import sqlight
import wisp

pub type Message {
  Check
}

type State {
  State(boot: Boot, database: String, self: Subject(Message))
}

const first_check_ms = 2000

const interval_ms = 30_000

pub fn start(
  boot: Boot,
  database: String,
) -> Result(actor.Started(Nil), actor.StartError) {
  actor.new_with_initialiser(1000, fn(self) {
    process.send_after(self, first_check_ms, Check)
    Ok(actor.initialised(State(boot:, database:, self:)))
  })
  |> actor.on_message(handle)
  |> actor.start
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  let Check = message
  case check(state) {
    Ok(None) -> Nil
    Ok(Some(Nil)) -> wisp.log_info("edition published")
    Error(error) ->
      wisp.log_error("the edition could not be made: " <> error.message)
  }
  process.send_after(state.self, interval_ms, Check)
  actor.continue(state)
}

fn check(state: State) -> Result(Option(Nil), sqlight.Error) {
  use #(config, now, published) <- result.try({
    use conn <- db.with(state.database)
    use config <- result.try(config.current(state.boot, conn))
    let now = clock.now(config.general.timezone)
    use published <- result.map(edition.is_published(conn, now.date))
    #(config, now, published)
  })
  case edition.is_due(now, config.general.publish_at, published) {
    False -> Ok(None)
    True -> edition.make(state.database, config, now.date) |> result.map(Some)
  }
}
