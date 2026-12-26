-- When people were told that the edition is out; empty until then.
ALTER TABLE editions ADD COLUMN announced_at TEXT;
