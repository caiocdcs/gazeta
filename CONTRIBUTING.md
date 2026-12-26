# Contributing

Bug reports, fixes, panels and themes are welcome.

- **A new panel?** See [docs/panels.md](docs/panels.md). `just new-panel <name>` creates the module and its test. If it
  only shows data you already have, one `curl` is enough.
- **A new theme?** See [docs/themes.md](docs/themes.md). It is one stylesheet, and needs no change here.
- **Something bigger?** Open an issue first, so we can agree on the approach.

## Setup

All tooling comes from the Nix dev shell: `nix develop`, or `direnv allow`. `just` lists the recipes, and `just dev`
runs a demo that needs nothing outside.

Before opening a pull request, run `just ci`.

[`AGENTS.md`](AGENTS.md) has the layout and the rules in short. Commits are small and named `type(scope): summary`.

By contributing you agree that your work is licensed under [GPL-3.0-or-later](LICENSE).
