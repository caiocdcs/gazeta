//// Where settings come from. Later wins: defaults, then what was saved in
//// the UI, then the config file, then `GAZETA_*` environment variables.
//// Whatever the file or the environment sets is locked in the UI.

import envoy
import gazeta/ai.{type Ai}
import gazeta/clock
import gazeta/db
import gazeta/extract.{type Extract}
import gazeta/greader
import gazeta/log
import gazeta/ntfy.{type Ntfy}
import gazeta/panel.{type Collect}
import gazeta/panel/registry
import gazeta/settings.{
  type Field, type Problem, type Spec, type Table, type Value, Invalid, Missing,
  Problem, Table, Text,
}
import gazeta/theme
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import gleam/time/calendar.{type DayOfWeek}
import simplifile
import sqlight.{type Connection}
import tom
import wisp

/// What is read once, at startup.
pub type Boot {
  Boot(
    listen: Listen,
    data_dir: String,
    public_url: String,
    proxy: Option(Proxy),
    log_level: wisp.LogLevel,
    /// Everything under `[settings]` in the file and the environment.
    fixed: Table,
  )
}

pub type Listen {
  Listen(address: String, port: Int)
}

/// A reverse proxy that signs people in and names them in a header.
pub type Proxy {
  Proxy(header: String, addresses: List(String))
}

/// The settings as they are now.
pub type Config {
  Config(
    fixed: Table,
    /// Both layers together, not yet read.
    all: Table,
    general: General,
    appearance: Appearance,
    /// The themes there are now.
    themes: List(String),
    reader: Option(Reader),
    extract: Extract,
    ai: Option(Ai),
    /// Where to say that an edition is out.
    ntfy: Option(Ntfy),
  )
}

pub type General {
  General(
    title: String,
    timezone: String,
    /// Minutes since midnight.
    publish_at: Int,
    layout: List(String),
    api_key: Option(String),
    /// Days until editions and articles are forgotten; never without it.
    keep_days: Option(Int),
  )
}

pub type Appearance {
  Appearance(theme: String, mode: Mode)
}

pub type Mode {
  /// Whatever the device is set to.
  System
  Light
  Dark
}

/// The feed reader to sync with.
pub type Reader {
  Reader(account: greader.Account, sync_minutes: Int)
}

pub type PanelConfig {
  PanelConfig(id: String, options: Options, source: Source)
}

/// What every panel has besides the settings of its type.
pub type Options {
  Options(
    /// The name of its type.
    kind: String,
    /// Replaces the panel's own title.
    title: Option(String),
    enabled: Bool,
    /// Weekdays it appears on; none means every day.
    days: List(DayOfWeek),
    width: Width,
  )
}

/// Narrow panels that follow each other share a row.
pub type Width {
  /// By what the panel shows.
  Automatic
  Narrow
  Wide
}

pub type Source {
  Collected(Collect)
  /// Waits for another program.
  Pushed
}

// --- What there is to set ---------------------------------------------------

fn boot_spec(fixed: Table) -> Spec(Boot) {
  use listen <- settings.default(
    "listen",
    listen_address(),
    "Address and port to listen on",
    "0.0.0.0:8000",
  )
  use data_dir <- settings.default(
    "data_dir",
    settings.text(),
    "Folder for the database",
    "data",
  )
  use public_url <- settings.default(
    "public_url",
    settings.url(),
    "Address people open in the browser",
    "http://localhost:8000",
  )
  use proxy_header <- settings.optional(
    "proxy_header",
    settings.text(),
    "Header in which a reverse proxy names the signed-in user",
  )
  use addresses <- settings.default(
    "proxy_addresses",
    settings.texts(),
    "IP addresses of the proxies whose header is trusted",
    "",
  )
  use log_level <- settings.default(
    "log_level",
    settings.choice(#("info", wisp.InfoLevel), log.levels),
    "The least important messages in the log",
    "info",
  )
  let proxy =
    option.map(proxy_header, fn(header) {
      Proxy(header: string.lowercase(header), addresses:)
    })
  settings.done(Boot(
    listen:,
    data_dir:,
    public_url:,
    proxy:,
    log_level:,
    fixed:,
  ))
}

fn listen_address() -> settings.Kind(Listen) {
  use text <- settings.refine(settings.text(), Listen("", 0))
  let parts = string.split(text, ":") |> list.reverse
  case parts {
    [port, ..address] if address != [] -> {
      let address =
        list.reverse(address)
        |> string.join(":")
        |> string.replace("[", "")
        |> string.replace("]", "")
      case int.parse(port) {
        Ok(port) if port > 0 && port < 65_536 && address != "" ->
          Ok(Listen(address:, port:))
        _ -> Error(Nil)
      }
    }
    _ -> Error(Nil)
  }
  |> result.replace_error("must be an address and port such as 0.0.0.0:8000")
}

pub fn general_spec() -> Spec(General) {
  use title <- settings.default(
    "title",
    settings.text(),
    "Name at the top of the page",
    "Gazeta",
  )
  use timezone <- settings.default(
    "timezone",
    timezone(),
    "Such as Europe/Paris",
    "UTC",
  )
  use publish_at <- settings.default(
    "publish_at",
    settings.time_of_day(),
    "When the day's edition is made",
    "06:30",
  )
  use layout <- settings.default(
    "layout",
    settings.texts(),
    "Panel ids in order; the others follow",
    "",
  )
  use api_key <- settings.optional(
    "api_key",
    api_key(),
    "Lets programs push panels; the API is off without one",
  )
  use keep_days <- settings.optional(
    "keep_days",
    settings.at_least(90),
    "Days to keep editions and articles, 90 or more; empty keeps them for good. Saved articles always stay",
  )
  settings.done(General(
    title:,
    timezone:,
    publish_at:,
    layout:,
    api_key:,
    keep_days:,
  ))
}

pub fn appearance_spec(themes: List(String)) -> Spec(Appearance) {
  let others =
    list.filter(themes, fn(name) { name != theme.default })
    |> list.map(fn(name) { #(name, name) })
  use theme <- settings.default(
    "theme",
    settings.choice(#(theme.default, theme.default), others),
    "How the paper looks",
    theme.default,
  )
  use mode <- settings.default(
    "mode",
    settings.choice(#("system", System), [#("light", Light), #("dark", Dark)]),
    "Light, dark, or what each device is set to",
    "system",
  )
  settings.done(Appearance(theme:, mode:))
}

pub fn mode_name(mode: Mode) -> String {
  case mode {
    System -> "system"
    Light -> "light"
    Dark -> "dark"
  }
}

pub fn parse_mode(name: String) -> Result(Mode, Nil) {
  list.find([System, Light, Dark], fn(mode) { mode_name(mode) == name })
}

fn timezone() -> settings.Kind(String) {
  use name <- settings.refine(settings.text(), "UTC")
  case clock.is_zone(name) {
    True -> Ok(name)
    False -> Error("is not a known time zone")
  }
}

/// Long enough that guessing is hopeless.
fn api_key() -> settings.Kind(String) {
  use key <- settings.refine(settings.secret(), "")
  case string.length(key) >= 24 {
    True -> Ok(key)
    False ->
      Error(
        "needs at least 24 characters, such as `openssl rand -hex 24` gives",
      )
  }
}

/// Without an address there is no reader.
pub fn reader_spec() -> Spec(Option(Reader)) {
  use url <- settings.optional(
    "url",
    settings.url(),
    "Google Reader API address, such as https://rss.example.org/api/greader.php",
  )
  use user <- settings.default("user", settings.text(), "Your user there", "")
  use password <- settings.default(
    "password",
    settings.secret(),
    "The API password, which FreshRSS keeps apart from your own",
    "",
  )
  use sync_minutes <- settings.default(
    "sync_minutes",
    settings.at_least(1),
    "Minutes between syncs",
    "15",
  )
  settings.done(
    option.map(url, fn(url) {
      Reader(
        greader.Account(url: ai.trim_slash(url), user:, password:),
        sync_minutes:,
      )
    }),
  )
}

fn options_spec() -> Spec(Options) {
  let names = list.map(registry.all(), panel.name)
  use kind <- settings.required(
    "type",
    settings.choice(
      #("push", "push"),
      list.map(names, fn(name) { #(name, name) }),
    ),
    "What makes the panel; push waits for another program",
  )
  use title <- settings.optional(
    "title",
    settings.text(),
    "Replaces the panel's own title",
  )
  use enabled <- settings.default(
    "enabled",
    settings.flag(),
    "Whether it appears in the edition",
    "true",
  )
  use days <- settings.default(
    "days",
    weekdays(),
    "Weekdays it appears on, such as mon, fri; empty is every day",
    "",
  )
  use width <- settings.default(
    "width",
    settings.choice(#("auto", Automatic), [
      #("narrow", Narrow),
      #("wide", Wide),
    ]),
    "Narrow panels that follow each other share a row",
    "auto",
  )
  settings.done(Options(kind:, title:, enabled:, days:, width:))
}

fn weekdays() -> settings.Kind(List(DayOfWeek)) {
  use names <- settings.refine(settings.texts(), [])
  list.try_map(names, clock.parse_weekday)
  |> result.replace_error("must be any of mon, tue, wed, thu, fri, sat, sun")
}

/// The spec of a panel, by its `type`. An unknown or missing type still
/// gives one, which then reports it.
pub fn panel_spec(values: Table) -> Spec(#(Options, Source)) {
  let source = case dict.get(values, "type") {
    Ok(Text(name)) ->
      case registry.find(name) {
        Ok(panel_type) -> settings.map(panel.spec(panel_type), Collected)
        Error(Nil) -> settings.done(Pushed)
      }
    _ -> settings.done(Pushed)
  }
  settings.both(options_spec(), source)
}

// --- Startup ----------------------------------------------------------------

/// Reads the config file, `GAZETA_CONFIG` or `gazeta.toml` when there is
/// one, and the environment.
pub fn load() -> Result(Boot, List(String)) {
  let env = envoy.all()
  use file <- result.try(case dict.get(env, "GAZETA_CONFIG") {
    Ok(path) -> read(path)
    Error(Nil) ->
      case simplifile.is_file("gazeta.toml") {
        Ok(True) -> read("gazeta.toml")
        _ -> Ok("")
      }
  })
  boot(file, env) |> result.map_error(list.map(_, settings.describe))
}

fn read(path: String) -> Result(String, List(String)) {
  simplifile.read(path)
  |> result.map_error(fn(error) {
    [path <> ": " <> simplifile.describe_error(error)]
  })
}

/// Builds the startup configuration from the file's text and the
/// environment, or lists everything wrong with them.
pub fn boot(
  file: String,
  env: Dict(String, String),
) -> Result(Boot, List(Problem)) {
  use document <- result.try(
    tom.parse(file)
    |> result.map_error(fn(error) {
      [Problem(["config file"], Invalid(describe_toml_error(error)))]
    }),
  )
  use file <- result.try(from_toml(document, []))
  let everything = settings.merge(file, from_environment(env))
  let fixed = settings.table(everything, "settings")
  let boot =
    settings.read(boot_spec(fixed), dict.delete(everything, "settings"))
  let themes = case boot {
    Ok(boot) -> theme.all(theme.folders(boot.data_dir))
    // The folder is unknown; what is wrong with the rest is told anyway.
    Error(_) -> [theme.default]
  }
  case boot, problems(fixed, themes) {
    Ok(boot), [] -> Ok(boot)
    Ok(_), problems -> Error(problems)
    Error(problems), others -> Error(list.append(problems, others))
  }
}

/// `GAZETA_SETTINGS__AI__URL=x` sets `settings.ai.url`.
fn from_environment(env: Dict(String, String)) -> Table {
  use table, name, value <- dict.fold(env, dict.new())
  case name {
    "GAZETA_CONFIG" -> table
    "GAZETA_" <> name -> {
      let path = string.lowercase(name) |> string.split("__")
      settings.set(table, path, Text(value))
    }
    _ -> table
  }
}

fn from_toml(
  document: Dict(String, tom.Toml),
  path: List(String),
) -> Result(Table, List(Problem)) {
  dict.to_list(document)
  |> list.try_map(fn(entry) {
    let #(key, value) = entry
    use value <- result.map(from_toml_value(value, list.append(path, [key])))
    #(key, value)
  })
  |> result.map(dict.from_list)
}

fn from_toml_value(
  value: tom.Toml,
  path: List(String),
) -> Result(Value, List(Problem)) {
  case value {
    tom.String(text) -> Ok(Text(text))
    tom.Int(number) -> Ok(settings.Whole(number))
    tom.Float(number) -> Ok(settings.Decimal(number))
    tom.Bool(flag) -> Ok(settings.Flag(flag))
    tom.Array(items) ->
      list.try_map(items, from_toml_value(_, path))
      |> result.map(settings.Many)
    tom.Table(inner) | tom.InlineTable(inner) ->
      from_toml(inner, path) |> result.map(Table)
    tom.Time(_) | tom.Date(_) | tom.DateTime(..) ->
      Error([Problem(path, Invalid("dates and times must be in quotes"))])
    tom.ArrayOfTables(_) | tom.Infinity(_) | tom.Nan(_) ->
      Error([Problem(path, Invalid("this kind of value is not supported"))])
  }
}

fn describe_toml_error(error: tom.ParseError) -> String {
  case error {
    tom.Unexpected(got:, expected:) ->
      "not valid TOML: expected " <> expected <> ", found " <> got
    tom.KeyAlreadyInUse(key:) -> string.join(key, ".") <> " is set twice"
  }
}

/// What is wrong with the fixed settings. A missing one is not reported: the
/// UI may still provide it, and the status page shows it.
fn problems(fixed: Table, themes: List(String)) -> List(Problem) {
  let sections = [
    #("appearance", problems_of(appearance_spec(themes), _, [])),
    #("reader", problems_of(reader_spec(), _, [])),
    #("extract", problems_of(extract.spec(), _, [])),
    #("ai", ai.problems),
    #("notify", problems_of(ntfy.spec(), _, [])),
  ]
  let general =
    dict.drop(fixed, ["panels", ..list.map(sections, pair.first)])
    |> problems_of(general_spec(), _, ["settings"])
  let in_sections =
    list.flat_map(sections, fn(entry) { section(fixed, entry.0, entry.1) })
  let panels = case dict.get(fixed, "panels") {
    Error(Nil) -> []
    Ok(Table(panels)) ->
      list.flat_map(sorted(panels), fn(entry) {
        let #(id, values) = entry
        let path = ["settings", "panels", id]
        case panel.valid_id(id), values {
          False, _ -> [
            Problem(path, Invalid("ids use only a-z, 0-9, - and _, 40 at most")),
          ]
          True, Table(values) -> problems_of(panel_spec(values), values, path)
          True, _ -> [Problem(path, Invalid("must be a table"))]
        }
      })
    Ok(_) -> [Problem(["settings", "panels"], Invalid("must be a table"))]
  }
  list.flatten([general, in_sections, panels])
}

/// The problems of one table under `settings`.
fn section(
  fixed: Table,
  name: String,
  problems: fn(Table) -> List(Problem),
) -> List(Problem) {
  let path = ["settings", name]
  case dict.get(fixed, name) {
    Error(Nil) -> []
    Ok(Table(values)) ->
      list.map(problems(values), fn(problem) {
        Problem(..problem, path: list.append(path, problem.path))
      })
    Ok(_) -> [Problem(path, Invalid("must be a table"))]
  }
}

fn problems_of(
  spec: Spec(a),
  values: Table,
  path: List(String),
) -> List(Problem) {
  let has_type = dict.has_key(values, "type")
  let is_panel = list.contains(path, "panels")
  case settings.read(spec, values) {
    Ok(_) -> []
    Error(problems) ->
      list.filter(problems, fn(problem) {
        case problem.reason {
          Missing -> False
          // Which settings exist depends on a type the UI may provide.
          settings.Unknown -> has_type || !is_panel
          Invalid(_) -> True
        }
      })
      |> list.map(fn(problem) {
        Problem(..problem, path: list.append(path, problem.path))
      })
  }
}

// --- Now --------------------------------------------------------------------

pub fn current(boot: Boot, conn: Connection) -> Result(Config, sqlight.Error) {
  let row = {
    use path <- decode.field(0, decode.string)
    use value <- decode.field(1, decode.string)
    decode.success(#(string.split(path, "."), Text(value)))
  }
  sqlight.query(
    "SELECT path, value FROM settings",
    on: conn,
    with: [],
    expecting: row,
  )
  |> result.map(
    list.fold(_, dict.new(), fn(saved, row) {
      settings.set(saved, row.0, row.1)
    }),
  )
  |> result.map(from_layers(boot, _))
}

pub fn from_layers(boot: Boot, saved: Table) -> Config {
  let Boot(fixed:, data_dir:, ..) = boot
  let themes = theme.all(theme.folders(data_dir))
  let all = settings.merge(saved, fixed)
  // Lenient: something saved by another version must not stop the app.
  Config(
    fixed:,
    all:,
    general: settings.read_leniently(general_spec(), all),
    reader: settings.read_leniently(
      reader_spec(),
      settings.table(all, "reader"),
    ),
    appearance: settings.read_leniently(
      appearance_spec(themes),
      settings.table(all, "appearance"),
    ),
    themes:,
    extract: settings.read_leniently(
      extract.spec(),
      settings.table(all, "extract"),
    ),
    ai: ai.from_settings(settings.table(all, "ai")),
    ntfy: settings.read_leniently(ntfy.spec(), settings.table(all, "notify")),
  )
}

/// Whether the file or the environment sets this, so the UI can't.
pub fn is_locked(config: Config, path: List(String)) -> Bool {
  settings.get(config.fixed, path) |> result.is_ok
}

/// Every declared panel by id.
pub fn panels(
  config: Config,
) -> List(#(String, Result(PanelConfig, List(Problem)))) {
  use #(id, value) <- list.map(sorted(settings.table(config.all, "panels")))
  let values = case value {
    Table(values) -> values
    _ -> dict.new()
  }
  let panel = {
    use #(options, source) <- result.map(settings.read(
      panel_spec(values),
      values,
    ))
    PanelConfig(id:, options:, source:)
  }
  #(id, panel)
}

pub fn panel(
  config: Config,
  id: String,
) -> Result(Result(PanelConfig, List(Problem)), Nil) {
  list.key_find(panels(config), id)
}

fn sorted(table: Table) -> List(#(String, Value)) {
  dict.to_list(table) |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
}

// --- Saving from the UI -----------------------------------------------------

/// Checks a form as a whole before saving any of it. Locked settings are
/// left out, a blank secret keeps the saved one, and any other blank field
/// goes back to its default.
pub fn save_form(
  conn: Connection,
  config: Config,
  path: List(String),
  fields: List(Field),
  form: List(#(String, String)),
) -> Result(Result(Nil, sqlight.Error), List(Problem)) {
  let entered =
    list.filter_map(fields, fn(field) {
      use text <- result.try(list.key_find(form, field.key))
      let locked = is_locked(config, list.append(path, [field.key]))
      case locked, string.trim(text), field.input {
        True, _, _ | False, "", settings.SecretInput -> Error(Nil)
        False, "", _ -> Ok(#(field, None))
        False, text, _ -> Ok(#(field, Some(text)))
      }
    })
  let problems =
    list.filter_map(entered, fn(entry) {
      let #(field, text) = entry
      case option.map(text, fn(text) { field.check(Text(text)) }) {
        Some(Error(message)) -> Ok(Problem([field.key], Invalid(message)))
        Some(Ok(Nil)) | None -> Error(Nil)
      }
    })
  case problems {
    [] ->
      list.map(entered, fn(entry) { #({ entry.0 }.key, entry.1) })
      |> save(conn, path, _)
      |> Ok
    _ -> Error(problems)
  }
}

/// Saves settings under `path`; `None` removes one.
pub fn save(
  conn: Connection,
  path: List(String),
  changes: List(#(String, Option(String))),
) -> Result(Nil, sqlight.Error) {
  use <- db.write_transaction(conn)
  use #(key, value) <- list.try_each(changes)
  let path = sqlight.text(string.join(list.append(path, [key]), "."))
  case value {
    None -> db.run(conn, "DELETE FROM settings WHERE path = ?", [path])
    Some(value) ->
      db.run(
        conn,
        "INSERT INTO settings (path, value) VALUES (?, ?)
         ON CONFLICT (path) DO UPDATE SET value = excluded.value",
        [path, sqlight.text(value)],
      )
  }
}

/// Forgets everything saved for a panel.
pub fn remove_panel(
  conn: Connection,
  id: String,
) -> Result(Nil, sqlight.Error) {
  let prefix = "panels." <> id <> "."
  db.run(conn, "DELETE FROM settings WHERE substr(path, 1, ?) = ?", [
    sqlight.int(string.length(prefix)),
    sqlight.text(prefix),
  ])
}
