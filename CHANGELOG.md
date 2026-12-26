# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.0.1] - 2026-12-26

### Added

- Daily edition made of panels, with past days, a layout and weekdays per panel.
- Panels pushed through the API, fetched as JSON (`http`), or built in (`weather`).
- Settings from the UI, `gazeta.toml` and `GAZETA_*` variables; the last two lock the UI.
- Sign-in with a password, or through a reverse proxy.
- News from a feed reader with the Google Reader API: article pages, saved articles, and marks sent back.
- Themes, light and dark. `gazette`, the default, is a newspaper of around 1700; `plain` is not. A folder with a
  stylesheet adds your own.
- A front page with the paper's name, the edition's number and a stamp once you have finished it. Narrow panels share a
  row, and a panel can have a `lead` item.
- AI, optional and with any OpenAI-compatible API: summaries, top stories told from several feeds, and `prompt` panels.
  Each task has its own prompt, model and server.
- Whole articles fetched from their site when the feed has only a part.
- Panels for your calendars (`calendar`), this day in other years (`history`), Wikipedia's article or picture of the day
  (`wikipedia`), any RSS or Atom feed (`feed`) and an old article you never read (`archive`).
- Keyboard shortcuts; press `?` to see them.
- A NixOS module (`services.gazeta`) and a container image.
- `source`, `group` and `links` on panel items.
