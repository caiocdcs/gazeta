//// Themes: how the paper looks. Each is a folder with a `theme.css`, and
//// whatever that file needs, such as fonts. They come with Gazeta or from
//// the owner's own folder, which wins when a name is in both.

import gazeta/panel
import gleam/erlang/application
import gleam/list
import gleam/result
import gleam/string
import simplifile

/// Also what is used when the chosen theme is gone.
pub const default = "gazette"

/// The folders themes are looked for in, the owner's first.
pub fn folders(data_dir: String) -> List(String) {
  let ours =
    application.priv_directory("gazeta")
    |> result.map(string.append(_, "/themes"))
    |> result.unwrap("priv/themes")
  [data_dir <> "/themes", ours]
}

/// The names of every theme in `folders`, the default first.
pub fn all(folders: List(String)) -> List(String) {
  let names =
    list.flat_map(folders, fn(folder) {
      simplifile.read_directory(folder)
      |> result.unwrap([])
      |> list.filter(fn(name) {
        panel.valid_id(name)
        && simplifile.is_file(folder <> "/" <> name <> "/theme.css") == Ok(True)
      })
    })
    |> list.unique
    |> list.sort(string.compare)
  [default, ..list.filter(names, fn(name) { name != default })]
}

/// Where the browser gets a theme's stylesheet.
pub fn stylesheet(name: String) -> String {
  "/themes/" <> name <> "/theme.css"
}
