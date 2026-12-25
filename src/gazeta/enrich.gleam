//// Prepares new articles as they come in, so that the edition is quick to
//// make: fetches the whole text where the feed has only a part, and sums up
//// what featured feeds posted.

import gazeta/ai.{type Ai, BadAnswer, Unavailable}
import gazeta/article.{type Article}
import gazeta/clock
import gazeta/config.{type Config}
import gazeta/db
import gazeta/extract.{type Extract}
import gazeta/feed.{Featured, Hidden}
import gazeta/html
import gazeta/together
import gazeta/trouble
import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import sqlight

/// Python starts once per page, so not too many at a time.
const pages_at_once = 3

const page_timeout_ms = 150_000

const summary_timeout_ms = 400_000

const summary_input_length = 16_000

pub fn run(database: String, config: Config) -> Result(Nil, sqlight.Error) {
  use Nil <- result.try(case config.extract.enabled {
    True -> extract_all(database, config.extract)
    False -> Ok(Nil)
  })
  case config.ai {
    Some(ai) -> summarise_all(database, config, ai)
    None -> Ok(Nil)
  }
}

fn extract_all(
  database: String,
  settings: Extract,
) -> Result(Nil, sqlight.Error) {
  use waiting <- result.try(
    db.with(database, fn(conn) {
      use articles <- result.try(article.unextracted(conn, clock.unix_now()))
      use feeds <- result.map(feed.all(conn, clock.unix_now()))
      list.filter(articles, fn(article) {
        feed.treatment_of(feeds, article.feed_id) != Ok(Hidden)
      })
    }),
  )
  list.map(waiting, fn(article) {
    fn() {
      let extraction = extract_one(database, article, settings)
      let _ =
        db.with(database, article.save_extraction(_, article.id, extraction))
      Nil
    }
  })
  |> together.run_some(pages_at_once, page_timeout_ms)
  Ok(Nil)
}

fn extract_one(
  database: String,
  article: Article,
  settings: Extract,
) -> article.Extraction {
  let from_feed = article.text(article)
  case string.length(from_feed) >= settings.min_chars, article.url {
    True, _ | _, None -> article.Unneeded
    False, Some(url) ->
      case
        extract.article(
          url,
          allow_private: settings.allow_private,
          file_prefix: database <> "-page-",
        )
      {
        Error(_) -> article.NotExtracted
        Ok(text) -> {
          let found = html.clean(text, article.url) |> html.to_text
          // A page behind a wall can have less than the feed.
          case string.length(found) > string.length(from_feed) {
            True -> article.Extracted(text)
            False -> article.Unneeded
          }
        }
      }
  }
}

fn summarise_all(
  database: String,
  config: Config,
  ai: Ai,
) -> Result(Nil, sqlight.Error) {
  use waiting <- result.try(
    db.with(database, fn(conn) {
      use articles <- result.try(article.unsummarised(conn, clock.unix_now()))
      use feeds <- result.map(feed.all(conn, clock.unix_now()))
      list.filter(articles, fn(article) {
        feed.treatment_of(feeds, article.feed_id) == Ok(Featured)
      })
    }),
  )
  case waiting {
    [] -> Ok(Nil)
    _ -> {
      let outcome =
        list.sized_chunk(waiting, ai.max_parallel)
        |> list.try_each(fn(articles) {
          list.map(articles, fn(article) {
            fn() { summarise(database, ai, article) }
          })
          |> together.run(summary_timeout_ms)
          |> list.try_each(fn(outcome) {
            case outcome {
              // It would be the same for the rest.
              Ok(Error(Unavailable(reason))) -> Error(reason)
              Ok(_) | Error(_) -> Ok(Nil)
            }
          })
        })
      let today = clock.now(config.general.timezone).date
      db.with(database, trouble.note(_, trouble.Summaries, today, outcome))
    }
  }
}

/// Sums up one article and stores it.
pub fn summarise(
  database: String,
  ai: Ai,
  article: Article,
) -> Result(Nil, ai.Error) {
  let outcome = case article.text(article) {
    "" -> Error(BadAnswer("the article has no text"))
    text ->
      ai.ask(
        ai,
        ai.Summary,
        shape: "{\"summary\": \"…\"}",
        input: article.headline(article)
          <> " ("
          <> article.source
          <> ")\n\n"
          <> string.slice(text, 0, summary_input_length),
        decoder: {
          use summary <- decode.field("summary", decode.string)
          case string.trim(summary) {
            "" -> decode.failure("", "a summary")
            summary -> decode.success(summary)
          }
        },
      )
  }
  let save = fn(summary) {
    db.with(database, article.save_summary(_, article.id, summary))
    |> result.map_error(fn(error) { Unavailable("database: " <> error.message) })
  }
  case outcome {
    Ok(summary) -> save(Some(summary))
    Error(BadAnswer(_) as error) -> {
      use Nil <- result.try(save(None))
      Error(error)
    }
    // Not the article's fault, so it doesn't count as a try.
    Error(Unavailable(_) as error) -> Error(error)
  }
}
