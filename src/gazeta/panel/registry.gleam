//// Every built-in panel type. `just new-panel <name>` adds a line here.

import gazeta/panel.{type PanelType}
import gazeta/panel/archive
import gazeta/panel/calendar
import gazeta/panel/feed
import gazeta/panel/history
import gazeta/panel/http
import gazeta/panel/news
import gazeta/panel/prompt
import gazeta/panel/releases
import gazeta/panel/weather
import gazeta/panel/wikipedia
import gazeta/panel/words
import gleam/list

pub fn all() -> List(PanelType) {
  [
    archive.panel_type(),
    calendar.panel_type(),
    feed.panel_type(),
    history.panel_type(),
    http.panel_type(),
    news.panel_type(),
    prompt.panel_type(),
    releases.panel_type(),
    weather.panel_type(),
    wikipedia.panel_type(),
    words.panel_type(),
    // new panels go above this line
  ]
}

pub fn find(name: String) -> Result(PanelType, Nil) {
  list.find(all(), fn(panel_type) { panel.name(panel_type) == name })
}
