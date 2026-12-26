import gazeta/config
import gazeta/settings.{Many, Text}
import gleam/dict
import gleam/list
import gleam/option.{None}
import gleam/time/calendar
import simplifile

fn boot(file, env) {
  config.boot(file, dict.from_list(env))
}

fn problems(file, env) {
  let assert Error(problems) = boot(file, env)
  list.map(problems, settings.describe)
}

pub fn every_key_is_optional_test() {
  let assert Ok(boot) = boot("", [])
  assert boot.listen == config.Listen("0.0.0.0", 8000)
  assert boot.proxy == None
}

pub fn the_example_file_is_valid_test() {
  let assert Ok(file) = simplifile.read("gazeta.example.toml")
  let assert Ok(_) = boot(file, [])
  // Uncommented, except prose: every documented key exists.
  let assert Ok(demo) = simplifile.read("examples/demo.toml")
  let assert Ok(_) = boot(demo, [])
}

pub fn the_environment_wins_over_the_file_test() {
  let assert Ok(boot) =
    boot("listen = \"127.0.0.1:1\"\n[settings]\ntitle = \"File\"", [
      #("GAZETA_LISTEN", "[::1]:9000"),
      #("GAZETA_SETTINGS__TITLE", "Env"),
      #("UNRELATED", "x"),
    ])
  assert boot.listen == config.Listen("::1", 9000)
  let config = config.from_layers(boot, dict.new())
  assert config.general.title == "Env"
}

pub fn the_file_wins_over_the_ui_and_locks_test() {
  let assert Ok(boot) = boot("[settings]\ntitle = \"File\"", [])
  let saved =
    dict.from_list([
      #("title", Text("Saved")),
      #("publish_at", Text("07:15")),
    ])
  let config = config.from_layers(boot, saved)
  assert config.general.title == "File"
  assert config.general.publish_at == 435
  assert config.is_locked(config, ["title"])
  assert !config.is_locked(config, ["publish_at"])
}

pub fn one_panel_can_come_from_every_layer_test() {
  let assert Ok(boot) =
    boot("[settings.panels.sky]\ntype = \"weather\"\nlatitude = 1", [
      #("GAZETA_SETTINGS__PANELS__SKY__LONGITUDE", "2.5"),
    ])
  let saved =
    settings.set(dict.new(), ["panels", "sky", "days"], Many([Text("mon")]))
  let config = config.from_layers(boot, saved)
  let assert Ok(Ok(sky)) = config.panel(config, "sky")
  assert sky.options.kind == "weather"
  assert sky.options.days == [calendar.Monday]
}

pub fn bad_settings_are_named_test() {
  assert problems("lisen = \"x\"", []) == ["lisen: there is no such setting"]
  assert problems("[settings]\ntimezone = \"Mars/Base\"", [])
    == ["settings.timezone: is not a known time zone"]
  assert problems("", [#("GAZETA_SETTINGS__PUBLISH_AT", "25:00")])
    == ["settings.publish_at: must be a time such as 06:30"]
  let assert ["settings.panels.a.type: must be one of push, " <> _] =
    problems("[settings.panels.a]\ntype = \"wether\"", [])
  assert problems("[settings.panels.a]\ntype = \"words\"\nlanguages = []", [])
    == ["settings.panels.a.languages: must name at least one language"]
  assert problems(
      "[settings.panels.a]\ntype = \"words\"\nlanguages = [\"Italian: Z9\"]",
      [],
    )
    == [
      "settings.panels.a.languages: has a level that is none of A1, A2, B1, B2, C1, C2",
    ]
  assert problems("[settings.panels.a]\ntype = \"http\"\nurl = \"ftp://x\"", [])
    == [
      "settings.panels.a.url: must be an http:// or https:// address",
    ]
  assert problems(
      "[settings.panels.a]\ntype = \"push\"\ndays = [\"monday\"]",
      [],
    )
    == [
      "settings.panels.a.days: must be any of mon, tue, wed, thu, fri, sat, sun",
    ]
}

pub fn a_missing_required_setting_is_not_fatal_test() {
  let assert Ok(boot) = boot("[settings.panels.sky]\ntype = \"weather\"", [])
  let config = config.from_layers(boot, dict.new())
  let assert Ok(Error(problems)) = config.panel(config, "sky")
  assert list.map(problems, settings.describe)
    == ["latitude: is required", "longitude: is required"]
}

pub fn a_short_api_key_is_refused_test() {
  let assert [_] = problems("", [#("GAZETA_SETTINGS__API_KEY", "hunter2")])
}
