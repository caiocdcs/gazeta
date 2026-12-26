import gazeta/panel.{Item, Panel}
import gazeta/web/panel_view
import gleam/bit_array
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import lustre/element

fn with_item(item: String) {
  panel.from_json("{\"title\":\"T\",\"items\":[" <> item <> "]}")
}

pub fn a_panel_survives_json_test() {
  list.each(panel.displays, fn(display) {
    let made =
      Panel("T", display, Some("https://a.example"), [
        Item(
          title: Some("a"),
          text: Some("b"),
          value: Some("c"),
          source: Some("s"),
          group: Some("g"),
          url: Some("http://b.example"),
          image: None,
          links: [panel.Link("l", "/articles/1")],
          lead: True,
        ),
      ])
    assert panel.from_json(json.to_string(panel.to_json(made))) == Ok(made)
  })
}

pub fn only_a_title_and_items_are_needed_test() {
  let assert Ok(made) = with_item("{\"text\":\"hello\",\"url\":null}")
  assert made.display == panel.Listed
  assert made.items == [Item(..panel.empty_item(), text: Some("hello"))]
}

pub fn mistakes_are_explained_test() {
  assert panel.from_json("nope") == Error("not valid JSON")
  let assert Error("title: " <> _) = panel.from_json("{\"items\":[]}")
  let assert Error("display: expected one of text" <> _) =
    panel.from_json("{\"title\":\"T\",\"display\":\"html\",\"items\":[]}")
  let assert Error("items: " <> _) =
    panel.from_json("{\"title\":\"T\",\"items\":[]}")
  let assert Error("items: " <> _) = with_item("{}")
  let assert Error("items.0.title: " <> _) = with_item("{\"title\":1}")
  let assert Error("items: " <> _) =
    with_item(string.join(list.repeat("{\"text\":\"a\"}", 301), ","))
}

pub fn links_that_could_run_code_are_refused_test() {
  list.each(
    ["javascript:alert(1)", " javascript:alert(1)", "data:text/html,x", "/x"],
    fn(url) {
      let assert Error("url: " <> _) =
        with_item("{\"text\":\"a\",\"url\":\"" <> url <> "\"}")
      let assert Error(_) = with_item("{\"image\":\"" <> url <> "\"}")
    },
  )
}

pub fn more_links_are_checked_too_test() {
  let assert Error("links: " <> _) =
    with_item(
      "{\"text\":\"a\",\"links\":[{\"title\":\"x\",\"url\":\"javascript:alert(1)\"}]}",
    )
  let assert Error("links: " <> _) =
    with_item(
      "{\"text\":\"a\",\"links\":[{\"title\":\"\",\"url\":\"https://a.example\"}]}",
    )
}

pub fn inline_images_must_be_what_they_say_test() {
  let png = bit_array.base64_encode(<<0x89, "PNG\r\n":utf8>>, True)
  let assert Ok(_) =
    with_item("{\"image\":\"data:image/png;base64," <> png <> "\"}")
  let assert Error(_) =
    with_item("{\"image\":\"data:image/jpeg;base64," <> png <> "\"}")
  let assert Error(_) =
    with_item("{\"image\":\"data:image/svg+xml;base64," <> png <> "\"}")
}

pub fn ids_test() {
  assert list.all(["a", "new-week_2"], panel.valid_id)
  assert !list.any(["", "A", "a.b", "a/b", "é"], panel.valid_id)
  assert !panel.valid_id(string.repeat("a", 41))
}

pub fn only_long_texts_fold_test() {
  let view = fn(length) {
    let item =
      panel.Item(
        ..panel.empty_item(),
        title: option.Some("Title"),
        text: option.Some(string.repeat("a", length)),
      )
    panel.Panel("News", panel.Listed, option.None, [item])
    |> panel_view.view("news", _)
    |> element.to_string
  }
  assert string.contains(view(241), "Show all")
  assert !string.contains(view(240), "Show all")
}
