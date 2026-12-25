//// The feeds of the reader, and how much room each gets in the news.

import gazeta/db
import gazeta/greader.{type Subscription}
import gleam/dynamic/decode
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sqlight.{type Connection}

pub type Feed {
  Feed(
    id: String,
    title: String,
    category: Option(String),
    /// Articles in the last two weeks.
    recent: Int,
    /// Set by hand.
    chosen: Option(Treatment),
    automatic: Treatment,
  )
}

pub type Treatment {
  /// Every article, with an excerpt.
  Featured
  /// One line each.
  Brief
  /// Only the newest article, on one line.
  Latest
  Hidden
}

pub const treatments = [Featured, Brief, Latest, Hidden]

pub fn treatment(feed: Feed) -> Treatment {
  option.unwrap(feed.chosen, feed.automatic)
}

/// How a feed is treated; an error when it isn't subscribed to.
pub fn treatment_of(feeds: List(Feed), id: String) -> Result(Treatment, Nil) {
  list.find(feeds, fn(feed) { feed.id == id }) |> result.map(treatment)
}

/// Feeds that post less than once a day are the ones that get buried, so
/// they come first by default.
pub fn automatic(articles: Int, days: Int) -> Treatment {
  case articles <= days {
    True -> Featured
    False -> Brief
  }
}

pub fn treatment_name(treatment: Treatment) -> String {
  case treatment {
    Featured -> "featured"
    Brief -> "brief"
    Latest -> "latest"
    Hidden -> "hidden"
  }
}

pub fn parse_treatment(name: String) -> Result(Treatment, Nil) {
  list.find(treatments, fn(treatment) { treatment_name(treatment) == name })
}

const day = 86_400

const recent_days = 14

/// Feeds still subscribed to, by category and title.
pub fn all(conn: Connection, now: Int) -> Result(List(Feed), sqlight.Error) {
  let since = now - recent_days * day
  // Right after the first sync there are only a few days to judge by.
  use oldest <- result.try(sqlight.query(
    "SELECT min(received) FROM articles WHERE received >= ?",
    on: conn,
    with: [sqlight.int(since)],
    expecting: decode.at([0], decode.optional(decode.int)),
  ))
  let days = case oldest {
    [Some(oldest)] -> { now - oldest + day - 1 } / day
    _ -> recent_days
  }
  let row = {
    use id <- decode.field(0, decode.string)
    use title <- decode.field(1, decode.string)
    use category <- decode.field(2, decode.optional(decode.string))
    use recent <- decode.field(3, decode.int)
    use chosen <- decode.field(4, decode.optional(decode.string))
    let chosen =
      option.to_result(chosen, Nil)
      |> result.try(parse_treatment)
      |> option.from_result
    let automatic = automatic(recent, days)
    decode.success(Feed(id:, title:, category:, recent:, chosen:, automatic:))
  }
  sqlight.query(
    "SELECT id, title, category,
       (SELECT count(*) FROM articles
        WHERE feed_id = feeds.id AND received >= ?),
       treatment
     FROM feeds WHERE subscribed
     ORDER BY category IS NULL, category COLLATE NOCASE, title COLLATE NOCASE",
    on: conn,
    with: [sqlight.int(since)],
    expecting: row,
  )
}

/// Takes over the reader's list. A feed that is gone keeps its row, since
/// its articles may be in past editions.
pub fn replace(
  conn: Connection,
  subscriptions: List(Subscription),
) -> Result(Nil, sqlight.Error) {
  use <- db.write_transaction(conn)
  use Nil <- result.try(db.run(conn, "UPDATE feeds SET subscribed = 0", []))
  use subscription <- list.try_each(subscriptions)
  db.run(
    conn,
    "INSERT INTO feeds (id, title, category, site_url) VALUES (?, ?, ?, ?)
     ON CONFLICT (id) DO UPDATE SET
       title = excluded.title, category = excluded.category,
       site_url = excluded.site_url, subscribed = 1",
    [
      sqlight.text(subscription.id),
      sqlight.text(subscription.title),
      sqlight.nullable(sqlight.text, subscription.category),
      sqlight.nullable(sqlight.text, subscription.site_url),
    ],
  )
}

/// `None` goes back to automatic.
pub fn choose(
  conn: Connection,
  choices: List(#(String, Option(Treatment))),
) -> Result(Nil, sqlight.Error) {
  use <- db.write_transaction(conn)
  use #(id, treatment) <- list.try_each(choices)
  db.run(conn, "UPDATE feeds SET treatment = ? WHERE id = ?", [
    case treatment {
      Some(treatment) -> sqlight.text(treatment_name(treatment))
      None -> sqlight.null()
    },
    sqlight.text(id),
  ])
}
