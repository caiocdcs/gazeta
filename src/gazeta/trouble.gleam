//// What isn't working at the moment, for the status page and to know what
//// to try again.

import gazeta/db
import gleam/dynamic/decode
import gleam/list
import gleam/result
import gleam/time/calendar.{type Date}
import sqlight.{type Connection}

pub type Trouble {
  Trouble(topic: Topic, day: Date, reason: String, tries: Int)
}

pub type Topic {
  Summaries
  Stories
  /// The push that says the edition is out.
  Announcement
}

fn name(topic: Topic) -> String {
  case topic {
    Summaries -> "summaries"
    Stories -> "stories"
    Announcement -> "announcement"
  }
}

pub fn note(
  conn: Connection,
  topic: Topic,
  day: Date,
  outcome: Result(Nil, String),
) -> Result(Nil, sqlight.Error) {
  case outcome {
    Ok(Nil) ->
      db.run(conn, "DELETE FROM troubles WHERE topic = ?", [
        sqlight.text(name(topic)),
      ])
    Error(reason) ->
      db.run(
        conn,
        "INSERT INTO troubles (topic, day, reason, tries) VALUES (?, ?, ?, 1)
         ON CONFLICT (topic) DO UPDATE SET
           reason = excluded.reason,
           tries = CASE WHEN day = excluded.day THEN tries + 1 ELSE 1 END,
           day = excluded.day",
        [
          sqlight.text(name(topic)),
          sqlight.text(calendar.to_rfc3339_full_date(day)),
          sqlight.text(reason),
        ],
      )
  }
}

pub fn all(conn: Connection) -> Result(List(Trouble), sqlight.Error) {
  let row = {
    use topic <- decode.field(0, decode.string)
    use day <- decode.field(1, decode.string)
    use reason <- decode.field(2, decode.string)
    use tries <- decode.field(3, decode.int)
    decode.success(#(topic, day, reason, tries))
  }
  sqlight.query(
    "SELECT topic, day, reason, tries FROM troubles ORDER BY topic",
    on: conn,
    with: [],
    expecting: row,
  )
  |> result.map(
    list.filter_map(_, fn(row) {
      let #(topic, day, reason, tries) = row
      use topic <- result.try(
        list.find([Summaries, Stories, Announcement], fn(known) {
          name(known) == topic
        }),
      )
      use day <- result.map(calendar.parse_rfc3339_full_date(day))
      Trouble(topic:, day:, reason:, tries:)
    }),
  )
}
