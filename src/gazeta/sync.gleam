//// Keeps feeds, articles and marks the same here and in the reader: sends
//// what was marked here, then takes over what changed there.

import gazeta/article.{type Edit}
import gazeta/clock
import gazeta/db
import gazeta/feed
import gazeta/greader.{type Account, type Session, Read, Star}
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sqlight.{type Connection}

/// How the latest sync went.
pub type Outcome {
  Outcome(succeeded_at: Option(Int), error: Option(String))
}

const day = 86_400

/// How far back new articles are looked for, also on the first sync.
const new_days = 3

/// How far back marks made in the reader are noticed.
const mark_days = 30

const batch = 50

/// Syncs and notes how it went. Network work happens outside transactions,
/// so nobody waits for it.
pub fn run(database: String, account: Account) -> Result(Nil, String) {
  use conn <- try_db_with(database)
  let outcome = exchange(conn, account)
  let noted = case outcome {
    Ok(Nil) ->
      db.run(
        conn,
        "INSERT INTO sync (id, succeeded_at) VALUES (1, ?)
         ON CONFLICT (id) DO UPDATE SET
           succeeded_at = excluded.succeeded_at, error = NULL",
        [sqlight.int(clock.unix_now())],
      )
    Error(reason) ->
      db.run(
        conn,
        "INSERT INTO sync (id, error) VALUES (1, ?)
         ON CONFLICT (id) DO UPDATE SET error = excluded.error",
        [sqlight.text(reason)],
      )
  }
  use Nil <- result.map(noted)
  outcome
}

pub fn latest(conn: Connection) -> Result(Outcome, sqlight.Error) {
  sqlight.query(
    "SELECT succeeded_at, error FROM sync",
    on: conn,
    with: [],
    expecting: {
      use succeeded_at <- decode.field(0, decode.optional(decode.int))
      use error <- decode.field(1, decode.optional(decode.string))
      decode.success(Outcome(succeeded_at:, error:))
    },
  )
  |> result.map(fn(rows) {
    list.first(rows) |> result.unwrap(Outcome(None, None))
  })
}

fn exchange(conn: Connection, account: Account) -> Result(Nil, String) {
  let now = clock.unix_now()
  use session <- result.try(greader.sign_in(account))
  use Nil <- result.try(send_edits(conn, session))

  use subscriptions <- result.try(greader.subscriptions(session))
  use Nil <- result.try(db_text(feed.replace(conn, subscriptions)))

  let since = now - mark_days * day
  use recent <- result.try(greader.ids(
    session,
    greader.All,
    since: Some(now - new_days * day),
  ))
  use unread <- result.try(greader.ids(
    session,
    greader.Unread,
    since: Some(since),
  ))
  use starred <- result.try(greader.ids(session, greader.Starred, since: None))

  use missing <- result.try(
    db_text(article.missing(conn, list.append(recent, starred))),
  )
  use Nil <- result.try(
    list.sized_chunk(missing, batch)
    |> list.try_each(fn(ids) {
      use items <- result.try(greader.items(session, ids))
      db_text(article.save(conn, items))
    }),
  )
  db_text(article.take_marks(conn, unread:, since:, starred:))
}

fn send_edits(conn: Connection, session: Session) -> Result(Nil, String) {
  use edits <- result.try(db_text(article.edits(conn)))
  use #(mark, value) <- list.try_each([
    #(Read, True),
    #(Read, False),
    #(Star, True),
    #(Star, False),
  ])
  let alike =
    list.filter(edits, fn(edit: Edit) {
      edit.mark == mark && edit.value == value
    })
  use edits <- list.try_each(list.sized_chunk(alike, batch))
  let ids = list.map(edits, fn(edit) { edit.id })
  use Nil <- result.try(greader.edit(session, ids, mark, value))
  db_text(article.sent(conn, edits))
}

/// Signs in and counts the feeds, for the settings page.
pub fn check(account: Account) -> Result(String, String) {
  use session <- result.try(greader.sign_in(account))
  use subscriptions <- result.map(greader.subscriptions(session))
  "It works: " <> int.to_string(list.length(subscriptions)) <> " feeds."
}

fn try_db_with(
  database: String,
  body: fn(Connection) -> Result(Result(Nil, String), sqlight.Error),
) -> Result(Nil, String) {
  db_text(db.with(database, body)) |> result.flatten
}

fn db_text(outcome: Result(a, sqlight.Error)) -> Result(a, String) {
  result.map_error(outcome, fn(error) { "database: " <> error.message })
}
