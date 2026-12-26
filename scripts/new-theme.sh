#!/usr/bin/env bash
# new-theme.sh <name> [folder]: a theme of your own, ready to be changed.
set -euo pipefail
cd "$(dirname "$0")/.."

name=${1:?usage: new-theme.sh <name> [folder]}
folder=${2:-data/themes}
if ! [[ $name =~ ^[a-z0-9][a-z0-9_-]{0,39}$ ]]; then
  echo "error: the name uses only a-z, 0-9, - and _, 40 at most" >&2
  exit 2
fi
theme=$folder/$name/theme.css
if [ -e "$theme" ]; then
  echo "error: $theme already exists" >&2
  exit 1
fi

mkdir -p "$(dirname "$theme")"
cat >"$theme" <<CSS
/* $name. Every name that can be set is in docs/themes.md; leave out what you
   don't change. light-dark(a, b) gives a color for each mode. */
:root {
  --paper: light-dark(#ffffff, #16181c);
  --ink: light-dark(#1b1e23, #e4e6ea);
  --soft: light-dark(#5a616b, #9ea5b0);
  --rule: light-dark(#d3d7dd, #3a3f48);
  --accent: light-dark(#1d56b8, #8ab4f8);

  --text: system-ui, sans-serif;
  --display: var(--text);
}
CSS
echo "Created $theme."
echo "Restart Gazeta, then choose it in Settings, Appearance. Later changes only need a reload."
