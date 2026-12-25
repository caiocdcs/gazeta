//// A form for any list of settings, drawn from their description. What the
//// file or the environment sets is shown but can't be changed.

import gazeta/config.{type Config}
import gazeta/settings.{
  type Field, type Value, ChoiceInput, LongTextInput, NumberInput, SecretInput,
  TextInput, TimeInput, UrlInput,
}
import gleam/list
import gleam/option.{type Option, None}
import gleam/string
import lustre/attribute.{attribute as attr}
import lustre/element.{type Element}
import lustre/element/html

/// Posts to `action` what is set under `path`.
pub fn view(
  config: Config,
  action: String,
  path: List(String),
  fields: List(Field),
) -> Element(a) {
  html.form(
    [attribute.method("post"), attribute.action(action)],
    list.append(
      list.map(fields, fn(field) {
        field_view(
          field,
          settings.get(config.all, list.append(path, [field.key]))
            |> option.from_result,
          config.is_locked(config, list.append(path, [field.key])),
        )
      }),
      [html.button([], [html.text("Save")])],
    ),
  )
}

fn field_view(field: Field, value: Option(Value), locked: Bool) -> Element(a) {
  let current = option.map(value, settings.to_text) |> option.unwrap("")
  let is_saved_secret = field.input == SecretInput && value != None
  let common = [
    attribute.name(field.key),
    attribute.disabled(locked),
    attribute.required(field.required && !is_saved_secret),
  ]
  let input = fn(kind, more) {
    html.input([
      attribute.type_(kind),
      attribute.value(current),
      attribute.placeholder(field.default),
      ..list.append(more, common)
    ])
  }
  html.label([], [
    html.text(string.replace(field.key, "_", " ") |> string.capitalise),
    case field.input {
      ChoiceInput(choices) -> choice(common, choices, current, field.default)
      LongTextInput ->
        html.textarea(
          [attribute.rows(6), attribute.placeholder(field.default), ..common],
          current,
        )
      SecretInput ->
        html.input([
          attribute.type_("password"),
          attribute.autocomplete("off"),
          attribute.placeholder(case is_saved_secret {
            True -> "Saved; leave blank to keep it"
            False -> ""
          }),
          ..common
        ])
      TextInput -> input("text", [])
      UrlInput -> input("url", [])
      NumberInput -> input("number", [attr("inputmode", "numeric")])
      // A time input shows no placeholder.
      TimeInput if current == "" ->
        html.input([
          attribute.type_("time"),
          attribute.value(field.default),
          ..common
        ])
      TimeInput -> input("time", [])
    },
    html.small([], [
      html.text(field.help),
      case locked {
        True -> html.text(". Set in the config file or the environment.")
        False -> element.none()
      },
    ]),
  ])
}

fn choice(
  common: List(attribute.Attribute(a)),
  choices: List(String),
  current: String,
  default: String,
) -> Element(a) {
  let current = case current {
    "" -> default
    _ -> current
  }
  html.select(
    common,
    list.map(choices, fn(name) {
      html.option(
        [attribute.value(name), attribute.selected(name == current)],
        name,
      )
    }),
  )
}
