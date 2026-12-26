//// The status page while it is open: follows what the press does.

import gazeta/activity.{type Activity, Idle, Syncing}
import gazeta/clock
import gazeta/press
import gazeta/web.{type Context}
import gazeta/web/live/following
import gazeta/web/status_page.{type Report}
import lustre
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/event

pub type Model {
  Model(ctx: Context, report: Report, activity: Activity)
}

pub type Message {
  ActivityChanged(Activity)
  ReportRead(Report)
  OwnerAskedForEdition
  OwnerAskedForSync
}

pub fn app() -> lustre.App(#(Context, Report), Model, Message) {
  lustre.application(init, update, view)
}

fn init(arguments: #(Context, Report)) -> #(Model, Effect(Message)) {
  let #(ctx, report) = arguments
  #(
    Model(ctx:, report:, activity: Idle),
    following.activity(ctx, ActivityChanged),
  )
}

pub fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  let Model(ctx:, ..) = model
  case message {
    ActivityChanged(activity) -> #(
      Model(..model, activity:),
      following.read(ctx, status_page.read, ReportRead),
    )
    ReportRead(report) -> #(Model(..model, report:), effect.none())
    // Shown as busy at once; what the press says next replaces it.
    OwnerAskedForEdition -> #(
      Model(..model, activity: Syncing),
      ask(ctx, press.MakeEdition),
    )
    OwnerAskedForSync -> #(
      Model(..model, activity: Syncing),
      ask(ctx, press.Sync),
    )
  }
}

fn ask(ctx: Context, message: fn(Int) -> press.Message) -> Effect(Message) {
  use _ <- effect.from
  ctx.ask(message(clock.monotonic_ms()))
}

pub fn view(model: Model) -> Element(Message) {
  status_page.view(
    model.report,
    model.activity,
    on_make: event.on_submit(fn(_) { OwnerAskedForEdition }),
    on_sync: event.on_submit(fn(_) { OwnerAskedForSync }),
  )
}
