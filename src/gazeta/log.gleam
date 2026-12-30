//// How the log looks: a line per event, without colors when nobody is
//// watching, and never with what a crash was working on.

import exception
import gleam/dynamic.{type Dynamic}
import wisp

pub fn start() -> Nil {
  wisp.configure_logger()
  configure()
}

@external(erlang, "gazeta_log_ffi", "configure")
fn configure() -> Nil

/// The kind of crash and where it was, without any of its data.
pub fn describe_crash(crash: exception.Exception) -> String {
  case crash {
    exception.Errored(reason)
    | exception.Thrown(reason)
    | exception.Exited(reason) -> describe(reason)
  }
}

@external(erlang, "gazeta_log_ffi", "describe")
fn describe(reason: Dynamic) -> String

pub const levels = [
  #("info", wisp.InfoLevel),
  #("debug", wisp.DebugLevel),
  #("warning", wisp.WarningLevel),
  #("error", wisp.ErrorLevel),
]
