//// Tells someone reading today's edition that a newer one is there. The page
//// itself never changes under their eyes.

import gazeta/activity.{type Activity, Idle, Making}
import gazeta/edition.{type Version}
import gazeta/web.{type Context}
import gazeta/web/live/following
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import lustre
import lustre/attribute.{class}
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html

pub type Model {
  Model(
    ctx: Context,
    /// What the page has, if there was an edition.
    shown: Option(Version),
    latest: Option(Version),
    activity: Activity,
  )
}

pub type Message {
  ActivityChanged(Activity)
  LatestRead(Option(Version))
}

pub fn app() -> lustre.App(#(Context, Option(Version)), Model, Message) {
  lustre.application(init, update, view)
}

fn init(arguments: #(Context, Option(Version))) -> #(Model, Effect(Message)) {
  let #(ctx, shown) = arguments
  #(
    Model(ctx:, shown:, latest: shown, activity: Idle),
    following.activity(ctx, ActivityChanged),
  )
}

pub fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  case message {
    ActivityChanged(activity) -> #(
      Model(..model, activity:),
      following.read(
        model.ctx,
        fn(conn, _config) { edition.latest_version(conn) },
        LatestRead,
      ),
    )
    LatestRead(latest) -> #(Model(..model, latest:), effect.none())
  }
}

pub type Notice {
  Nothing
  BeingMade
  NewDay
  Updated
}

pub fn notice(model: Model) -> Notice {
  case model.shown, model.latest, model.activity {
    Some(shown), Some(latest), _ if shown.date != latest.date -> NewDay
    None, Some(_), _ -> NewDay
    _, _, Making(_) -> BeingMade
    Some(shown), Some(latest), _ ->
      case string.compare(latest.changed_at, shown.changed_at) {
        order.Gt -> Updated
        order.Eq | order.Lt -> Nothing
      }
    _, None, _ -> Nothing
  }
}

pub fn view(model: Model) -> Element(Message) {
  let line = fn(content) {
    html.p([class("notice"), attribute.role("status")], content)
  }
  // `/` even on a page of that day, so that it loads whatever is newest.
  let link = fn(label) { html.a([attribute.href("/")], [html.text(label)]) }
  case notice(model) {
    Nothing -> element.none()
    BeingMade -> line([html.text("Working on today's edition.")])
    NewDay -> line([html.text("Today's edition is out. "), link("Read it")])
    Updated -> line([html.text("This edition was updated. "), link("Show it")])
  }
}
