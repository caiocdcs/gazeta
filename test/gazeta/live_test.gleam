import gazeta/activity.{Idle, Making, Syncing}
import gazeta/article
import gazeta/config
import gazeta/db
import gazeta/edition.{Version}
import gazeta/support
import gazeta/web
import gazeta/web/article_page
import gazeta/web/live/article_actions
import gazeta/web/live/edition_notice.{BeingMade, NewDay, Nothing, Updated}
import gazeta/web/live/status
import gazeta/web/router
import gazeta/web/status_page
import gleam/erlang/process
import gleam/http/request
import gleam/httpc
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/element
import mist

/// Gives the status of a request for a live part.
fn asker(ctx: web.Context) {
  let started = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(req) {
      let assert ["live", ..path] = request.path_segments(req)
      router.handle_live(req, ctx, path)
    })
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(started, port) })
    |> mist.start
  let assert Ok(port) = process.receive(started, 5000)
  let site = "http://127.0.0.1:" <> int.to_string(port)
  fn(path, headers) {
    let assert Ok(req) = request.to(site <> path)
    let assert Ok(res) =
      list.fold(headers, req, fn(req, header: #(String, String)) {
        request.set_header(req, header.0, header.1)
      })
      |> httpc.send
    res.status
  }
}

pub fn live_parts_are_for_the_owner_test() {
  let ctx = support.context("live", "")
  let session = support.sign_up(ctx)
  let ask = asker(ctx)
  let ours = #("origin", "http://127.0.0.1")
  let owner = #("cookie", session)
  let paths = ["/live/status", "/live/edition", "/live/articles/x"]
  list.each(paths, fn(path) {
    assert ask(path, [ours]) == 401
    assert ask(path, [ours, #("cookie", "gazeta_session=guess")]) == 401
    // Another site, with the owner's cookie.
    assert ask(path, [#("origin", "https://evil.example"), owner]) == 403
    assert ask(path, [owner]) == 403
  })
  // Let in, though it isn't a WebSocket.
  assert ask("/live/status", [ours, owner]) == 400
  assert ask("/live/articles/x", [ours, owner]) == 404
  assert ask("/live/edition/yesterday/x", [ours, owner]) == 404
}

pub fn a_reader_hears_of_a_newer_edition_test() {
  let ctx = support.context("notice", "")
  let morning = Version(support.day(24), "2026-12-24T06:30:00Z")
  let later = Version(support.day(24), "2026-12-24T09:00:00Z")
  let tomorrow = Version(support.day(25), "2026-12-25T06:30:00Z")
  let notice = fn(shown: Option(edition.Version), latest, activity) {
    edition_notice.notice(edition_notice.Model(ctx:, shown:, latest:, activity:))
  }
  assert notice(Some(morning), Some(morning), Idle) == Nothing
  assert notice(Some(morning), Some(morning), Syncing) == Nothing
  assert notice(Some(morning), Some(later), Making(["news"])) == BeingMade
  assert notice(Some(morning), Some(later), Idle) == Updated
  assert notice(Some(morning), Some(tomorrow), Making(["news"])) == NewDay
  assert notice(None, None, Making(["news"])) == BeingMade
  assert notice(None, Some(morning), Idle) == NewDay
}

pub fn a_panel_that_fails_again_is_no_news_test() {
  let ctx = support.context("version", "")
  let version = fn() {
    let assert Ok(version) =
      db.with(ctx.database, edition.version(_, support.day(24)))
    version
  }
  let save = fn(id) {
    let assert Ok(Nil) =
      db.with(ctx.database, edition.save(_, support.day(24), id, Error("down")))
    Nil
  }
  save("news")
  assert version() == Version(support.day(24), "")
}

pub fn the_status_page_is_busy_while_the_press_works_test() {
  let ctx = support.context("live-status", "")
  let assert Ok(report) =
    db.with(ctx.database, fn(conn) {
      let assert Ok(config) = config.current(ctx.boot, conn)
      status_page.read(conn, config)
    })
  let model = status.Model(ctx:, report:, activity: Idle)
  let is_busy = fn(model) {
    status.view(model) |> element.to_string |> string.contains("disabled")
  }
  assert !is_busy(model)
  let #(busy, _) = status.update(model, status.OwnerAskedForEdition)
  assert is_busy(busy)
  let #(busy, _) =
    status.update(model, status.ActivityChanged(Making(["news", "word"])))
  assert string.contains(
    element.to_string(status.view(busy)),
    "Still to come: news, word.",
  )
  let #(done, _) = status.update(busy, status.ActivityChanged(Idle))
  assert !is_busy(done)
}

pub fn a_failed_summary_can_be_asked_for_again_test() {
  let ctx = support.context("live-article", "")
  let article =
    article.Article(
      id: "1",
      feed_id: "f",
      source: "A feed",
      title: "A title",
      url: None,
      author: None,
      content: "Words.",
      full_text: None,
      summary: None,
      published: 0,
      read: True,
      starred: False,
      picture: None,
    )
  let controls =
    article_page.Controls(
      article:,
      can_sum_up: True,
      is_busy: True,
      problem: None,
    )
  let model = article_actions.Model(ctx:, ai: None, controls:)
  let text = fn(model) { article_actions.view(model) |> element.to_string }
  assert string.contains(text(model), "Summing up…")
  let #(model, _) =
    article_actions.update(model, article_actions.SummaryFailed("too busy"))
  assert string.contains(text(model), "No summary: too busy")
  assert string.contains(text(model), "Sum up<")
  let saved = article.Article(..article, starred: True, read: False)
  let #(model, _) =
    article_actions.update(model, article_actions.ArticleRead(Ok(saved)))
  assert string.contains(text(model), "Remove from saved")
  assert string.contains(text(model), "Mark read")
}
