-- The one account, when signing in with a password.
CREATE TABLE account (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  username TEXT NOT NULL,
  password_hash TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
) STRICT;

-- Only the hash of a session token is stored.
CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,
  expires_at INTEGER NOT NULL
) STRICT;

-- Settings changed in the UI: a dotted path ("panels.weather.latitude") and
-- its value as typed into the form. The config file and the environment win over these.
CREATE TABLE settings (
  path TEXT PRIMARY KEY,
  value TEXT NOT NULL
) STRICT;

-- One row per published day.
CREATE TABLE editions (
  date TEXT PRIMARY KEY,
  published_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
) STRICT;

-- What each panel gave for a day. `content` keeps the last good answer, and
-- `error` says why the latest attempt failed, if it did. There is always one.
CREATE TABLE panels (
  date TEXT NOT NULL,
  id TEXT NOT NULL,
  content TEXT,
  error TEXT,
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  PRIMARY KEY (date, id),
  CHECK (content IS NOT NULL OR error IS NOT NULL)
) STRICT;

-- Images sent inside a panel, named by the hash of their bytes.
CREATE TABLE images (
  hash TEXT PRIMARY KEY,
  mime TEXT NOT NULL,
  bytes BLOB NOT NULL
) STRICT;
