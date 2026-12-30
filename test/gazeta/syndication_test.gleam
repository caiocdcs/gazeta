import gazeta/syndication.{Entry, Feed}
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp

pub fn rss_test() {
  assert syndication.parse(
      "\n<?xml version=\"1.0\"?><rss><channel><image><title>Logo</title></image><title><![CDATA[Tea & <b>toast</b>]]></title><item><title>One &amp;amp; two</title><link>\n https://a.example/1 </link><description>&lt;p&gt;Warm&lt;/p&gt;</description></item><item><title>Bad link</title><link>javascript:alert(1)</link></item></channel></rss>",
    )
    == Ok(
      Feed("Tea & toast", [
        Entry("One & two", Some("https://a.example/1"), "Warm", None),
        Entry("Bad link", None, "", None),
      ]),
    )
}

pub fn atom_test() {
  assert syndication.parse(
      "<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>Notes</title><entry><title type=\"html\">Olá &amp;amp; adeus</title><link rel=\"self\" href=\"https://a.example/self\"/><link href=\"https://a.example/1\"/><summary>Short</summary><content>Long</content></entry></feed>",
    )
    == Ok(
      Feed("Notes", [
        Entry("Olá & adeus", Some("https://a.example/1"), "Short", None),
      ]),
    )
}

pub fn rss_1_test() {
  let assert Ok(Feed(
    "Old",
    [Entry("One", Some("https://a.example/1"), "", None)],
  )) =
    syndication.parse(
      "<rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><channel><title>Old</title></channel><item><title>One</title><link>https://a.example/1</link></item></rdf:RDF>",
    )
}

pub fn dangerous_or_broken_xml_is_refused_test() {
  list.each(
    [
      "",
      "<html><body>Sign in</body></html>",
      "<rss><channel>",
      "<!DOCTYPE rss [<!ENTITY a \"boom\">]><rss><channel><title>&a;</title></channel></rss>",
      "<!DOCTYPE rss [<!ENTITY a SYSTEM \"file:///etc/hosts\">]><rss><channel><title>&a;</title></channel></rss>",
    ],
    fn(xml) {
      assert syndication.parse(xml) == Error("this is not a feed")
    },
  )
}

pub fn dates_test() {
  let published = fn(tag, text) {
    let date = "<" <> tag <> ">" <> text <> "</" <> tag <> ">"
    let assert Ok(Feed(entries: [entry], ..)) =
      syndication.parse(
        "<rss xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><channel><item><title>A</title>"
        <> date
        <> "</item></channel></rss>",
      )
    entry.published
  }
  // All the same moment.
  list.each(
    [
      #("pubDate", "Wed, 23 Dec 2026 22:22:00 +0100"),
      #("pubDate", " 23 Dec 2026 21:22 GMT "),
      #("pubDate", "Wed, 23 Dec 2026 16:22:00 -0500"),
      #("dc:date", "2026-12-23T21:22:00Z"),
      #("published", "2026-12-23T22:22:00+01:00"),
      #("updated", "2026-12-23T21:22:00Z"),
    ],
    fn(date) {
      assert published(date.0, date.1)
        == Some(timestamp.from_unix_seconds(1_798_060_920))
        as date.1
    },
  )
  assert published("pubDate", "Fri, 1 Jan 2027 00:00:00 GMT")
    == Some(timestamp.from_unix_seconds(1_798_761_600))
  list.each(
    ["", "yesterday", "Wed, 23 Foo 2026 21:22:00 GMT", "23 Dec 2026 25:99 GMT"],
    fn(text) {
      assert published("pubDate", text) == None as text
    },
  )
}
