//// `just dev`: Gazeta with the demo settings and a fake server for
//// everything outside.

import envoy
import fake_server
import gazeta

pub fn main() -> Nil {
  let _ = fake_server.start(8001)
  case envoy.get("GAZETA_CONFIG") {
    Ok(_) -> Nil
    Error(Nil) -> envoy.set("GAZETA_CONFIG", "examples/demo.toml")
  }
  gazeta.main()
}
