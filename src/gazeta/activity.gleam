//// What the press is doing at the moment, and who wants to know. Open pages
//// follow it, so that nobody has to reload to see how far it is.

import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option.{type Option}
import gleam/otp/actor
import gleam/result

pub type Activity {
  Idle
  Syncing
  /// Getting whole articles from their sites; how many are left.
  Fetching(left: Int)
  SummingUp(left: Int)
  /// Making panels; the ids of those that aren't done.
  Making(waiting: List(String))
}

/// What the press tells as it goes.
pub type Change {
  Began(Activity)
  ArticleDone
  PanelDone(id: String)
}

pub opaque type Message {
  Changed(Change)
  Follow(Subject(Activity))
  Gone(Pid)
}

type State {
  State(activity: Activity, followers: List(Subject(Activity)))
}

/// The name lets a restarted one be reached through the same subject.
pub fn start(
  name: Option(process.Name(Message)),
) -> actor.StartResult(Subject(Message)) {
  let builder =
    actor.new_with_initialiser(1000, fn(self) {
      process.new_selector()
      |> process.select(self)
      |> process.select_monitors(fn(down) {
        case down {
          process.ProcessDown(pid:, ..) -> Gone(pid)
          process.PortDown(..) -> Gone(process.self())
        }
      })
      |> actor.selecting(actor.initialised(State(Idle, [])), _)
      |> actor.returning(self)
      |> Ok
    })
    |> actor.on_message(handle)
  option.map(name, actor.named(builder, _))
  |> option.unwrap(builder)
  |> actor.start
}

pub fn tell(activity: Subject(Message), change: Change) -> Nil {
  process.send(activity, Changed(change))
}

/// Sends `follower` what is going on now, and then every change until its
/// process ends.
pub fn follow(activity: Subject(Message), follower: Subject(Activity)) -> Nil {
  process.send(activity, Follow(follower))
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  case message {
    Changed(change) -> {
      let activity = apply(state.activity, change)
      list.each(state.followers, process.send(_, activity))
      State(..state, activity:)
    }
    Follow(follower) ->
      case process.subject_owner(follower) {
        Ok(pid) -> {
          process.monitor(pid)
          process.send(follower, state.activity)
          State(..state, followers: [follower, ..state.followers])
        }
        Error(Nil) -> state
      }
    Gone(pid) -> {
      let followers =
        list.filter(state.followers, fn(follower) {
          process.subject_owner(follower) |> result.unwrap(pid) != pid
        })
      State(..state, followers:)
    }
  }
  |> actor.continue
}

pub fn apply(activity: Activity, change: Change) -> Activity {
  case change, activity {
    Began(activity), _ -> activity
    ArticleDone, Fetching(left:) if left > 0 -> Fetching(left - 1)
    ArticleDone, SummingUp(left:) if left > 0 -> SummingUp(left - 1)
    PanelDone(id), Making(waiting:) ->
      Making(list.filter(waiting, fn(other) { other != id }))
    // Late news about work that was given up on.
    ArticleDone, _ | PanelDone(_), _ -> activity
  }
}
