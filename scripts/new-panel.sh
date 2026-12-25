#!/usr/bin/env bash
# new-panel.sh <name>: a panel type that works, ready to be changed.
set -euo pipefail
cd "$(dirname "$0")/.."

name=${1:?usage: new-panel.sh <name>}
if ! [[ $name =~ ^[a-z][a-z0-9_]*$ ]]; then
  echo "error: the name must match ^[a-z][a-z0-9_]*\$" >&2
  exit 2
fi
module=src/gazeta/panel/$name.gleam
test=test/gazeta/panel/${name}_test.gleam
registry=src/gazeta/panel/registry.gleam
if [ -e "$module" ]; then
  echo "error: $module already exists" >&2
  exit 1
fi

mkdir -p "$(dirname "$test")"
cat >"$module" <<GLEAM
//// TODO: what this panel shows and where it comes from.

import gazeta/fetch
import gazeta/panel.{type Job, type Panel, type PanelType, Item}
import gazeta/settings.{type Spec}
import gleam/option.{None, Some}
import gleam/result

type Source {
  Source(url: String)
}

pub fn panel_type() -> PanelType {
  panel.new(name: "$name", help: "TODO", spec: spec(), collect:)
}

fn spec() -> Spec(Source) {
  use url <- settings.required("url", settings.url(), "TODO")
  settings.done(Source(url:))
}

fn collect(source: Source, _job: Job) -> Result(Panel, String) {
  fetch.get(source.url, query: [], headers: []) |> result.try(parse)
}

pub fn parse(body: String) -> Result(Panel, String) {
  Ok(
    panel.Panel(title: "$name", display: panel.Listed, link: None, items: [
      Item(..panel.empty_item(), text: Some(body)),
    ]),
  )
}
GLEAM
cat >"$test" <<GLEAM
import gazeta/panel
import gazeta/panel/$name

pub fn parse_test() {
  let assert Ok(made) = $name.parse("hello")
  assert panel.check(made) == Ok(made)
}
GLEAM

# awk rather than sed -i, which differs between macOS and Linux.
awk -v name="$name" '
  /^import gleam\/list/ { print "import gazeta/panel/" name }
  /new panels go above this line/ { print "    " name ".panel_type()," }
  { print }
' "$registry" >"$registry.new"
mv "$registry.new" "$registry"

echo "Created $module and $test."
echo "Document its settings in gazeta.example.toml, then run: just check"
