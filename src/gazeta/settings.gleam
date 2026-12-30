//// Settings, described once and read into typed values.
////
//// A `Spec` works like a decoder: it lists the settings something needs and
//// builds a value from them. The same description draws the settings form,
//// so the two can't drift apart.
////
//// ```gleam
//// pub fn spec() -> Spec(Tides) {
////   use port <- settings.required("port", settings.text(), "Such as Brest")
////   use days <- settings.default("days", settings.whole(), "How many", 1)
////   settings.done(Tides(port:, days:))
//// }
//// ```
////
//// As with decoders, the function after `use` also runs with placeholder
//// values, so it must only build the result.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/float
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

// --- Raw values -------------------------------------------------------------

/// A setting as written down, before a `Spec` gives it meaning.
pub type Value {
  Text(String)
  Whole(Int)
  Decimal(Float)
  Flag(Bool)
  Many(List(Value))
  Table(Table)
}

pub type Table =
  Dict(String, Value)

/// How a value is written in a form or the environment.
pub fn to_text(value: Value) -> String {
  case value {
    Text(text) -> text
    Whole(number) -> int.to_string(number)
    Decimal(number) -> float.to_string(number)
    Flag(True) -> "true"
    Flag(False) -> "false"
    Many(items) -> list.map(items, to_text) |> string.join(", ")
    Table(_) -> ""
  }
}

/// Lays `over` on top of `under`: tables merge key by key, anything else
/// is replaced.
pub fn merge(under: Table, over: Table) -> Table {
  dict.combine(under, over, fn(under, over) {
    case under, over {
      Table(under), Table(over) -> Table(merge(under, over))
      _, _ -> over
    }
  })
}

pub fn get(values: Table, path: List(String)) -> Result(Value, Nil) {
  case path {
    [] -> Error(Nil)
    [key] -> dict.get(values, key)
    [key, ..rest] -> get(table(values, key), rest)
  }
}

pub fn set(values: Table, path: List(String), value: Value) -> Table {
  case path {
    [] -> values
    [key] -> dict.insert(values, key, value)
    [key, ..rest] ->
      dict.insert(values, key, Table(set(table(values, key), rest, value)))
  }
}

/// The table at `key`; empty when there is none.
pub fn table(values: Table, key: String) -> Table {
  case dict.get(values, key) {
    Ok(Table(inner)) -> inner
    _ -> dict.new()
  }
}

// --- Problems ---------------------------------------------------------------

pub type Problem {
  Problem(path: List(String), reason: Reason)
}

pub type Reason {
  Missing
  Unknown
  Invalid(String)
}

pub fn describe(problem: Problem) -> String {
  string.join(problem.path, ".")
  <> ": "
  <> case problem.reason {
    Missing -> "is required"
    Unknown -> "there is no such setting"
    Invalid(message) -> message
  }
}

// --- Kinds ------------------------------------------------------------------

/// What one setting holds: how to read it, and which input edits it. Text is
/// accepted for every kind, since the environment and forms give nothing else.
pub opaque type Kind(a) {
  Kind(input: Input, placeholder: a, read: fn(Value) -> Result(a, String))
}

pub type Input {
  TextInput
  LongTextInput
  SecretInput
  UrlInput
  NumberInput
  TimeInput
  ChoiceInput(List(String))
}

pub fn text() -> Kind(String) {
  Kind(TextInput, "", read_text)
}

/// Text over several lines, such as a prompt.
pub fn long_text() -> Kind(String) {
  Kind(LongTextInput, "", read_text)
}

/// Text that is never shown again once saved.
pub fn secret() -> Kind(String) {
  Kind(SecretInput, "", read_text)
}

fn read_text(value: Value) -> Result(String, String) {
  case value {
    Text(text) -> Ok(text)
    // Such as a password made of digits.
    Whole(number) -> Ok(int.to_string(number))
    _ -> Error("must be a text")
  }
}

/// An http(s) address.
pub fn url() -> Kind(String) {
  Kind(UrlInput, "", fn(value) {
    case value {
      Text(url) ->
        case is_http_url(url) {
          True -> Ok(url)
          False -> Error("must be an http:// or https:// address")
        }
      _ -> Error("must be an http:// or https:// address")
    }
  })
}

pub fn is_http_url(url: String) -> Bool {
  case uri.parse(url) {
    Ok(uri.Uri(scheme: Some("http"), host: Some(host), ..))
    | Ok(uri.Uri(scheme: Some("https"), host: Some(host), ..)) -> host != ""
    _ -> False
  }
}

pub fn whole() -> Kind(Int) {
  Kind(NumberInput, 0, fn(value) {
    case value {
      Whole(number) -> Ok(number)
      Text(text) -> int.parse(string.trim(text))
      _ -> Error(Nil)
    }
    |> result.replace_error("must be a whole number")
  })
}

pub fn at_least(minimum: Int) -> Kind(Int) {
  use number <- refine(whole(), minimum)
  case number >= minimum {
    True -> Ok(number)
    False -> Error("must be " <> int.to_string(minimum) <> " or more")
  }
}

/// The members of a JSON object, or of a table in the config file.
pub fn json_object() -> Kind(List(#(String, Json))) {
  Kind(LongTextInput, [], fn(value) {
    case value {
      Table(values) -> Ok(list.map(dict.to_list(values), pair_to_json))
      Text(text) ->
        json.parse(text, decode.dict(decode.string, json_decoder()))
        |> result.map(dict.to_list)
        |> result.replace_error(Nil)
      _ -> Error(Nil)
    }
    |> result.replace_error("must be a JSON object")
  })
}

fn pair_to_json(pair: #(String, Value)) -> #(String, Json) {
  #(pair.0, to_json(pair.1))
}

fn to_json(value: Value) -> Json {
  case value {
    Text(text) -> json.string(text)
    Whole(number) -> json.int(number)
    Decimal(number) -> json.float(number)
    Flag(flag) -> json.bool(flag)
    Many(items) -> json.array(items, to_json)
    Table(values) -> json.object(list.map(dict.to_list(values), pair_to_json))
  }
}

fn json_decoder() -> Decoder(Json) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, json.string), [
    decode.map(decode.int, json.int),
    decode.map(decode.float, json.float),
    decode.map(decode.bool, json.bool),
    decode.map(decode.list(json_decoder()), json.preprocessed_array),
    decode.map(decode.dict(decode.string, json_decoder()), fn(members) {
      json.object(dict.to_list(members))
    }),
    decode.success(json.null()),
  ])
}

pub fn decimal() -> Kind(Float) {
  Kind(TextInput, 0.0, fn(value) {
    case value {
      Decimal(number) -> Ok(number)
      Whole(number) -> Ok(int.to_float(number))
      Text(text) -> {
        let text = string.trim(text)
        use Nil <- result.try_recover(float.parse(text))
        int.parse(text) |> result.map(int.to_float)
      }
      _ -> Error(Nil)
    }
    |> result.replace_error("must be a number")
  })
}

pub fn flag() -> Kind(Bool) {
  Kind(ChoiceInput(["true", "false"]), False, fn(value) {
    case value {
      Flag(flag) -> Ok(flag)
      Text("true") | Text("1") -> Ok(True)
      Text("false") | Text("0") -> Ok(False)
      _ -> Error("must be true or false")
    }
  })
}

/// One of a few names, each standing for a value.
pub fn choice(first: #(String, a), others: List(#(String, a))) -> Kind(a) {
  let choices = [first, ..others]
  let names = list.map(choices, fn(choice) { choice.0 })
  Kind(ChoiceInput(names), first.1, fn(value) {
    case value {
      Text(name) -> list.key_find(choices, name)
      _ -> Error(Nil)
    }
    |> result.replace_error("must be one of " <> string.join(names, ", "))
  })
}

/// Several texts; separated by commas in forms and the environment.
pub fn texts() -> Kind(List(String)) {
  Kind(TextInput, [], fn(value) {
    case value {
      Many(items) ->
        list.try_map(items, read_text)
        |> result.replace_error("must be a list of texts")
      Text(text) ->
        string.split(text, ",")
        |> list.map(string.trim)
        |> list.filter(fn(item) { item != "" })
        |> Ok
      _ -> Error("must be a list of texts")
    }
  })
}

/// Several http(s) addresses.
pub fn urls() -> Kind(List(String)) {
  use urls <- refine(texts(), [])
  case urls != [] && list.all(urls, is_http_url) {
    True -> Ok(urls)
    False -> Error("must be addresses that start with https:// or http://")
  }
}

/// `06:30`, read as minutes since midnight.
pub fn time_of_day() -> Kind(Int) {
  Kind(TimeInput, 0, fn(value) {
    case value {
      Text(text) -> parse_time(text)
      _ -> Error(Nil)
    }
    |> result.replace_error("must be a time such as 06:30")
  })
}

fn parse_time(text: String) -> Result(Int, Nil) {
  use #(hours, minutes) <- result.try(string.split_once(text, ":"))
  use <- bool.guard(string.length(minutes) != 2, Error(Nil))
  use hours <- result.try(int.parse(hours))
  use minutes <- result.try(int.parse(minutes))
  case hours >= 0 && hours < 24 && minutes >= 0 && minutes < 60 {
    True -> Ok(hours * 60 + minutes)
    False -> Error(Nil)
  }
}

/// Narrows a kind: `parse` turns what was read into something more precise,
/// or says what is wrong with it.
pub fn refine(
  kind: Kind(a),
  placeholder: b,
  parse: fn(a) -> Result(b, String),
) -> Kind(b) {
  Kind(input: kind.input, placeholder:, read: fn(value) {
    kind.read(value) |> result.try(parse)
  })
}

// --- Specs ------------------------------------------------------------------

/// The settings something needs, and how they make an `a`.
pub opaque type Spec(a) {
  Spec(fields: List(Field), read: fn(Table) -> #(a, List(Problem)))
}

/// What a form needs to know about one setting.
pub type Field {
  Field(
    key: String,
    help: String,
    input: Input,
    /// Shown when nothing is set.
    default: String,
    required: Bool,
    check: fn(Value) -> Result(Nil, String),
  )
}

pub fn done(value: a) -> Spec(a) {
  Spec(fields: [], read: fn(_) { #(value, []) })
}

pub fn required(
  key: String,
  kind: Kind(a),
  help: String,
  next: fn(a) -> Spec(b),
) -> Spec(b) {
  let field = field(key, kind, help, "", True)
  setting(field, kind.read, kind.placeholder, [Problem([key], Missing)], next)
}

/// A setting that may be left out.
pub fn optional(
  key: String,
  kind: Kind(a),
  help: String,
  next: fn(Option(a)) -> Spec(b),
) -> Spec(b) {
  let read = fn(value) { kind.read(value) |> result.map(Some) }
  setting(field(key, kind, help, "", False), read, None, [], next)
}

/// A setting with a default, written the way a person would.
pub fn default(
  key: String,
  kind: Kind(a),
  help: String,
  default: String,
  next: fn(a) -> Spec(b),
) -> Spec(b) {
  let #(value, problems) = case kind.read(Text(default)) {
    Ok(value) -> #(value, [])
    Error(message) -> #(kind.placeholder, [Problem([key], Invalid(message))])
  }
  setting(
    field(key, kind, help, default, False),
    kind.read,
    value,
    problems,
    next,
  )
}

fn field(
  key: String,
  kind: Kind(a),
  help: String,
  default: String,
  required: Bool,
) -> Field {
  let check = fn(value) { kind.read(value) |> result.replace(Nil) }
  Field(key:, help:, input: kind.input, default:, required:, check:)
}

/// Reads one setting and carries on with the rest, so that every problem
/// gets reported and not only the first. `absent` and `problems` are for
/// when it isn't set.
fn setting(
  field: Field,
  read: fn(Value) -> Result(a, String),
  absent: a,
  problems: List(Problem),
  next: fn(a) -> Spec(b),
) -> Spec(b) {
  Spec(fields: [field, ..next(absent).fields], read: fn(values) {
    let #(value, found) = case dict.get(values, field.key) {
      Error(Nil) -> #(absent, problems)
      Ok(value) ->
        case read(value) {
          Ok(value) -> #(value, [])
          Error(message) -> #(absent, [Problem([field.key], Invalid(message))])
        }
    }
    let #(built, others) = next(value).read(values)
    #(built, list.append(found, others))
  })
}

pub fn map(spec: Spec(a), with: fn(a) -> b) -> Spec(b) {
  Spec(fields: spec.fields, read: fn(values) {
    let #(value, problems) = spec.read(values)
    #(with(value), problems)
  })
}

/// Both specs, over the same table.
pub fn both(first: Spec(a), second: Spec(b)) -> Spec(#(a, b)) {
  Spec(fields: list.append(first.fields, second.fields), read: fn(values) {
    let #(a, problems) = first.read(values)
    let #(b, others) = second.read(values)
    #(#(a, b), list.append(problems, others))
  })
}

pub fn fields(spec: Spec(a)) -> List(Field) {
  spec.fields
}

/// Reads a table, or lists everything wrong with it, unknown keys first.
pub fn read(spec: Spec(a), values: Table) -> Result(a, List(Problem)) {
  let known = list.map(spec.fields, fn(field) { field.key })
  let unknown =
    dict.keys(dict.drop(values, known))
    |> list.sort(string.compare)
    |> list.map(fn(key) { Problem([key], Unknown) })
  let #(value, problems) = spec.read(values)
  case list.append(unknown, problems) {
    [] -> Ok(value)
    problems -> Error(problems)
  }
}

/// Reads what it can and falls back to defaults for the rest.
pub fn read_leniently(spec: Spec(a), values: Table) -> a {
  spec.read(values).0
}
