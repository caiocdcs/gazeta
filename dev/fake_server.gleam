//// Stands in for every outside service, for the demo and the tests.

import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/result
import mist

pub const forecast =
  "{\"daily\":{\"time\":[\"2026-12-24\"],\"weather_code\":[61],\"temperature_2m_max\":[14.6],\"temperature_2m_min\":[8.2],\"precipitation_probability_max\":[80]}}"

pub const panel =
  "{\"title\":\"From another program\",\"display\":\"table\",\"items\":[{\"title\":\"Disk\",\"text\":\"tank\",\"value\":\"61%\"},{\"title\":\"Backups\",\"text\":\"last night\",\"value\":\"ok\"}]}"

/// Starts on `port`; 0 picks a free one. Gives the port in use.
pub fn start(port: Int) -> Int {
  let started = process.new_subject()
  let assert Ok(_) =
    mist.new(handle)
    |> mist.bind("127.0.0.1")
    |> mist.port(port)
    |> mist.after_start(fn(port, _, _) { process.send(started, port) })
    |> mist.start
  let assert Ok(port) = process.receive(started, 5000)
  port
}

fn handle(req: request.Request(mist.Connection)) {
  case request.path_segments(req) {
    ["forecast"] -> answer(200, forecast)
    ["panel"] -> answer(200, panel)
    ["private"] ->
      case request.get_header(req, "authorization") |> result.unwrap("") {
        "Bearer right" -> answer(200, panel)
        _ -> answer(401, "")
      }
    ["not-a-panel"] -> answer(200, "<html>")
    ["slow"] -> {
      process.sleep(2000)
      answer(200, panel)
    }
    _ -> answer(404, "")
  }
}

fn answer(status: Int, body: String) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}
