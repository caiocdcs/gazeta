# Gazeta

A self-hosted daily newspaper made of panels. Once a day it collects what you care about into one page that you can
finish.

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

```sh
cp gazeta.example.toml gazeta.toml   # optional: everything can be set in the UI
nix run
```

Open <http://localhost:8000> right away: the first browser to get there creates the account. Data goes to `./data`.

### On NixOS

```nix
{
  inputs.gazeta.url = "git+https://…";   # this repository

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

### In a container

`just container` builds the image on Linux and loads it into Docker. Then follow
[compose.example.yml](compose.example.yml).

### Backups

Everything is in the data folder. Copy the database with `sqlite3 gazeta.db ".backup copy.db"`; a plain copy of the file
can miss the latest changes while Gazeta runs.

## Configure it

`gazeta.example.toml` lists every setting. Later wins:

1. the defaults
2. what you save in the UI
3. `gazeta.toml`, or the file named by `GAZETA_CONFIG`
4. the environment: `GAZETA_SETTINGS__TIMEZONE`, `GAZETA_SETTINGS__PANELS__WEATHER__LATITUDE`, …

Whatever the file or the environment sets is locked in the UI.

Behind a proxy that signs people in, set `proxy_header` and `proxy_addresses` instead of using a password.
Let it pass WebSockets, or pages only change when you reload them.

## Add a panel

See [docs/panels.md](docs/panels.md).

## Develop

`just` lists the recipes. `just check` before a commit; `just ci` is what CI runs. [AGENTS.md](AGENTS.md) has the
conventions.

## License

[GPL-3.0-or-later](LICENSE)
