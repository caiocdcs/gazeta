//// Images sent inside a panel. They are stored once, by the hash of their
//// bytes, and the panel then points at `/images/<hash>`.

import gazeta/db
import gazeta/panel.{type Panel, Item, Panel}
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import sqlight.{type Connection}

/// Stores the panel's inline images and gives the panel pointing at them.
pub fn store(conn: Connection, panel: Panel) -> Result(Panel, sqlight.Error) {
  use items <- result.map(
    list.try_map(panel.items, fn(item) {
      case option.map(item.image, panel.inline_image) {
        Some(Ok(#(mime, bytes))) -> {
          let hash =
            crypto.hash(crypto.Sha256, bytes)
            |> bit_array.base16_encode
            |> string.lowercase
          use Nil <- result.map(
            db.run(
              conn,
              "INSERT INTO images (hash, mime, bytes) VALUES (?, ?, ?)
               ON CONFLICT (hash) DO NOTHING",
              [sqlight.text(hash), sqlight.text(mime), sqlight.blob(bytes)],
            ),
          )
          Item(..item, image: Some("/images/" <> hash))
        }
        Some(Error(Nil)) | None -> Ok(item)
      }
    }),
  )
  Panel(..panel, items:)
}

/// The type and bytes of a stored image.
pub fn find(
  conn: Connection,
  hash: String,
) -> Result(List(#(String, BitArray)), sqlight.Error) {
  sqlight.query(
    "SELECT mime, bytes FROM images WHERE hash = ?",
    on: conn,
    with: [sqlight.text(hash)],
    expecting: {
      use mime <- decode.field(0, decode.string)
      use bytes <- decode.field(1, decode.bit_array)
      decode.success(#(mime, bytes))
    },
  )
}
