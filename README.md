# Gazeta

[![CI](https://github.com/caiocdcs/gazeta/actions/workflows/ci.yml/badge.svg)](https://github.com/caiocdcs/gazeta/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/caiocdcs/gazeta)](https://github.com/caiocdcs/gazeta/releases)
[![License](https://img.shields.io/github/license/caiocdcs/gazeta)](LICENSE)

A self-hosted daily newspaper made of panels. Once a day it collects what you care about into one page that you can
finish.

![The front page](docs/screenshots/front.png)

| Dark | On a phone |
|---|---|
| ![Dark mode](docs/screenshots/dark.png) | <img src="docs/screenshots/phone.png" alt="On a phone" width="390"> |

- **Everything is a panel.** Weather, a status table, last night's backups. Add your own with one `curl`.
- **News from your feeds.** Reads from FreshRSS, Miniflux or any Google Reader API server. Blogs that post rarely come
  first, and what you read or save is marked there too.
- **A paper, not an inbox.** It looks like the first gazettes, in light and dark, and ends. Don't like old papers?
  A [theme](docs/themes.md) is one stylesheet.
- **AI if you want it.** Summaries and top stories told from several feeds, with any OpenAI-compatible API, also on
  your own machine. Every prompt is yours to change. Without it you get excerpts.
- **It tells you when it is out.** A push to your phone through ntfy, with the top stories and a link.
- **Everything is a setting.** In the UI, a config file or the environment, including every address it calls.
- **Easy to run.** One service with SQLite and nothing else.

## Try it

```sh
nix develop
just dev            # http://localhost:8000, with made-up data
just push-example   # in another terminal: a panel from outside
```

## Run it

### With Docker

```sh
curl -o compose.yml https://raw.githubusercontent.com/caiocdcs/gazeta/main/compose.example.yml
mkdir -p data          # before the first start, so it is yours
docker compose up -d
```

The image is `ghcr.io/caiocdcs/gazeta`, for amd64 and arm64. It runs as `1000:1000`; if your user isn't 1000 (`id -u`),
change `user:` in `compose.yml`. `just container` builds it yourself, on Linux.

Open <http://localhost:8000> right away: the first browser to get there creates the account.

### With Nix

```sh
cp gazeta.example.toml gazeta.toml   # optional: everything can be set in the UI
nix run github:caiocdcs/gazeta
```

Data goes to `./data`.

### On NixOS

```nix
{
  inputs.gazeta.url = "github:caiocdcs/gazeta";

  # in the machine's modules:
  imports = [ gazeta.nixosModules.default ];
  services.gazeta = {
    enable = true;
    environmentFile = "/run/secrets/gazeta.env";   # GAZETA_SETTINGS__READER__PASSWORD=…
    settings = {
      public_url = "https://news.example.org";
      settings.timezone = "Europe/Paris";
    };
  };
}
```

`settings` takes everything in `gazeta.example.toml`; [nix/module.nix](nix/module.nix) has the other options.

### Backups

Everything is in the data folder. Copy the database with `sqlite3 gazeta.db ".backup copy.db"`; a plain copy of the file
can miss the latest changes while Gazeta runs.

Everything is kept unless you set `keep_days`. Then older editions, articles and images are deleted after each new
edition, except saved articles. The file stops growing but doesn't shrink, and the `archive`, `prompt` and `words` panels
only remember what is kept.

## Configure it

`gazeta.example.toml` lists every setting. Later wins:

1. the defaults
2. what you save in the UI
3. `gazeta.toml`, or the file named by `GAZETA_CONFIG`
4. the environment: `GAZETA_SETTINGS__TIMEZONE`, `GAZETA_SETTINGS__PANELS__WEATHER__LATITUDE`, …

Whatever the file or the environment sets is locked in the UI.

Behind a proxy that signs people in, set `proxy_header` and `proxy_addresses` instead of using a password.
Let it pass WebSockets, or pages only change when you reload them.

The log says what fails and why, once, and when it works again. `log_level` sets how much it says. Failed sign-ins have
the address of the connection; behind a proxy that is the proxy's, so don't ban by it there.

## Add a panel

See [docs/panels.md](docs/panels.md).

## Develop

`just` lists the recipes. `just check` before a commit; `just ci` is what CI runs. [AGENTS.md](AGENTS.md) has the
conventions.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), and [SECURITY.md](SECURITY.md) to report a vulnerability.

## License

[GPL-3.0-or-later](LICENSE)
