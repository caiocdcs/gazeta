//// Every built-in panel type. `just new-panel <name>` adds a line here.

import gazeta/panel.{type PanelType}
import gazeta/panel/http
import gazeta/panel/news
import gazeta/panel/prompt
import gazeta/panel/weather
import gleam/list

pub fn all() -> List(PanelType) {
  [
    http.panel_type(),
    news.panel_type(),
    prompt.panel_type(),
    weather.panel_type(),
    // new panels go above this line
  ]
}

pub fn find(name: String) -> Result(PanelType, Nil) {
  list.find(all(), fn(panel_type) { panel.name(panel_type) == name })
}
