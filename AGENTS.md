# AGENTS.md

Gazeta: a self-hosted daily newspaper made of panels. Gleam on Erlang, SQLite, server-rendered Lustre.

## Environment

- Tooling comes only from the Nix flake: `nix develop --command <cmd>` (or direnv).
- Prefer `just` recipes: `just check`, `just dev`, `just ci`.
- Flakes only see tracked files: `git add` new files before `nix build` / `just ci`.

## Layout

- `src/gazeta/panel.gleam`: the `Panel` data every panel gives, and `PanelType`, the one abstraction.
- `src/gazeta/panel/`: one module per built-in type, listed in `registry.gleam`. Start one with `just new-panel <name>`.
- `src/gazeta/settings.gleam`: `Spec`, which reads settings into a record and describes their form. `config.gleam`: where they come from.
- `src/gazeta/edition.gleam`: collects, orders, publishes. `press.gleam`: when, and when to sync.
- `src/gazeta/retention.gleam`: forgets old editions and what only they used, when `keep_days` is set.
- `src/gazeta/greader.gleam`: the Google Reader API. `sync.gleam`: keeps `article.gleam` and `feed.gleam` the same as there.
- `src/gazeta/ai.gleam`: asks a model, per task. `story.gleam`: top stories. `enrich.gleam`: whole texts and summaries.
- `src/gazeta/download.gleam`: the only way to fetch an address that came from a feed.
- `src/gazeta/html.gleam`: cleans HTML from feeds; everything shown from a feed goes through it.
- `src/gazeta/activity.gleam`: what the press is doing right now, for whoever follows it.
- `src/gazeta/web/`: pages and the API. A page reads its data, then lays it out with functions from data to `Element`.
- `src/gazeta/web/live/`: Lustre server components, for the parts of a page that change while it is open. `web/live.gleam` connects them.
- `src/gazeta/theme.gleam`: finds themes. `priv/static/base.css`: what goes where. `priv/themes/<name>/`: how it looks.
- `nix/module.nix`: `services.gazeta`. The container image is in `flake.nix`.
- `dev/`: the fake server used by `just dev` and the tests.

## Rules

- Nothing personal in the repo: no hosts, names or services of one setup. Every address is a setting.
- No interface with a single implementation. Plain modules and functions; rules are pure functions.
- Parse, don't validate: settings and JSON become typed records at the edge; nothing further in looks up a key by name.
- Make wrong states impossible to write down, such as `Fresh | Stale | Failed` rather than two optional fields.
- A setting is described once, in a `Spec`. Don't special-case it in the form or the checks.
- Panels carry data, never HTML. A failing panel never stops the edition.
- Never log or show an address from the settings: it can hold a key. Crashes are logged through `log.gleam`, without data.
- Log what changes, not every try: `trouble.log_change`.
- A live part is a Lustre `Model`, `Message`, `init`, `update` and `view`; reading, writing and asking a model are effects.
  Write one only for what changes by itself or takes long. It shares its view with the plain page, whose forms must
  work without it.
- Everything works without AI. Check what a model answers before using it, and show it as plain text only.
- Markup and `base.css` know no theme; a theme knows no panel type. Colors, typefaces and ornament belong to themes. The
  names in `docs/themes.md` are a contract.
- Tests never reach the network; point the settings at `fake_server`.
- Comments explain why, sparingly.

## Git

- Small commits, `type(scope): summary`.
- Never commit secrets, `data/`, databases or `result`.
