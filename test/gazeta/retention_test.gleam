import gazeta/article
import gazeta/config
import gazeta/db
import gazeta/db/migrate
import gazeta/edition
import gazeta/greader
import gazeta/image
import gazeta/panel.{Item, Link}
import gazeta/press
import gazeta/retention
import gazeta/support.{day}
import gleam/dict
import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/time/calendar.{Date, January}
import sqlight

/// More than 90 days before 24 December 2026.
const old = Date(2026, January, 5)

fn count(conn, sql) -> Int {
  let assert Ok([count]) =
    sqlight.query(sql, on: conn, with: [], expecting: {
      decode.at([0], decode.int)
    })
  count
}

fn is_there(conn, id) -> Bool {
  let assert Ok(found) = article.find(conn, id)
  found != Error(Nil)
}

/// An article that the reader got on 5 January 2026.
fn article(id: String, starred starred: Bool) -> greader.Item {
  greader.Item(
    id:,
    feed_id: "feed/1",
    title: id,
    url: None,
    author: None,
    content: "Text",
    published: 1_767_600_000,
    received: 1_767_600_000,
    read: True,
    starred:,
  )
}

fn with_items(items) -> panel.Panel {
  panel.Panel(title: "It", display: panel.Listed, link: None, items:)
}

fn picture(bytes: String) -> panel.Item {
  Item(..panel.empty_item(), image: Some("data:image/gif;base64," <> bytes))
}

pub fn only_what_nothing_needs_is_forgotten_test() {
  let ctx = support.context("retention", "")
  let today = day(24)
  let assert Ok(Nil) =
    db.with(ctx.database, fn(conn) {
      let assert Ok(Nil) =
        article.save(conn, [
          article("old", starred: False),
          article("saved", starred: True),
          article("unsent", starred: False),
          article("linked", starred: False),
          article("also-linked", starred: False),
          article("in-kept-edition", starred: False),
          greader.Item(
            ..article("new", starred: False),
            received: 1_798_000_000,
          ),
        ])
      let assert Ok(Nil) = article.mark(conn, "unsent", greader.Read, False)
      let assert Ok(Nil) =
        db.run(
          conn,
          "UPDATE articles SET edition = '2026-12-24' WHERE id = 'in-kept-edition'",
          [],
        )
      // One picture is in both editions, the other only in the old one.
      let assert Ok(Nil) =
        edition.save(
          conn,
          old,
          "it",
          Ok(with_items([picture("R0lGODlhAA=="), picture("R0lGODlhAQ==")])),
        )
      let assert Ok(Nil) =
        edition.save(
          conn,
          today,
          "it",
          Ok(
            with_items([
              picture("R0lGODlhAA=="),
              Item(
                ..panel.empty_item(),
                title: Some("One"),
                url: Some("/articles/linked"),
                links: [Link("Two", "/articles/also-linked")],
              ),
            ]),
          ),
        )
      let assert Ok(Nil) = edition.publish(conn, old)
      edition.publish(conn, today)
    })
  assert retention.prune(ctx.database, 90, today)
    == Ok(retention.Pruned(editions: 1, articles: 1, images: 1))
  let assert Ok(Nil) =
    db.with(ctx.database, fn(conn) {
      assert !is_there(conn, "old")
      list.each(
        ["saved", "unsent", "linked", "also-linked", "in-kept-edition", "new"],
        fn(id) {
          assert is_there(conn, id) as id
        },
      )
      let assert Ok([kept]) = edition.entries(conn, today)
      let assert edition.Fresh(panel) = kept.state
      let assert [Item(image: Some("/images/" <> hash), ..), ..] = panel.items
      let assert Ok([_]) = image.find(conn, hash)
      assert count(conn, "SELECT count(*) FROM images") == 1
      assert edition.entries(conn, old) == Ok([])
      assert edition.is_published(conn, old) == Ok(False)
      // It was the second, and still is; the next is the third.
      assert edition.number(conn, today) == Ok(2)
      let assert Ok(Nil) = edition.publish(conn, day(25))
      assert edition.number(conn, day(25)) == Ok(3)
      Ok(Nil)
    })
}

pub fn nothing_is_forgotten_unless_asked_test() {
  let editions_left = fn(name, file) {
    let ctx = support.context(name, file)
    let assert Ok(Nil) = db.with(ctx.database, edition.publish(_, old))
    press.perform(ctx.boot, ctx.database, press.MakeEdition(0))
    let assert Ok(left) =
      db.with(ctx.database, fn(conn) {
        Ok(count(conn, "SELECT count(*) FROM editions"))
      })
    left
  }
  assert editions_left("keeps-all", "") == 2
  assert editions_left("keeps-some", "[settings]\nkeep_days = 90") == 1
  let assert Error([_]) = config.boot("[settings]\nkeep_days = 7", dict.new())
}

pub fn editions_from_before_get_their_number_test() {
  use conn <- sqlight.with_connection(":memory:")
  let assert Ok(migrations) = migrate.load("priv/migrations")
  let #(before, after) = list.partition(migrations, fn(m) { m.version < 5 })
  let assert Ok(_) = migrate.apply(conn, before)
  let assert Ok(Nil) =
    sqlight.exec(
      "INSERT INTO editions (date) VALUES ('2026-12-24'), ('2026-12-20'), ('2026-12-22')",
      on: conn,
    )
  let assert Ok(_) = migrate.apply(conn, after)
  assert list.map([20, 22, 24], fn(number) { edition.number(conn, day(number)) })
    == [Ok(1), Ok(2), Ok(3)]
}
