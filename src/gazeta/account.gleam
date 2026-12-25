//// The one account, for signing in with a password, and its sessions.

import gazeta/db
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import sqlight.{type Connection}

const iterations = 600_000

/// Sessions last 90 days.
pub const session_seconds = 7_776_000

pub const min_password = 10

pub fn exists(conn: Connection) -> Result(Bool, sqlight.Error) {
  sqlight.query(
    "SELECT 1 FROM account",
    on: conn,
    with: [],
    expecting: decode.at([0], decode.int),
  )
  |> result.map(fn(rows) { rows != [] })
}

/// Creates the account; fails when there already is one.
pub fn create(
  conn: Connection,
  username: String,
  password: String,
) -> Result(Nil, sqlight.Error) {
  db.run(
    conn,
    "INSERT INTO account (id, username, password_hash) VALUES (1, ?, ?)",
    [sqlight.text(username), sqlight.text(hash_password(password))],
  )
}

pub fn is_right_password(
  conn: Connection,
  username: String,
  password: String,
) -> Result(Bool, sqlight.Error) {
  use rows <- result.map(
    sqlight.query(
      "SELECT username, password_hash FROM account",
      on: conn,
      with: [],
      expecting: {
        use username <- decode.field(0, decode.string)
        use hash <- decode.field(1, decode.string)
        decode.success(#(username, hash))
      },
    ),
  )
  case rows {
    // The password is checked even for a wrong name, so the time an answer
    // takes doesn't tell which of the two was wrong.
    [#(name, hash), ..] -> {
      let right = verify_password(password, hash)
      right && name == username
    }
    [] -> False
  }
}

/// `pbkdf2-sha256$<iterations>$<salt>$<hash>`
pub fn hash_password(password: String) -> String {
  let salt = crypto.strong_random_bytes(16)
  let hash = pbkdf2(password, salt, iterations)
  ["pbkdf2-sha256", int.to_string(iterations), encode(salt), encode(hash)]
  |> string.join("$")
}

pub fn verify_password(password: String, stored: String) -> Bool {
  let checked = case string.split(stored, "$") {
    ["pbkdf2-sha256", iterations, salt, hash] -> {
      use iterations <- result.try(int.parse(iterations))
      use salt <- result.try(bit_array.base64_url_decode(salt))
      use hash <- result.map(bit_array.base64_url_decode(hash))
      crypto.secure_compare(pbkdf2(password, salt, iterations), hash)
    }
    _ -> Error(Nil)
  }
  checked == Ok(True)
}

fn encode(bytes: BitArray) -> String {
  bit_array.base64_url_encode(bytes, False)
}

@external(erlang, "gazeta_ffi", "pbkdf2")
fn pbkdf2(password: String, salt: BitArray, iterations: Int) -> BitArray

// --- Sessions and keys ------------------------------------------------------

/// A random secret, for a session or an API key.
pub fn new_token() -> String {
  encode(crypto.strong_random_bytes(32))
}

/// Starts a session and gives its token. Expired ones are cleaned up.
pub fn start_session(
  conn: Connection,
  now: Int,
) -> Result(String, sqlight.Error) {
  let token = new_token()
  use Nil <- result.try(
    db.run(conn, "DELETE FROM sessions WHERE expires_at <= ?", [
      sqlight.int(now),
    ]),
  )
  use Nil <- result.map(
    db.run(conn, "INSERT INTO sessions (token_hash, expires_at) VALUES (?, ?)", [
      sqlight.text(token_hash(token)),
      sqlight.int(now + session_seconds),
    ]),
  )
  token
}

pub fn is_session(
  conn: Connection,
  token: String,
  now: Int,
) -> Result(Bool, sqlight.Error) {
  use <- bool.guard(token == "", Ok(False))
  sqlight.query(
    "SELECT 1 FROM sessions WHERE token_hash = ? AND expires_at > ?",
    on: conn,
    with: [sqlight.text(token_hash(token)), sqlight.int(now)],
    expecting: decode.at([0], decode.int),
  )
  |> result.map(fn(rows) { !list.is_empty(rows) })
}

pub fn end_session(
  conn: Connection,
  token: String,
) -> Result(Nil, sqlight.Error) {
  db.run(conn, "DELETE FROM sessions WHERE token_hash = ?", [
    sqlight.text(token_hash(token)),
  ])
}

fn token_hash(token: String) -> String {
  crypto.hash(crypto.Sha256, <<token:utf8>>) |> bit_array.base16_encode
}
