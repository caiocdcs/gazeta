//// Applies the numbered `.sql` files in `priv/migrations` in order, once
//// each, recording every applied version in `schema_migrations`.
////
//// Files are named `<version>_<name>.sql`, e.g. `0001_init.sql`. A migration
//// is never edited after it has been applied; changes go in a new file.

import gazeta/db
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/result
import gleam/set.{type Set}
import gleam/string
import simplifile
import sqlight.{type Connection}

pub type Migration {
  Migration(version: Int, name: String, sql: String)
}

pub type MigrationError {
  CannotRead(path: String, reason: simplifile.FileError)
  InvalidFileName(file_name: String)
  DuplicateVersion(version: Int)
  DatabaseError(sqlight.Error)
  MigrationFailed(migration: Migration, error: sqlight.Error)
}

const create_table =
  "
CREATE TABLE IF NOT EXISTS schema_migrations (
  version INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  applied_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
) STRICT"

/// Loads the migrations in `directory` and applies the pending ones.
/// Returns the migrations that were applied, oldest first.
pub fn run(
  conn: Connection,
  directory: String,
) -> Result(List(Migration), MigrationError) {
  use migrations <- result.try(load(directory))
  apply(conn, migrations)
}

/// Reads every `.sql` file in `directory`. Other files are ignored.
pub fn load(directory: String) -> Result(List(Migration), MigrationError) {
  use names <- result.try(
    simplifile.read_directory(directory)
    |> result.map_error(CannotRead(directory, _)),
  )
  use files <- result.try(
    names
    |> list.filter(string.ends_with(_, ".sql"))
    |> list.try_map(fn(name) {
      let path = directory <> "/" <> name
      simplifile.read(path)
      |> result.map(fn(sql) { #(name, sql) })
      |> result.map_error(CannotRead(path, _))
    }),
  )
  from_files(files)
}

/// Builds migrations from `#(file_name, contents)` pairs, sorted by version.
pub fn from_files(
  files: List(#(String, String)),
) -> Result(List(Migration), MigrationError) {
  use migrations <- result.try(
    list.try_map(files, fn(file) {
      let #(file_name, sql) = file
      case parse_file_name(file_name) {
        Ok(#(version, name)) -> Ok(Migration(version:, name:, sql:))
        Error(Nil) -> Error(InvalidFileName(file_name))
      }
    }),
  )
  let sorted =
    list.sort(migrations, fn(a, b) { int.compare(a.version, b.version) })
  case first_duplicate(sorted) {
    Ok(version) -> Error(DuplicateVersion(version))
    Error(Nil) -> Ok(sorted)
  }
}

/// `"0001_init.sql"` -> `Ok(#(1, "init"))`.
pub fn parse_file_name(file_name: String) -> Result(#(Int, String), Nil) {
  use stem <- result.try(string.split_once(file_name, ".sql"))
  case stem {
    #(stem, "") -> {
      use #(digits, name) <- result.try(string.split_once(stem, "_"))
      use version <- result.try(int.parse(digits))
      case version > 0 && name != "" {
        True -> Ok(#(version, name))
        False -> Error(Nil)
      }
    }
    _ -> Error(Nil)
  }
}

/// Applies, in order, the migrations whose version is not yet recorded.
/// Each one runs in its own transaction, so a failing migration leaves no
/// trace and the ones before it stay applied.
pub fn apply(
  conn: Connection,
  migrations: List(Migration),
) -> Result(List(Migration), MigrationError) {
  use Nil <- result.try(
    sqlight.exec(create_table, on: conn) |> result.map_error(DatabaseError),
  )
  use applied <- result.try(applied_versions(conn))
  let pending =
    list.filter(migrations, fn(m) { !set.contains(applied, m.version) })
  use _ <- result.map(list.try_each(pending, apply_one(conn, _)))
  pending
}

pub fn file_name(migration: Migration) -> String {
  string.pad_start(int.to_string(migration.version), to: 4, with: "0")
  <> "_"
  <> migration.name
  <> ".sql"
}

pub fn describe_error(error: MigrationError) -> String {
  case error {
    CannotRead(path, reason) ->
      "cannot read " <> path <> ": " <> simplifile.describe_error(reason)
    InvalidFileName(name) -> name <> " is not named like 0001_description.sql"
    DuplicateVersion(version) ->
      "more than one migration has version " <> int.to_string(version)
    DatabaseError(error) -> error.message
    MigrationFailed(migration, error) ->
      file_name(migration) <> " failed: " <> error.message
  }
}

fn applied_versions(conn: Connection) -> Result(Set(Int), MigrationError) {
  sqlight.query(
    "SELECT version FROM schema_migrations",
    on: conn,
    with: [],
    expecting: decode.at([0], decode.int),
  )
  |> result.map(set.from_list)
  |> result.map_error(DatabaseError)
}

fn apply_one(
  conn: Connection,
  migration: Migration,
) -> Result(Nil, MigrationError) {
  db.write_transaction(conn, fn() {
    use Nil <- result.try(sqlight.exec(migration.sql, on: conn))
    sqlight.query(
      "INSERT INTO schema_migrations (version, name) VALUES (?, ?)",
      on: conn,
      with: [sqlight.int(migration.version), sqlight.text(migration.name)],
      expecting: decode.success(Nil),
    )
    |> result.replace(Nil)
  })
  |> result.map_error(MigrationFailed(migration, _))
}

fn first_duplicate(sorted: List(Migration)) -> Result(Int, Nil) {
  case sorted {
    [a, b, ..] if a.version == b.version -> Ok(a.version)
    [_, ..rest] -> first_duplicate(rest)
    [] -> Error(Nil)
  }
}
