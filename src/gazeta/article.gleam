//// Articles from the reader, and the marks put on them here.

import gazeta/db
import gazeta/greader.{type Mark, Read, Star}
import gazeta/html
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar.{type Date}
import sqlight.{type Connection}

pub type Article {
  Article(
    id: String,
    feed_id: String,
    /// The feed's title.
    source: String,
    title: String,
    url: Option(String),
    author: Option(String),
    /// What the feed gave, as HTML nobody has cleaned.
    content: String,
    /// The same from the site itself, when the feed had only a part.
    full_text: Option(String),
    summary: Option(String),
    published: Int,
    read: Bool,
    starred: Bool,
    /// For a post that is a picture and has no words, such as a comic.
    picture: Option(html.Picture),
  )
}

pub type Extraction {
  Extracted(html: String)
  /// The feed has all there is.
  Unneeded
  NotExtracted
}

/// A mark the reader has to be told about.
pub type Edit {
  Edit(id: String, mark: Mark, value: Bool)
}

/// The article, cleaned: the whole text if we have it.
pub fn body(article: Article) -> List(html.Node) {
  option.unwrap(article.full_text, article.content)
  |> html.clean(article.url)
}

/// Its words alone.
pub fn text(article: Article) -> String {
  html.to_text(body(article))
}

/// Some posts have no title.
pub fn headline(article: Article) -> String {
  case string.trim(article.title), text(article) |> html.excerpt(80) {
    "", "" -> "Untitled"
    "", text -> text
    title, _ -> title
  }
}

/// Where the page of an article is.
pub fn path(id: String) -> String {
  "/articles/" <> id
}

// --- Reading ----------------------------------------------------------------

pub fn find(
  conn: Connection,
  id: String,
) -> Result(Result(Article, Nil), sqlight.Error) {
  select(conn, "WHERE articles.id = ?", [sqlight.text(id)])
  |> result.map(list.first)
}

pub fn starred(conn: Connection) -> Result(List(Article), sqlight.Error) {
  select(conn, "WHERE starred ORDER BY published DESC", [])
}

/// How long an unread article can wait for an edition.
const fresh_seconds = 259_200

/// What belongs in the edition of `date`: what was put in it, and what
/// would be if it were made now. Newest first.
pub fn for_edition(
  conn: Connection,
  date: Date,
  now: Int,
) -> Result(List(Article), sqlight.Error) {
  select(
    conn,
    "WHERE edition = ? OR (edition IS NULL AND NOT read AND received >= ?)
     ORDER BY published DESC",
    [
      sqlight.text(calendar.to_rfc3339_full_date(date)),
      sqlight.int(now - fresh_seconds),
    ],
  )
}

/// Puts what is new in the edition of `date`, so that no other has it.
pub fn assign(
  conn: Connection,
  date: Date,
  now: Int,
) -> Result(Nil, sqlight.Error) {
  db.run(
    conn,
    "UPDATE articles SET edition = ?
     WHERE edition IS NULL AND NOT read AND received >= ?",
    [
      sqlight.text(calendar.to_rfc3339_full_date(date)),
      sqlight.int(now - fresh_seconds),
    ],
  )
}

/// Recent articles whose text may still have to be fetched. A site that
/// failed gets one more chance.
pub fn unextracted(
  conn: Connection,
  now: Int,
) -> Result(List(Article), sqlight.Error) {
  select(
    conn,
    "WHERE received >= ? AND NOT read AND (extraction IS NULL
       OR (extraction = 'failed' AND extraction_tries < 2))
     ORDER BY published DESC",
    [sqlight.int(now - fresh_seconds)],
  )
}

/// Recent articles without a summary, unless the model can't make one.
pub fn unsummarised(
  conn: Connection,
  now: Int,
) -> Result(List(Article), sqlight.Error) {
  select(
    conn,
    "WHERE received >= ? AND NOT read AND summary IS NULL AND summary_tries < 2
     ORDER BY published DESC",
    [sqlight.int(now - fresh_seconds)],
  )
}

fn select(
  conn: Connection,
  rest: String,
  arguments: List(sqlight.Value),
) -> Result(List(Article), sqlight.Error) {
  let row = {
    use id <- decode.field(0, decode.string)
    use feed_id <- decode.field(1, decode.string)
    use source <- decode.field(2, decode.string)
    use title <- decode.field(3, decode.string)
    use url <- decode.field(4, decode.optional(decode.string))
    use author <- decode.field(5, decode.optional(decode.string))
    use content <- decode.field(6, decode.string)
    use full_text <- decode.field(7, decode.optional(decode.string))
    use summary <- decode.field(8, decode.optional(decode.string))
    use published <- decode.field(9, decode.int)
    use read <- decode.field(10, sqlight.decode_bool())
    use starred <- decode.field(11, sqlight.decode_bool())
    let picture = html.clean(content, url) |> html.only_picture
    // Whatever words its page has are not about the picture.
    let #(full_text, summary) = case picture {
      Some(_) -> #(None, None)
      None -> #(full_text, summary)
    }
    decode.success(Article(
      id:,
      feed_id:,
      source:,
      title:,
      url:,
      author:,
      content:,
      full_text:,
      summary:,
      published:,
      read:,
      starred:,
      picture:,
    ))
  }
  sqlight.query(
    "SELECT articles.id, feed_id, coalesce(feeds.title, ''), articles.title,
       url, author, content, full_text, summary, published, read, starred
     FROM articles LEFT JOIN feeds ON feeds.id = feed_id " <> rest,
    on: conn,
    with: arguments,
    expecting: row,
  )
}

// --- Preparing --------------------------------------------------------------

pub fn save_extraction(
  conn: Connection,
  id: String,
  extraction: Extraction,
) -> Result(Nil, sqlight.Error) {
  let #(state, html) = case extraction {
    Extracted(html) -> #("done", Some(html))
    Unneeded -> #("unneeded", None)
    NotExtracted -> #("failed", None)
  }
  db.run(
    conn,
    "UPDATE articles SET extraction = ?, full_text = ?,
       extraction_tries = extraction_tries + 1 WHERE id = ?",
    [
      sqlight.text(state),
      sqlight.nullable(sqlight.text, html),
      sqlight.text(id),
    ],
  )
}

/// `None` when the model could not sum it up. One it has is kept.
pub fn save_summary(
  conn: Connection,
  id: String,
  summary: Option(String),
) -> Result(Nil, sqlight.Error) {
  db.run(
    conn,
    "UPDATE articles SET summary = coalesce(?, summary),
       summary_tries = summary_tries + 1 WHERE id = ?",
    [sqlight.nullable(sqlight.text, summary), sqlight.text(id)],
  )
}

// --- Marking ----------------------------------------------------------------

/// Marks an article here and notes it for the reader.
pub fn mark(
  conn: Connection,
  id: String,
  mark: Mark,
  value: Bool,
) -> Result(Nil, sqlight.Error) {
  mark_where(conn, mark, value, "id = ?", [sqlight.text(id)])
}

/// What finishing the edition of `date` marks as read. Hidden feeds were
/// not shown, so they stay as they are.
const in_edition =
  "edition = ? AND feed_id NOT IN
  (SELECT id FROM feeds WHERE treatment = 'hidden')"

pub fn finish(conn: Connection, date: Date) -> Result(Nil, sqlight.Error) {
  mark_where(conn, Read, True, in_edition, [
    sqlight.text(calendar.to_rfc3339_full_date(date)),
  ])
}

/// How many articles an edition has, and how many of them are unread.
pub fn count(
  conn: Connection,
  date: Date,
) -> Result(#(Int, Int), sqlight.Error) {
  sqlight.query(
    "SELECT count(*), coalesce(sum(NOT read), 0) FROM articles WHERE "
      <> in_edition,
    on: conn,
    with: [sqlight.text(calendar.to_rfc3339_full_date(date))],
    expecting: {
      use all <- decode.field(0, decode.int)
      use unread <- decode.field(1, decode.int)
      decode.success(#(all, unread))
    },
  )
  |> result.map(fn(rows) { list.first(rows) |> result.unwrap(#(0, 0)) })
}

/// `condition` and the column are ours, never input.
fn mark_where(
  conn: Connection,
  mark: Mark,
  value: Bool,
  condition: String,
  arguments: List(sqlight.Value),
) -> Result(Nil, sqlight.Error) {
  let column = mark_name(mark)
  let changing = column <> " <> ? AND " <> condition
  let arguments = [sqlight.bool(value), ..arguments]
  use <- db.write_transaction(conn)
  use Nil <- result.try(
    db.run(conn, "INSERT INTO edits (article_id, mark, value)
     SELECT id, ?, ? FROM articles WHERE " <> changing <> "
     ON CONFLICT (article_id, mark) DO UPDATE SET value = excluded.value", [
      sqlight.text(column),
      sqlight.bool(value),
      ..arguments
    ]),
  )
  db.run(conn, "UPDATE articles SET " <> column <> " = ? WHERE " <> changing, [
    sqlight.bool(value),
    ..arguments
  ])
}

fn mark_name(mark: Mark) -> String {
  case mark {
    Read -> "read"
    Star -> "starred"
  }
}

// --- Syncing ----------------------------------------------------------------

pub fn edits(conn: Connection) -> Result(List(Edit), sqlight.Error) {
  let row = {
    use id <- decode.field(0, decode.string)
    use mark <- decode.field(1, decode.string)
    use value <- decode.field(2, sqlight.decode_bool())
    let mark = case mark {
      "read" -> Read
      _ -> Star
    }
    decode.success(Edit(id:, mark:, value:))
  }
  sqlight.query(
    "SELECT article_id, mark, value FROM edits",
    on: conn,
    with: [],
    expecting: row,
  )
}

/// Forgets edits that were sent, unless changed again meanwhile.
pub fn sent(conn: Connection, edits: List(Edit)) -> Result(Nil, sqlight.Error) {
  use <- db.write_transaction(conn)
  use edit <- list.try_each(edits)
  db.run(
    conn,
    "DELETE FROM edits WHERE article_id = ? AND mark = ? AND value = ?",
    [
      sqlight.text(edit.id),
      sqlight.text(mark_name(edit.mark)),
      sqlight.bool(edit.value),
    ],
  )
}

/// Those of `ids` that aren't stored yet.
pub fn missing(
  conn: Connection,
  ids: List(String),
) -> Result(List(String), sqlight.Error) {
  sqlight.query(
    "SELECT DISTINCT value FROM json_each(?)
     WHERE value NOT IN (SELECT id FROM articles)",
    on: conn,
    with: [json_ids(ids)],
    expecting: decode.at([0], decode.string),
  )
}

pub fn save(
  conn: Connection,
  items: List(greader.Item),
) -> Result(Nil, sqlight.Error) {
  use <- db.write_transaction(conn)
  use item <- list.try_each(items)
  db.run(
    conn,
    "INSERT INTO articles (id, feed_id, title, url, author, content,
       published, received, read, starred)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT (id) DO NOTHING",
    [
      sqlight.text(item.id),
      sqlight.text(item.feed_id),
      sqlight.text(item.title),
      sqlight.nullable(sqlight.text, item.url),
      sqlight.nullable(sqlight.text, item.author),
      sqlight.text(item.content),
      sqlight.int(item.published),
      sqlight.int(item.received),
      sqlight.bool(item.read),
      sqlight.bool(item.starred),
    ],
  )
}

/// Takes over the reader's marks, except where an edit is still waiting to
/// be sent. `unread` only covers what was received since `since`.
pub fn take_marks(
  conn: Connection,
  unread unread: List(String),
  since since: Int,
  starred starred: List(String),
) -> Result(Nil, sqlight.Error) {
  use <- db.write_transaction(conn)
  use Nil <- result.try(
    db.run(
      conn,
      "UPDATE articles SET read = id NOT IN (SELECT value FROM json_each(?))
       WHERE received >= ?
         AND id NOT IN (SELECT article_id FROM edits WHERE mark = 'read')",
      [json_ids(unread), sqlight.int(since)],
    ),
  )
  db.run(
    conn,
    "UPDATE articles SET starred = id IN (SELECT value FROM json_each(?))
     WHERE id NOT IN (SELECT article_id FROM edits WHERE mark = 'starred')",
    [json_ids(starred)],
  )
}

fn json_ids(ids: List(String)) -> sqlight.Value {
  json.array(ids, json.string) |> json.to_string |> sqlight.text
}

/// Whether anything waits to be sent.
pub fn has_edits(conn: Connection) -> Result(Bool, sqlight.Error) {
  edits(conn) |> result.map(fn(edits) { bool.negate(list.is_empty(edits)) })
}
