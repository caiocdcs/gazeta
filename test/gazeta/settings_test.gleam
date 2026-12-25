import gazeta/settings.{Flag, Text, Whole}
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}

type Boat {
  Boat(name: String, sails: Int, motor: Bool, home: Option(String))
}

fn spec() -> settings.Spec(Boat) {
  use name <- settings.required("name", settings.text(), "")
  use sails <- settings.default("sails", settings.whole(), "", "2")
  use motor <- settings.default("motor", settings.flag(), "", "false")
  use home <- settings.optional("home", settings.url(), "")
  settings.done(Boat(name:, sails:, motor:, home:))
}

fn read(values) {
  settings.read(spec(), dict.from_list(values))
}

pub fn values_become_a_record_test() {
  assert read([#("name", Text("Ida"))]) == Ok(Boat("Ida", 2, False, None))
  assert read([
      #("name", Text("Ida")),
      #("sails", Text(" 3 ")),
      #("motor", Flag(True)),
      #("home", Text("https://a.example")),
    ])
    == Ok(Boat("Ida", 3, True, Some("https://a.example")))
}

pub fn every_problem_is_reported_test() {
  let assert Error(problems) =
    read([#("sails", Text("many")), #("motor", Whole(3)), #("oars", Whole(2))])
  assert list.map(problems, settings.describe)
    == [
      "oars: there is no such setting",
      "name: is required",
      "sails: must be a whole number",
      "motor: must be true or false",
    ]
}

pub fn a_spec_describes_its_form_test() {
  assert list.map(settings.fields(spec()), fn(field) {
      #(field.key, field.default, field.required)
    })
    == [
      #("name", "", True),
      #("sails", "2", False),
      #("motor", "false", False),
      #("home", "", False),
    ]
}

pub fn merging_goes_key_by_key_test() {
  let under =
    dict.new()
    |> settings.set(["a", "x"], Whole(1))
    |> settings.set(["a", "y"], Whole(2))
  let over = settings.set(dict.new(), ["a", "y"], Whole(3))
  let merged = settings.merge(under, over)
  assert settings.get(merged, ["a", "x"]) == Ok(Whole(1))
  assert settings.get(merged, ["a", "y"]) == Ok(Whole(3))
  assert settings.get(merged, ["a", "z"]) == Error(Nil)
}
