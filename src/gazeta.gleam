import gazeta/activity
import gazeta/config.{type Boot}
import gazeta/db
import gazeta/db/migrate
import gazeta/log
import gazeta/press
import gazeta/rate_limit
import gazeta/web
import gazeta/web/router
import gleam/erlang/application
import gleam/erlang/process
import gleam/http/request
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{Some}
import gleam/otp/actor
import gleam/otp/static_supervisor.{type Supervisor} as supervisor
import gleam/otp/supervision
import gleam/result
import gleam/string
import mist
import simplifile
import sqlight
import wisp
import wisp/wisp_mist

pub fn main() -> Nil {
  log.start()
  case setup() {
    Error(problems) -> {
      io.println_error("gazeta can't start:")
      list.each(problems, fn(problem) { io.println_error("  " <> problem) })
      halt(1)
    }
    Ok(#(boot, database, priv)) -> {
      let assert Ok(_) = start(boot, database, priv)
        as "the supervisor could not start"
      process.sleep_forever()
    }
  }
}

/// Reads the configuration and brings the database up to date before any
/// request is accepted.
fn setup() -> Result(#(Boot, String, String), List(String)) {
  use boot <- result.try(config.load())
  wisp.set_logger_level(boot.log_level)
  use priv <- result.try(
    application.priv_directory("gazeta")
    |> result.replace_error(["the priv directory is missing"]),
  )
  use Nil <- result.try(
    simplifile.create_directory_all(boot.data_dir)
    |> result.map_error(fn(error) {
      [boot.data_dir <> ": " <> simplifile.describe_error(error)]
    }),
  )
  let database = boot.data_dir <> "/gazeta.db"
  use Nil <- result.map(
    migrate(database, priv) |> result.map_error(fn(error) { [error] }),
  )
  #(boot, database, priv)
}

fn migrate(database: String, priv: String) -> Result(Nil, String) {
  use conn <- result.try(
    db.connect(database)
    |> result.map_error(fn(error) { database <> ": " <> error.message }),
  )
  let migrated = migrate.run(conn, priv <> "/migrations")
  let _ = sqlight.close(conn)
  use applied <- result.map(result.map_error(migrated, migrate.describe_error))
  list.each(applied, fn(migration) {
    wisp.log_info("applied migration " <> migrate.file_name(migration))
  })
}

/// Attempts to sign in allowed in five minutes.
const attempts = rate_limit.Limit(max: 10, window_ms: 300_000)

fn start(
  boot: Boot,
  database: String,
  priv: String,
) -> actor.StartResult(Supervisor) {
  // Named, so a restarted one is reached through the same subject.
  let limiter = process.new_name("limiter")
  let press = process.new_name("press")
  let activity = process.new_name("activity")
  let ctx =
    web.Context(
      boot:,
      database:,
      static_directory: priv <> "/static",
      limiter: process.named_subject(limiter),
      ask: process.send(process.named_subject(press), _),
      activity: process.named_subject(activity),
    )
  // Nothing is signed with this secret: sessions are random tokens.
  let handler =
    wisp_mist.handler(
      fn(req) { router.handle_request(req, ctx) },
      wisp.random_string(64),
    )
  let server =
    fn(req) {
      let req = with_peer(req)
      case request.path_segments(req) {
        ["live", ..path] -> router.handle_live(req, ctx, path)
        _ -> handler(req)
      }
    }
    |> mist.new
    |> mist.bind(boot.listen.address)
    |> mist.port(boot.listen.port)
    |> mist.supervised

  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(
    supervision.worker(fn() { rate_limit.start(attempts, Some(limiter)) }),
  )
  |> supervisor.add(supervision.worker(fn() { activity.start(Some(activity)) }))
  |> supervisor.add(
    supervision.worker(fn() {
      press.start(boot, database, activity.tell(ctx.activity, _), press)
    }),
  )
  |> supervisor.add(server)
  |> supervisor.start
}

/// Notes who the connection comes from, replacing anything the client sent
/// under that name.
fn with_peer(req: request.Request(mist.Connection)) {
  let peer = case mist.get_connection_info(req.body) {
    Ok(info) -> address(info.ip_address)
    Error(Nil) -> ""
  }
  request.set_header(req, web.peer_header, peer)
}

fn address(ip: mist.IpAddress) -> String {
  case ip {
    mist.IpV4(a, b, c, d) -> dotted([a, b, c, d])
    // An IPv4 client on a socket that takes both.
    mist.IpV6(0, 0, 0, 0, 0, 0xFFFF, high, low) ->
      dotted([high / 256, high % 256, low / 256, low % 256])
    mist.IpV6(0, 0, 0, 0, 0, 0, 0, 1) -> "::1"
    mist.IpV6(a, b, c, d, e, f, g, h) ->
      [a, b, c, d, e, f, g, h]
      |> list.map(fn(part) { int.to_base16(part) |> string.lowercase })
      |> string.join(":")
  }
}

fn dotted(parts: List(Int)) -> String {
  list.map(parts, int.to_string) |> string.join(".")
}

@external(erlang, "erlang", "halt")
fn halt(status: Int) -> Nil
