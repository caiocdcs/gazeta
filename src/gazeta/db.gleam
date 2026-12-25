//// SQLite connection helpers.

import exception
import gleam/dynamic/decode
import gleam/result
import gleam/string
import sqlight.{type Connection}

/// Opens the database with the settings every connection needs: WAL so
/// readers don't block the writer, foreign keys enforced, and a short wait
/// instead of an immediate "database is locked" error.
pub fn connect(path: String) -> Result(Connection, sqlight.Error) {
  use conn <- result.try(sqlight.open(path))
  let pragmas =
    "PRAGMA journal_mode = WAL;
     PRAGMA foreign_keys = ON;
     PRAGMA busy_timeout = 5000;"
  case sqlight.exec(pragmas, on: conn) {
    Ok(Nil) -> Ok(conn)
    Error(error) -> {
      let _ = sqlight.close(conn)
      Error(error)
    }
  }
}

/// Runs `body` inside a transaction: commits when it returns `Ok`, rolls
/// back when it returns `Error`. Uses a savepoint, so it nests: inside
/// another transaction it joins that one's snapshot and only undoes its own
/// work on error.
pub fn transaction(
  conn: Connection,
  body: fn() -> Result(a, sqlight.Error),
) -> Result(a, sqlight.Error) {
  use Nil <- result.try(sqlight.exec("SAVEPOINT tx", on: conn))
  finish(conn, body(), "RELEASE tx", "ROLLBACK TO tx; RELEASE tx")
}

/// Like `transaction`, for a body that writes: it takes the write lock
/// at the start (`BEGIN IMMEDIATE`), waiting for it up to the busy
/// timeout. A body that reads before it writes then can't fail because
/// another connection wrote in between, which SQLite refuses at once,
/// without waiting. Inside another transaction it is a savepoint, as
/// `transaction`.
pub fn write_transaction(
  conn: Connection,
  body: fn() -> Result(a, sqlight.Error),
) -> Result(a, sqlight.Error) {
  case sqlight.exec("BEGIN IMMEDIATE", on: conn) {
    Ok(Nil) -> finish(conn, body(), "COMMIT", "ROLLBACK")
    Error(sqlight.SqlightError(sqlight.GenericError, message, _) as error) ->
      case string.contains(message, "within a transaction") {
        True -> transaction(conn, body)
        False -> Error(error)
      }
    Error(error) -> Error(error)
  }
}

/// Ends a transaction with `keep` when its body gave `Ok`; with `undo`
/// when it gave `Error`, or when `keep` itself failed.
fn finish(
  conn: Connection,
  outcome: Result(a, sqlight.Error),
  keep: String,
  undo: String,
) -> Result(a, sqlight.Error) {
  let kept = {
    use value <- result.try(outcome)
    use Nil <- result.map(sqlight.exec(keep, on: conn))
    value
  }
  case kept {
    Ok(value) -> Ok(value)
    Error(error) -> {
      let _ = sqlight.exec(undo, on: conn)
      Error(error)
    }
  }
}

/// Opens a connection for `body` and closes it afterwards.
pub fn with(
  path: String,
  body: fn(Connection) -> Result(a, sqlight.Error),
) -> Result(a, sqlight.Error) {
  use conn <- result.try(connect(path))
  // Also when `body` crashes.
  use <- exception.defer(fn() { sqlight.close(conn) })
  body(conn)
}

/// Runs a statement with parameters, for its effect only.
pub fn run(
  conn: Connection,
  sql: String,
  arguments: List(sqlight.Value),
) -> Result(Nil, sqlight.Error) {
  sqlight.query(sql, on: conn, with: arguments, expecting: decode.success(Nil))
  |> result.replace(Nil)
}
