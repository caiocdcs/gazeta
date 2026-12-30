# Panels

An edition is a list of panels. There are three ways to add one.

Before that, see whether one of the built-in types already does it. `gazeta.example.toml` has the settings of each:

| `type` | Shows |
|---|---|
| `news` | new articles from your feed reader, with top stories when there is an AI |
| `calendar` | what is on today, from iCalendar addresses |
| `weather` | today's forecast |
| `history` | what happened on this day in other years |
| `wikipedia` | the article or the picture of the day |
| `feed` | the newest entries of an RSS or Atom feed |
| `releases` | new releases of the software you run, from their release feeds |
| `archive` | an old article from your feed reader, unread or saved |
| `prompt` | what the AI answers to a prompt, new every day |
| `words` | a word a day in each language you are learning, from the AI and checked in Wiktionary |
| `http` | JSON from an address, see below |

## 1. Push it

Send JSON from any program. No settings are needed: an unknown id shows up at the end of the day's edition.

```sh
curl --request PUT \
  --header "Authorization: Bearer $GAZETA_API_KEY" \
  --data '{"title": "Backups", "items": [{"text": "All 12 finished"}]}' \
  http://localhost:8000/api/panels/backups
```

- The answer is `204` when it is accepted. Otherwise it is `{"error": "…"}`, which says what to fix.
- Sending it again the same day replaces it.
- `?date=2026-12-24` sends it to another day.
- Create the API key under Settings, or set `GAZETA_SETTINGS__API_KEY`.
- Declare the panel to give it a title, weekdays, a width or a place in the layout:

```toml
[settings.panels.backups]
type = "push"
days = ["mon"]
```

## 2. Serve it

If your program can answer HTTP requests, let Gazeta fetch the same JSON when it makes the edition:

```toml
[settings.panels.backups]
type = "http"
url = "http://localhost:9000/panel.json"
token = "…"   # optional, sent as a Bearer token
```

## 3. Build it in

For sources other people could use too. `just new-panel tides` creates:

- `src/gazeta/panel/tides.gleam`: its settings as a `Spec`, and a `collect` function that gets them as a typed record
- `test/gazeta/panel/tides_test.gleam`
- a line in `src/gazeta/panel/registry.gleam`

The settings form, the checks and the environment variables all come from the `Spec`. Make every address a setting,
with a default only when it is a public service.

## The JSON

| Key | | |
|---|---|---|
| `title` | required | up to 200 characters |
| `display` | `"list"` | how the items look, see below |
| `link` | | where the title leads |
| `items` | required | 1 to 300 of them |

Every part of an item is optional, but it needs at least one:

| Key | |
|---|---|
| `title` | |
| `text` | plain text; a blank line starts a paragraph |
| `value` | a short figure, such as `"61%"` or a year |
| `source` | where it comes from, such as the name of a site |
| `group` | neighbours with the same group share a heading |
| `url` | where the item leads |
| `image` | an `https://` address, or the image itself as `data:image/png;base64,…` (JPEG, PNG, WebP or GIF) |
| `links` | more places to read about it: `[{"title": "…", "url": "…"}]`, 20 at most |
| `lead` | `true` for the main item, shown large in place of the panel's title |

| `display` | Looks like | Good for |
|---|---|---|
| `text` | paragraphs | a note, a quote, a word of the day |
| `list` | a list, with `value` in front | events, links |
| `cards` | a grid with images | books, films |
| `image` | large pictures with captions | a photo |
| `stats` | large figures | weather, totals |
| `table` | rows of title, text and value | results |

- Links must be `http://` or `https://`. HTML is shown as text.
- An image sent inline is stored by Gazeta and only shown to you. Use it for private photos.
- A request can have up to 10 MB.

## Reading an edition

`GET /api/editions/latest` (or `today`, or a date) gives the edition as JSON with the same key, for a notification or
another page. It answers `404` until the edition is out.
