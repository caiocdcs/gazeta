# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.2.1] - 2027-01-01

Gazeta itself has not changed.

### Added

- A `Dockerfile`, for building an image without Nix. `ghcr.io/caiocdcs/gazeta` is still built by the flake.

### Security

- `compose.example.yml` runs the container read-only, without capabilities or ways to gain more rights. For an existing
  setup, copy `read_only`, `tmpfs`, `cap_drop` and `security_opt` into your `compose.yml`.

## [0.2.0] - 2026-12-30

The database changes when this version first starts. Copy it before upgrading, as the README says under Backups.

### Added

- Today's edition names the panels that could not be made, with a link to the status page.
- `keep_days` deletes editions and articles older than that, except saved articles. Without it everything stays.
- A `releases` panel: new releases of the software you run, from the feeds of GitHub, GitLab, Forgejo and others.
- The log says why a panel, the sync, the AI or the notification failed, how an edition went, what `keep_days` deleted and
  where failed sign-ins come from. `log_level` sets how much it says.

### Changed

- Requests for files and health checks are only logged at `debug`, and there are no colors outside a terminal.
- Lines in the log start with the full name of their level, such as `ERROR` rather than `EROR`, and each event is one line.
- Themes: `.missing` is new, the note that a panel could not be made today.

### Security

- Crashes are logged without the data they were working on, which could hold passwords and keys.

## [0.1.1] - 2026-12-26

### Added

- A container image for amd64 and arm64: `ghcr.io/caiocdcs/gazeta`.

## [0.1.0] - 2026-12-26

### Added

- A push to your phone when the edition is out, through ntfy, with the top stories and a link: `[settings.notify]`.
- On small screens long texts show their first lines, and "Show all" opens the rest.
- `just audit` checks the dependencies against the OSV database, also in CI and once a week.

### Changed

- Themes: the text of a main item can be inside `.fold`, so use `.lead .text p` instead of `.lead .text > p`.

## [0.0.5] - 2026-12-26

### Added

- Each word of the `words` panel is looked up in Wiktionary before it is printed, and links to its page there. The
  AI chooses again when the word doesn't exist in that language.
- A level for each language of the `words` panel, such as `Italian: A1`.

## [0.0.4] - 2026-12-26

### Fixed

- Work that is given up on ends completely: requests a panel had started no longer go on without it.
- "Sum up" always comes back with an answer, also when it crashes.
- A `words` panel without languages is a problem in its settings, not an empty panel.

## [0.0.3] - 2026-12-26

### Added

- A `words` panel: a word a day in each language you are learning. Adding a language is adding its name to a list.

### Changed

- "Worth reading" has a section for each category of your reader, set apart from the stories, with the articles of one
  feed next to each other.
- A story names each source once and numbers its other articles.

## [0.0.2] - 2026-12-26

### Added

- Panels that failed, or that are missing from today's edition, are made again every 15 minutes, and as soon as the feed
  reader works again.
- Live pages: the status page follows what is being done, an open edition says when there is a newer one, and saving,
  marking and summing up an article happen without a reload. Everything still works without JavaScript.
- A post that is only a picture, such as a comic, shows it in the edition with its caption.
- An article can be marked as read again after marking it unread.

### Changed

- The same menu on every page, with the current one marked, and one button for light, dark or the device's choice.
- Panels are stored as they are done, so a slow one no longer holds up the others when an edition is made again.
- Themes: `.site` is gone and `.bar` is new. Write the address of a font from the root, or Safari looks for it elsewhere.

### Fixed

- The paper's name covered part of the menu, which then ignored clicks.
- Choosing light or dark no longer jumps to the end of the page.
- The page of a picture was fetched and summed up, though its words are not about the picture.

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
