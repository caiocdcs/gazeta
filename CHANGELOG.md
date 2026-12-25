# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Daily edition made of panels, with past days, a layout and weekdays per panel.
- Panels pushed through the API, fetched as JSON (`http`), or built in (`weather`).
- Settings from the UI, `gazeta.toml` and `GAZETA_*` variables; the last two lock the UI.
- Sign-in with a password, or through a reverse proxy.
- News from a feed reader with the Google Reader API: article pages, saved articles, and marks sent back.
- AI, optional and with any OpenAI-compatible API: summaries, top stories told from several feeds, and `prompt` panels.
  Each task has its own prompt, model and server.
- Whole articles fetched from their site when the feed has only a part.
- `source`, `group` and `links` on panel items.
