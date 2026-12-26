//// Lustre components that run here and stay connected to an open page. Used
//// for what changes while someone looks at it; everything else is a plain
//// page. The components are in `gazeta/web/live/`.

import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/json
import gleam/option.{Some}
import lustre.{type App, type Runtime}
import lustre/element.{type Element}
import lustre/server_component.{type ClientMessage}
import mist

/// Where a page connects to the component at `path`. Shows `fallback` until
/// then, and without JavaScript, so that has to work on its own.
pub fn mount(path: String, fallback: Element(a)) -> Element(a) {
  server_component.element([server_component.route("/live" <> path)], [
    fallback,
  ])
}

type Socket(message) {
  Socket(runtime: Runtime(message), self: Subject(ClientMessage(message)))
}

/// Runs `app` for one open page, until it closes.
pub fn serve(
  req: Request(mist.Connection),
  app: App(arguments, model, message),
  arguments: arguments,
) -> Response(mist.ResponseData) {
  mist.websocket(
    request: req,
    on_init: fn(_) {
      let assert Ok(runtime) = lustre.start_server_component(app, arguments)
      let self = process.new_subject()
      lustre.send(runtime, server_component.register_subject(self))
      #(
        Socket(runtime:, self:),
        Some(process.new_selector() |> process.select(self)),
      )
    },
    handler: receive,
    on_close: fn(socket) { lustre.send(socket.runtime, lustre.shutdown()) },
  )
}

fn receive(
  socket: Socket(message),
  received: mist.WebsocketMessage(ClientMessage(message)),
  connection: mist.WebsocketConnection,
) -> mist.Next(Socket(message), ClientMessage(message)) {
  case received {
    mist.Text(text) -> {
      case json.parse(text, server_component.runtime_message_decoder()) {
        Ok(message) -> lustre.send(socket.runtime, message)
        Error(_) -> Nil
      }
      mist.continue(socket)
    }
    mist.Custom(message) -> {
      let sent =
        server_component.client_message_to_json(message)
        |> json.to_string
        |> mist.send_text_frame(connection, _)
      case sent {
        Ok(Nil) -> mist.continue(socket)
        Error(_) -> mist.stop()
      }
    }
    mist.Binary(_) -> mist.continue(socket)
    mist.Closed | mist.Shutdown -> mist.stop()
  }
}
