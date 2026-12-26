import gazeta/syndication.{Entry, Feed}
import gleam/list
import gleam/option.{None, Some}

pub fn rss_test() {
  assert syndication.parse(
      "\n<?xml version=\"1.0\"?><rss><channel><image><title>Logo</title></image><title><![CDATA[Tea & <b>toast</b>]]></title><item><title>One &amp;amp; two</title><link>\n https://a.example/1 </link><description>&lt;p&gt;Warm&lt;/p&gt;</description></item><item><title>Bad link</title><link>javascript:alert(1)</link></item></channel></rss>",
    )
    == Ok(
      Feed("Tea & toast", [
        Entry("One & two", Some("https://a.example/1"), "Warm"),
        Entry("Bad link", None, ""),
      ]),
    )
}

pub fn atom_test() {
  assert syndication.parse(
      "<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>Notes</title><entry><title type=\"html\">Olá &amp;amp; adeus</title><link rel=\"self\" href=\"https://a.example/self\"/><link href=\"https://a.example/1\"/><summary>Short</summary><content>Long</content></entry></feed>",
    )
    == Ok(
      Feed("Notes", [
        Entry("Olá & adeus", Some("https://a.example/1"), "Short"),
      ]),
    )
}

pub fn rss_1_test() {
  let assert Ok(Feed("Old", [Entry("One", Some("https://a.example/1"), "")])) =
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
