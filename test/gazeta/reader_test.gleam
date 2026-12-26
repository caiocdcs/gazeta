import fake_server
import gazeta/article
import gazeta/clock
import gazeta/config
import gazeta/db
import gazeta/edition
import gazeta/feed.{Brief, Featured}
import gazeta/greader.{Account, Read, Star}
import gazeta/press.{LastSync}
import gazeta/support.{as_owner, get, handle, post}
import gazeta/sync
import gazeta/web
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar.{Date, December}
import wisp/simulate

const day = Date(2026, December, 24)

fn start(name: String) -> #(web.Context, greader.Account) {
  let url =
    "http://127.0.0.1:" <> int.to_string(fake_server.start(0)) <> "/greader"
  let ctx = support.context(name, "
[settings.reader]
url = \"" <> url <> "/\"
user = \"demo\"
password = \"demo\"
[settings.panels.news]
type = \"news\"
")
  #(ctx, Account(url, "demo", "demo"))
}

fn make(ctx: web.Context) -> Nil {
  let assert Ok(config) = db.with(ctx.database, config.current(ctx.boot, _))
  let assert Ok(Nil) = edition.make(ctx.database, config, day, support.quiet)
  Nil
}

fn page(ctx, session, path) -> String {
  handle(get(path) |> as_owner(session), ctx) |> simulate.read_body
}

pub fn the_news_puts_rare_feeds_first_test() {
  let #(ctx, account) = start("news")
  assert sync.run(ctx.database, account) == Ok(Nil)
  make(ctx)
  let assert Ok([entry]) = db.with(ctx.database, edition.entries(_, day))
  let assert edition.Fresh(panel) = entry.state
  assert list.map(panel.items, fn(item) { #(item.group, item.title) })
    |> list.take(5)
    == [
      #(None, Some("Saving what the frost leaves")),
      #(None, Some("Three slits")),
      #(None, Some("A smaller editor & a quieter day")),
      #(Some("World"), Some("Wire report number 5")),
      #(Some("World"), Some("Wire report number 6")),
    ]
  let assert [first, ..] = panel.items
  let assert Some("The frost came early" <> _) = first.text
  assert first.url == Some("/articles/1001")
}

pub fn an_article_is_in_one_edition_only_test() {
  let #(ctx, account) = start("one-edition")
  assert sync.run(ctx.database, account) == Ok(Nil)
  make(ctx)
  let assert Ok(next) =
    db.with(ctx.database, article.for_edition(
      _,
      Date(2026, December, 25),
      clock.unix_now(),
    ))
  assert next == []
}

pub fn marks_go_both_ways_test() {
  let #(ctx, account) = start("marks")
  let assert Ok(there) = greader.sign_in(account)
  assert sync.run(ctx.database, account) == Ok(Nil)
  let find = fn(id) {
    let assert Ok(Ok(found)) = db.with(ctx.database, article.find(_, id))
    #(found.read, found.starred)
  }
  // Starred long ago, still brought over.
  assert find("1003") == #(False, True)

  // From there to here.
  assert greader.edit(there, ["1005"], Read, True) == Ok(Nil)
  assert greader.edit(there, ["1003"], Star, False) == Ok(Nil)
  assert greader.edit(there, ["1006"], Star, True) == Ok(Nil)
  assert sync.run(ctx.database, account) == Ok(Nil)
  assert find("1005") == #(True, False)
  assert find("1003") == #(False, False)
  assert find("1006") == #(False, True)

  // From here to there.
  let assert Ok(Nil) =
    db.with(ctx.database, article.mark(_, "1001", Read, True))
  let assert Ok(Nil) =
    db.with(ctx.database, article.mark(_, "1005", Read, False))
  assert sync.run(ctx.database, account) == Ok(Nil)
  let assert Ok(unread) = greader.ids(there, greader.Unread, since: None)
  assert !list.contains(unread, "1001")
  assert list.contains(unread, "1005")
  assert db.with(ctx.database, article.edits) == Ok([])
}

pub fn marks_wait_while_the_reader_is_down_test() {
  let #(ctx, account) = start("down")
  assert sync.run(ctx.database, account) == Ok(Nil)
  let assert Ok(Nil) =
    db.with(ctx.database, article.mark(_, "1001", Star, True))
  let wrong = Account(..account, password: "wrong")
  assert sync.run(ctx.database, wrong)
    == Error("the reader refused the user or password")
  let assert Ok(outcome) = db.with(ctx.database, sync.latest)
  assert option.is_some(outcome.succeeded_at)
  assert outcome.error == Some("the reader refused the user or password")
  let assert Ok([_]) = db.with(ctx.database, article.edits)
  assert sync.run(ctx.database, account) == Ok(Nil)
  let assert Ok(starred) = db.with(ctx.database, article.starred)
  assert list.map(starred, fn(article) { article.id }) == ["1001", "1003"]
}

pub fn a_mark_changed_back_before_syncing_test() {
  let #(ctx, account) = start("changed-back")
  assert sync.run(ctx.database, account) == Ok(Nil)
  let set = fn(value) {
    let assert Ok(Nil) =
      db.with(ctx.database, article.mark(_, "1001", Read, value))
    Nil
  }
  set(True)
  set(False)
  assert db.with(ctx.database, article.edits)
    == Ok([article.Edit("1001", Read, False)])
}

pub fn reading_an_edition_test() {
  let #(ctx, account) = start("reading")
  let session = support.sign_up(ctx)
  assert sync.run(ctx.database, account) == Ok(Nil)
  make(ctx)
  assert string.contains(page(ctx, session, "/2026-12-24"), "Marks 11 articles")

  // Looking ahead isn't reading.
  let ahead =
    get("/articles/1001")
    |> as_owner(session)
    |> simulate.header("sec-purpose", "prefetch")
  assert handle(ahead, ctx).status == 200
  assert string.contains(page(ctx, session, "/2026-12-24"), "Marks 11 articles")

  let shown = page(ctx, session, "/articles/1001")
  assert string.contains(shown, "<blockquote>Cold does not kill plants")
  assert string.contains(shown, "/cold-frames\"")
  assert !string.contains(shown, "alert(1)")
  assert string.contains(page(ctx, session, "/2026-12-24"), "Marks 10 articles")

  let send = fn(path) {
    handle(post(path, []) |> as_owner(session), ctx).status
  }
  assert send("/articles/1001/star") == 303
  assert string.contains(page(ctx, session, "/saved"), "Saving what the frost")
  assert send("/articles/1001/unread") == 303
  let _ = page(ctx, session, "/articles/1001?keep=unread")
  assert string.contains(page(ctx, session, "/2026-12-24"), "Marks 11 articles")
  assert send("/2026-12-24/finish") == 303
  assert string.contains(page(ctx, session, "/2026-12-24"), "You have finished")
  assert send("/articles/1001/explode") == 404
  assert handle(get("/articles/77") |> as_owner(session), ctx).status == 404
}

pub fn hiding_a_feed_test() {
  let #(ctx, account) = start("hiding")
  let session = support.sign_up(ctx)
  assert sync.run(ctx.database, account) == Ok(Nil)
  let choose =
    post("/feeds", [
      #("feed/3", "hidden"),
      #("feed/4", "latest"),
      #("feed/1", ""),
    ])
    |> as_owner(session)
  assert handle(choose, ctx).status == 303
  make(ctx)
  let shown = page(ctx, session, "/2026-12-24")
  assert !string.contains(shown, "Wire report")
  assert string.contains(shown, "Tomorrow: rain")
  assert !string.contains(shown, "Today: clouds")
  // Hidden ones are not marked as read behind your back.
  assert string.contains(shown, "Marks 5 articles")
}

pub fn feeds_are_featured_when_they_post_rarely_test() {
  assert feed.automatic(0, 14) == Featured
  assert feed.automatic(14, 14) == Featured
  assert feed.automatic(15, 14) == Brief
}

pub fn when_to_sync_test() {
  let due = press.is_sync_due
  let minute = 60_000
  assert due(None, 0, 15, False)
  assert !due(Some(LastSync(0, True)), 14 * minute, 15, False)
  assert due(Some(LastSync(0, True)), 15 * minute, 15, False)
  assert due(Some(LastSync(0, True)), minute, 15, True)
  // A failing reader isn't asked twice a minute.
  assert !due(Some(LastSync(0, False)), minute, 15, True)
}

pub fn the_reader_can_be_tested_in_the_settings_test() {
  let #(ctx, _) = start("reader-settings")
  let session = support.sign_up(ctx)
  let tested =
    handle(post("/settings/reader/test", []) |> as_owner(session), ctx)
  assert string.contains(simulate.read_body(tested), "It works: 5 feeds.")
  let form = page(ctx, session, "/settings/reader")
  assert string.contains(form, "Saved; leave blank to keep it")
}
