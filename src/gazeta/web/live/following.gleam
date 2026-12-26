//// Effects the components share.

import gazeta/activity.{type Activity}
import gazeta/config.{type Config}
import gazeta/db
import gazeta/web.{type Context}
import gleam/erlang/process
import gleam/result
import lustre/effect.{type Effect}
import lustre/server_component
import sqlight.{type Connection}
import wisp

/// Gives what the press is doing, now and whenever it changes.
pub fn activity(
  ctx: Context,
  message: fn(Activity) -> message,
) -> Effect(message) {
  use _dispatch, self <- server_component.select
  activity.follow(ctx.activity, self)
  process.new_selector() |> process.select_map(self, message)
}

/// Reads from the database. When that fails the page stays as it was.
pub fn read(
  ctx: Context,
  read: fn(Connection, Config) -> Result(a, sqlight.Error),
  message: fn(a) -> message,
) -> Effect(message) {
  use dispatch <- effect.from
  let found = {
    use conn <- db.with(ctx.database)
    use config <- result.try(config.current(ctx.boot, conn))
    read(conn, config)
  }
  case found {
    Ok(found) -> dispatch(message(found))
    Error(error) -> wisp.log_error("database: " <> error.message)
  }
}
