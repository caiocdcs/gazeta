-- Which edition this is, counting from the first. Written down rather than
-- counted, so that the others keep theirs when old ones are forgotten.
ALTER TABLE editions ADD COLUMN number INTEGER;
UPDATE editions SET number =
  (SELECT count(*) FROM editions AS earlier WHERE earlier.date <= editions.date);
