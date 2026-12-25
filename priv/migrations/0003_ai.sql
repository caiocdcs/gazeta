-- The whole article, fetched from its site when the feed had only a part.
-- `extraction` is empty until it was looked at.
ALTER TABLE articles ADD COLUMN full_text TEXT;
ALTER TABLE articles ADD COLUMN extraction TEXT
  CHECK (extraction IN ('unneeded', 'done', 'failed'));
ALTER TABLE articles ADD COLUMN extraction_tries INTEGER NOT NULL DEFAULT 0;

ALTER TABLE articles ADD COLUMN summary TEXT;
ALTER TABLE articles ADD COLUMN summary_tries INTEGER NOT NULL DEFAULT 0;

-- What isn't working, until it works again. `tries` counts within a day.
CREATE TABLE troubles (
  topic TEXT PRIMARY KEY,
  day TEXT NOT NULL,
  reason TEXT NOT NULL,
  tries INTEGER NOT NULL
) STRICT;
