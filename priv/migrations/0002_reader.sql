-- Feeds of the reader. `treatment` is only set when chosen by hand.
CREATE TABLE feeds (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  category TEXT,
  site_url TEXT,
  subscribed INTEGER NOT NULL DEFAULT 1,
  treatment TEXT CHECK (treatment IN ('featured', 'brief', 'latest', 'hidden'))
) STRICT;

-- Articles as the reader gave them; `content` is cleaned when shown.
-- `received` is when the reader got it. `edition` is the one day it is in.
CREATE TABLE articles (
  id TEXT PRIMARY KEY,
  feed_id TEXT NOT NULL,
  title TEXT NOT NULL,
  url TEXT,
  author TEXT,
  content TEXT NOT NULL,
  published INTEGER NOT NULL,
  received INTEGER NOT NULL,
  read INTEGER NOT NULL,
  starred INTEGER NOT NULL,
  edition TEXT
) STRICT;

CREATE INDEX articles_received ON articles (received);
CREATE INDEX articles_edition ON articles (edition);
CREATE INDEX articles_starred ON articles (published) WHERE starred;

-- Marks made here that the reader doesn't know of yet, the latest of each.
CREATE TABLE edits (
  article_id TEXT NOT NULL,
  mark TEXT NOT NULL CHECK (mark IN ('read', 'starred')),
  value INTEGER NOT NULL,
  PRIMARY KEY (article_id, mark)
) STRICT;

-- How the latest sync went.
CREATE TABLE sync (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  succeeded_at INTEGER,
  error TEXT
) STRICT;
