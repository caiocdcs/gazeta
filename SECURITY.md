# Security

## Reporting a vulnerability

Please don't open a public issue. Use GitHub's
[private vulnerability reporting](https://github.com/caiocdcs/gazeta/security/advisories/new) instead, with the version,
what you found and how to reproduce it. I'll reply as soon as I can.

Fixes go into the latest release only.

## Running Gazeta safely

- Until the account exists, the first browser to open Gazeta creates it. Open it yourself right after you install it.
- To reach it from the internet, put a reverse proxy with TLS in front of it.
- With `proxy_header`, list only your proxy in `proxy_addresses`: whoever is on that list can sign in as anyone.
- Passwords and keys saved in the UI are in the SQLite database in the data folder. Keep that folder and its backups
  private.
