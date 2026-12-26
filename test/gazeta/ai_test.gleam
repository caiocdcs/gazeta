import fake_server
import gazeta/ai.{BadAnswer, Unavailable}
import gazeta/article
import gazeta/config
import gazeta/db
import gazeta/download
import gazeta/edition
import gazeta/extract
import gazeta/panel
import gazeta/press
import gazeta/settings
import gazeta/story
import gazeta/support.{as_owner, get, handle, post}
import gazeta/trouble
import gazeta/web
import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import simplifile
import wisp/simulate

const models =
  "
[settings.ai.tasks]
summary = { model = \"reader\" }
stories = { model = \"editor\" }
story = { model = \"writer\" }
prompt = { model = \"poet\" }
"

/// `@` in `more` is the fake server's address.
fn start(name: String, more: String) -> #(web.Context, String) {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let ctx = support.context(name, "
[settings.reader]
url = \"" <> url <> "/greader\"
user = \"demo\"
password = \"demo\"
[settings.extract]
allow_private = true
[settings.panels.news]
type = \"news\"
[settings.ai]
url = \"" <> url <> "/ai/\"
" <> string.replace(more, "@", url))
  #(ctx, url)
}

fn current(ctx: web.Context) -> config.Config {
  let assert Ok(config) = db.with(ctx.database, config.current(ctx.boot, _))
  config
}

fn news(ctx: web.Context) {
  let assert Ok(Some(date)) = db.with(ctx.database, edition.latest)
  let assert Ok(entries) = db.with(ctx.database, edition.entries(_, date))
  let assert Ok(entry) = list.find(entries, fn(entry) { entry.id == "news" })
  let assert edition.Fresh(panel) = entry.state
  panel.items
}

fn ask(ctx: web.Context, task: ai.Task) {
  let assert Some(ai) = current(ctx).ai
  ai.ask(
    ai,
    task,
    shape: "",
    input: "",
    decoder: decode.at(["summary"], decode.string),
  )
}

pub fn stories_come_first_and_name_their_sources_test() {
  let #(ctx, _) = start("ai-news", models)
  ctx.ask(press.MakeEdition(0))
  let items = news(ctx)
  let assert [first, second, third, comic, fourth, ..rest] = items
  assert first.title == Some("Wires agree for once")
  // The two newest that aren't featured. 99 doesn't exist.
  assert list.map(first.links, fn(link) { #(link.title, link.url) })
    == [
      #("City Weather", "/articles/1004"),
      #("The Daily Wire Service", "/articles/1005"),
    ]
  // 1 was already used, which left the second story empty.
  assert list.map(second.links, fn(link) { link.url }) == ["/articles/1006"]
  // Featured: summed up, the second one from the site's own text.
  assert third.group == Some("Worth reading")
  assert third.text
    == Some("What an early frost spares: brassicas, but not basil.")
  assert comic.title == Some("Three slits")
  assert fourth.text
    == Some("Without eleven plugins the editor starts in nine milliseconds.")
  // Nothing appears twice.
  let urls =
    list.flat_map(items, fn(item) {
      list.append(
        option.values([item.url]),
        list.map(item.links, fn(link) { link.url }),
      )
    })
  assert list.length(urls) == 11
  assert list.unique(urls) == urls
  assert list.length(rest) == 5
  assert db.with(ctx.database, trouble.all) == Ok([])
}

pub fn the_edition_comes_out_without_ai_and_gets_stories_later_test() {
  let #(ctx, url) = start("ai-down", string.replace(models, "editor", "busy"))
  ctx.ask(press.MakeEdition(0))
  let assert [first, ..] = news(ctx)
  assert first.title == Some("Saving what the frost leaves")
  let assert Ok([trouble]) = db.with(ctx.database, trouble.all)
  assert #(trouble.topic, trouble.reason, trouble.tries)
    == #(trouble.Stories, "the AI server is too busy", 1)
  let session = support.sign_up(ctx)
  let status =
    handle(get("/status") |> as_owner(session), ctx) |> simulate.read_body
  assert string.contains(status, "The top stories are missing")

  // It works again: the next check syncs, then writes them.
  let assert Ok(boot) = config.boot("[settings.reader]
url = \"" <> url <> "/greader\"
user = \"demo\"
password = \"demo\"
[settings.panels.news]
type = \"news\"
[settings.ai]
url = \"" <> url <> "/ai\"
" <> models, dict.new())
  press.perform(boot, ctx.database, press.Check)
  let assert [first, ..] = news(ctx)
  assert first.title == Some("Wires agree for once")
  assert db.with(ctx.database, trouble.all) == Ok([])
}

pub fn the_whole_article_comes_from_its_site_test() {
  let #(ctx, _) = start("ai-extract", models)
  ctx.ask(press.Sync(0))
  let session = support.sign_up(ctx)
  let page =
    handle(get("/articles/1002") |> as_owner(session), ctx)
    |> simulate.read_body
  assert string.contains(page, fake_server.only_on_site)
  assert string.contains(page, "In short")
  assert !string.contains(page, "newsletter")
  // This one's site doesn't answer: the feed's text stays.
  let page =
    handle(get("/articles/1001") |> as_owner(session), ctx)
    |> simulate.read_body
  assert string.contains(page, "The frost came early")
}

pub fn summing_up_on_request_test() {
  let #(ctx, _) = start("ai-request", models)
  ctx.ask(press.Sync(0))
  let session = support.sign_up(ctx)
  let page = fn() {
    handle(get("/articles/1004") |> as_owner(session), ctx)
    |> simulate.read_body
  }
  assert string.contains(page(), "Sum up")
  let res =
    handle(post("/articles/1004/summarise", []) |> as_owner(session), ctx)
  assert res.status == 303
  assert string.contains(page(), "In short")
  assert !string.contains(page(), "Sum up")
}

pub fn what_goes_wrong_is_told_apart_test() {
  let #(ctx, _) =
    start(
      "ai-errors",
      "
[settings.ai.tasks]
summary = { model = \"busy\" }
stories = { model = \"confused\" }
story = { model = \"nobody\" }",
    )
  assert ask(ctx, ai.Summary) == Error(Unavailable("the AI server is too busy"))
  assert ask(ctx, ai.Stories)
    == Error(BadAnswer("the model did not answer as asked"))
  assert ask(ctx, ai.Story)
    == Error(Unavailable("the AI server does not know this address or model"))
  assert ask(ctx, ai.Prompt) == Error(Unavailable("no model is set"))
}

pub fn a_key_only_goes_to_its_own_server_test() {
  let #(ctx, url) = start("ai-keys", "model = \"locked\"\napi_key = \"right\"")
  assert ask(ctx, ai.Summary) == Ok("Unlocked.")
  let own = fn(more) {
    let assert Some(ai) =
      ai.from_settings(
        dict.from_list([
          #("url", settings.Text("https://shared.example/v1")),
          #("api_key", settings.Text("right")),
          #("model", settings.Text("locked")),
          #(
            "tasks",
            settings.Table(
              dict.from_list([
                #(
                  "summary",
                  settings.Table(
                    dict.from_list([
                      #("url", settings.Text(url <> "/ai")),
                      ..more
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      )
    ai.ask(ai, ai.Summary, "", "", decode.at(["summary"], decode.string))
  }
  // The shared key isn't given to another server.
  assert own([]) == Error(Unavailable("the AI server refused the key"))
  assert own([#("api_key", settings.Text("right"))]) == Ok("Unlocked.")
}

pub fn ai_settings_are_checked_test() {
  let problems = fn(file) {
    let assert Error(problems) = config.boot(file, dict.new())
    list.map(problems, settings.describe)
  }
  assert problems("[settings.ai.tasks.sumary]\nmodel = \"x\"")
    == ["settings.ai.tasks.sumary: there is no such setting"]
  assert problems("[settings.ai]\nextra_body = \"[1]\"")
    == ["settings.ai.extra_body: must be a JSON object"]
  assert problems("[settings.ai]\nmax_parallel = 0")
    == ["settings.ai.max_parallel: must be 1 or more"]
  let assert Ok(_) =
    config.boot(
      "[settings.ai]\nextra_body = { reasoning = { effort = \"low\" } }",
      dict.from_list([
        #("GAZETA_SETTINGS__AI__TASKS__STORY__EXTRA_BODY", "{\"top_p\": 0.5}"),
      ]),
    )
}

pub fn a_prompt_panel_remembers_test() {
  let #(ctx, _) = start("ai-prompt", models <> "
[settings.panels.word]
type = \"prompt\"
prompt = \"A Spanish word\"")
  let config = current(ctx)
  let word = fn(day) {
    let assert Ok(Nil) =
      edition.remake(ctx.database, config, day, ["word"], support.quiet)
    let assert Ok([entry]) = db.with(ctx.database, edition.entries(_, day))
    let assert edition.Fresh(panel) = entry.state
    let assert [item] = panel.items
    item.title
  }
  assert word(support.day(24)) == Some("madrugada")
  assert word(support.day(25)) == Some("sobremesa")
}

pub fn each_language_has_its_word_test() {
  let words = fn(name, languages) {
    let #(ctx, _) = start(name, models <> "
[settings.panels.words]
type = \"words\"
dictionary = \"@/dictionary\"
languages = " <> languages)
    fn(day) {
      let assert Ok(Nil) =
        edition.remake(
          ctx.database,
          current(ctx),
          day,
          ["words"],
          support.quiet,
        )
      let assert Ok([entry]) = db.with(ctx.database, edition.entries(_, day))
      let assert edition.Fresh(panel) = entry.state
      #(
        panel.title,
        list.map(panel.items, fn(item) { #(item.source, item.title) }),
      )
    }
  }
  let both = words("words-two", "[\"Spanish\", \"Italian\"]")
  assert both(support.day(24))
    == #("Words of the day", [
      #(Some("Spanish"), Some("la madrugada")),
      #(Some("Italian"), Some("il prezzemolo")),
    ])
  // Each remembers its own.
  assert both(support.day(25)).1
    == [
      #(Some("Spanish"), Some("la sobremesa")),
      #(Some("Italian"), Some("la farfalla")),
    ]
  let one = words("words-one", "[\"Italian\"]")
  assert one(support.day(24)).0 == "Word of the day"
}

/// The item of a panel with one language.
fn one_word(name: String, settings: String) -> panel.Item {
  let #(ctx, _) =
    start(
      name,
      models <> "\n[settings.panels.words]\ntype = \"words\"\n" <> settings,
    )
  let day = support.day(24)
  let assert Ok(Nil) =
    edition.remake(ctx.database, current(ctx), day, ["words"], support.quiet)
  let assert Ok([entry]) = db.with(ctx.database, edition.entries(_, day))
  let assert edition.Fresh(panel.Panel(items: [item], ..)) = entry.state
  item
}

pub fn a_word_the_dictionary_lacks_is_not_printed_test() {
  // The first word it is given for French is made up.
  let item =
    one_word(
      "words-made-up",
      "dictionary = \"@/dictionary\"\nlanguages = [\"French: a2\"]",
    )
  assert item.title == Some("la grenouille")
  let assert Some(url) = item.url
  assert string.ends_with(url, "/dictionary/wiki/grenouille#French")
}

pub fn a_word_nobody_could_check_says_so_test() {
  let item =
    one_word(
      "words-unchecked",
      "dictionary = \"http://127.0.0.1:1\"\nlanguages = [\"Italian\"]",
    )
  let assert Some(text) = item.text
  assert string.contains(text, "could not be reached")
}

pub fn picking_ignores_what_does_not_exist_test() {
  let articles = ["a", "b", "c", "d"]
  assert story.pick([[2, 0], [0, 3], [7], [], [-1, 1, 1]], articles)
    == [["c", "a"], ["d"], ["b"]]
  let many = int.range(0, 20, [], fn(list, n) { [[n], ..list] })
  let all = int.range(0, 20, [], list.prepend)
  assert list.length(story.pick(many, all)) == story.max_stories
}

pub fn json_is_found_in_chatter_test() {
  let decoder = decode.at(["a"], decode.int)
  assert ai.parse("{\"a\": 1}", decoder) == Ok(1)
  assert ai.parse(
      "<think>{\"a\": 2}</think>Sure!\n```json\n{\"a\": 1}\n```",
      decoder,
    )
    == Ok(1)
  assert result.is_error(ai.parse("a: 1", decoder))
  assert result.is_error(ai.parse("", decoder))
  assert result.is_error(ai.parse("}{", decoder))
}

pub fn only_public_addresses_are_downloaded_test() {
  assert list.all(
    [#(1, 1, 1, 1), #(172, 32, 0, 1), #(100, 128, 0, 1), #(192, 1, 2, 3)],
    download.is_public,
  )
  assert !list.any(
    [
      #(0, 0, 0, 0),
      #(10, 1, 2, 3),
      #(127, 0, 0, 1),
      #(169, 254, 169, 254),
      #(172, 16, 0, 1),
      #(172, 31, 255, 255),
      #(192, 168, 1, 1),
      #(100, 64, 0, 1),
      #(224, 0, 0, 1),
      #(255, 255, 255, 255),
    ],
    download.is_public,
  )
  let port = int.to_string(fake_server.start(0))
  let get = download.page(_, allow_private: False)
  let refused = Error("the address is not a public one")
  assert get("http://127.0.0.1:" <> port) == refused
  assert get("http://a@127.0.0.1") == refused
  assert get("http://192.168.1.1/admin") == refused
  // Other ways to write 127.0.0.1. Some systems can't even resolve them.
  ["localhost", "2130706433", "0x7f.1"]
  |> list.each(fn(host) {
    assert result.is_error(get(
      "http://" <> host <> ":" <> port <> "/posts/1002",
    ))
  })
  assert download.page("file:///etc/passwd", allow_private: True)
    == Error("the address is not valid")
}

pub fn downloads_follow_redirects_up_to_a_point_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let get = download.page(_, allow_private: True)
  let assert Ok(page) = get(url <> "/moved")
  let assert Ok(text) = bit_array.to_string(page)
  assert string.contains(text, fake_server.only_on_site)
  assert get(url <> "/around") == Error("it redirects too often")
  assert get(url <> "/nowhere") == Error("the site answered HTTP 404")
  assert get(url <> "/panel") == Error("it is not a web page")
}

pub fn no_files_are_left_behind_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let prefix = "build/test-data/leftover-"
  let assert Ok(html) =
    extract.article(
      url <> "/posts/1002",
      allow_private: True,
      file_prefix: prefix,
    )
  assert string.contains(html, "eleven plugins")
  let assert Ok(files) = simplifile.read_directory("build/test-data")
  assert !list.any(files, string.starts_with(_, "leftover-"))
}

pub fn ai_can_be_set_up_in_the_ui_test() {
  let url = "http://127.0.0.1:" <> int.to_string(fake_server.start(0))
  let ctx = support.context("ai-ui", "")
  let session = support.sign_up(ctx)
  let send = fn(path, form) {
    handle(post(path, form) |> as_owner(session), ctx)
  }
  assert send("/settings/ai", [
      #("url", url <> "/ai"),
      #("api_key", "right"),
      #("model", "locked"),
    ]).status
    == 303
  assert send("/settings/ai/story", [#("model", "nobody")]).status == 303
  let tested = simulate.read_body(send("/settings/ai/test", []))
  assert string.contains(tested, "Summary: it works")
  assert string.contains(tested, "Story: the AI server does not know")
  assert !string.contains(tested, "value=\"right\"")
  let story =
    handle(get("/settings/ai/story") |> as_owner(session), ctx)
    |> simulate.read_body
  assert string.contains(story, "nobody")
  assert string.contains(story, "You write one story")
  assert send("/settings/ai/nonsense", []).status == 404
}

pub fn a_picture_is_not_read_or_summed_up_test() {
  let #(ctx, _) = start("picture", models)
  ctx.ask(press.MakeEdition(0))
  let assert Ok(comic) =
    list.find(news(ctx), fn(item) { item.title == Some("Three slits") })
  assert #(comic.image, comic.text)
    == #(
      Some("https://images.example/slits.png"),
      Some("A third slit, at last."),
    )
  let assert Ok(Ok(found)) = db.with(ctx.database, article.find(_, "1012"))
  assert #(found.full_text, found.summary) == #(None, None)

  // Not even when an older version did.
  let assert Ok(Nil) = {
    use conn <- db.with(ctx.database)
    let page = article.Extracted("<p>Best viewed in a browser.</p>")
    use Nil <- result.try(article.save_extraction(conn, "1012", page))
    article.save_summary(conn, "1012", Some("A page about browsers."))
  }
  let session = support.sign_up(ctx)
  let page =
    handle(get("/articles/1012") |> as_owner(session), ctx)
    |> simulate.read_body
  assert string.contains(page, "slits.png")
  assert string.contains(page, "A third slit, at last.</")
  assert !string.contains(page, "browser")
  assert !string.contains(page, "Sum up")
}
