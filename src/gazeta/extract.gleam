//// Finds the article in a web page, with trafilatura.

import exception
import gazeta/download
import gazeta/settings.{type Spec}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/charlist.{type Charlist}
import gleam/list
import gleam/result
import gleam/string
import simplifile

pub type Extract {
  Extract(enabled: Bool, min_chars: Int, allow_private: Bool)
}

const program = "trafilatura"

const timeout_ms = 30_000

pub fn spec() -> Spec(Extract) {
  use enabled <- settings.default(
    "enabled",
    settings.flag(),
    "Whether to fetch the whole article from its site when the feed has only a part",
    "true",
  )
  use min_chars <- settings.default(
    "min_chars",
    settings.whole(),
    "A feed's text with at least this many characters counts as the whole article",
    "1500",
  )
  use allow_private <- settings.default(
    "allow_private",
    settings.flag(),
    "Whether articles may be fetched from private addresses, such as a blog in your own network",
    "false",
  )
  settings.done(Extract(enabled:, min_chars:, allow_private:))
}

/// The article at `url` as HTML, not yet cleaned. The page waits in a file
/// whose name starts with `file_prefix`, which must be a place of our own.
pub fn article(
  url: String,
  allow_private allow_private: Bool,
  file_prefix file_prefix: String,
) -> Result(String, String) {
  use page <- result.try(download.page(url, allow_private:))
  let file =
    file_prefix <> bit_array.base16_encode(crypto.strong_random_bytes(16))
  use <- exception.defer(fn() { simplifile.delete(file) })
  use Nil <- result.try(
    simplifile.write_bits(file, page)
    |> result.replace_error("there is no room for a temporary file"),
  )
  use html <- result.try(
    run_program(
      program,
      list.map(
        ["--html", "--formatting", "--links", "--images", "--no-comments"],
        charlist.from_string,
      ),
      charlist.from_string(file),
      timeout_ms,
    )
    |> result.map_error(string.append("extraction: ", _)),
  )
  use text <- result.try(
    bit_array.to_string(html)
    |> result.replace_error("extraction: the text is not readable"),
  )
  use <- bool.guard(
    string.trim(text) == "",
    Error("extraction: no article was found in the page"),
  )
  Ok(text)
}

@external(erlang, "gazeta_ffi", "run_program")
fn run_program(
  program: String,
  arguments: List(Charlist),
  input: Charlist,
  timeout_ms: Int,
) -> Result(BitArray, String)
