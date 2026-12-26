import gazeta/html
import gazeta/web/html_view
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import lustre/element

fn show(source: String) -> String {
  html.clean(source, Some("https://blog.example/posts/1"))
  |> html_view.view
  |> list.map(element.to_string)
  |> string.concat
}

pub fn ordinary_markup_survives_test() {
  assert show("<p>One <em>two</em><br>three</p><ul><li>a<li>b</ul>")
    == "<p>One <em>two</em><br>three</p><ul><li>a</li><li>b</li></ul>"
  assert show("a &amp; b &lt;i&gt;") == "a &amp; b &lt;i&gt;"
}

pub fn nothing_that_runs_gets_through_test() {
  [
    "<script>alert(1)</script>",
    "<p onclick='alert(1)' style='position:fixed'>x</p>",
    "<img src=x onerror=alert(1)>", "<a href='javascript:alert(1)'>x</a>",
    "<a href=' java&#10;script:alert(1)'>x</a>",
    "<a href='JaVaScRiPt:alert(1)'>x</a>",
    "<a href='data:text/html,<script>alert(1)</script>'>x</a>",
    "<svg onload=alert(1)><a href='javascript:alert(1)'>x</a></svg>",
    "<svg><style><img src=x onerror=alert(1)></style></svg>",
    "<math><mtext><img src=x onerror=alert(1)></mtext></math>",
    "<style>*{display:none}</style>",
    "<iframe src='https://evil.example'></iframe>",
    "<iframe srcdoc='<script>alert(1)</script>'></iframe>",
    "<noscript><p title='</noscript><img src=x onerror=alert(1)>'></noscript>",
    "<form action='https://evil.example'><input name=password></form>",
    "<object data=x><p>y</p></object>", "<base href='https://evil.example'>",
    "<meta http-equiv=refresh content='0;url=https://evil.example'>",
    "<scr<script>ipt>alert(1)</script>", "<img src='data:image/svg+xml,x'>",
    "<p><!--><img src=x onerror=alert(1)>-->",
  ]
  |> list.each(fn(source) {
    let shown = show(source)
    // Every tag left must be one of these, without other attributes.
    let tags = string.split(shown, "<") |> list.drop(1)
    list.each(tags, fn(tag) {
      let fine =
        list.any(["p>", "/p>", "div>", "/div>", "img alt "], fn(ok) {
          string.starts_with(tag, ok)
        })
      let inner = string.lowercase(tag)
      assert #(source, fine) == #(source, True)
      assert !string.contains(inner, " on")
      assert !string.contains(inner, "script:")
      assert !string.contains(inner, "evil")
    })
  })
}

pub fn links_and_images_become_absolute_test() {
  assert show("<a href='/about' target=_top>x</a>")
    == "<a href=\"https://blog.example/about\" rel=\"noreferrer noopener\">x</a>"
  let shown = show("<img src='http://img.example/a.jpg' alt='A'>")
  assert string.contains(shown, "src=\"https://img.example/a.jpg\"")
  assert show("<img src='https://t.example/p.gif' width=1 height=1>") == ""
  assert html.clean("<a href='/about'>x</a>", None) == [html.Text("x")]
}

pub fn dropping_ends_where_the_element_ends_test() {
  assert show("<p>a</p><script>b</script><p>c</p>") == "<p>a</p><p>c</p>"
  assert show("<p>a <input name=x> b</p>") == "<p>a  b</p>"
  assert show("<div><custom-tag>a <b>b</b></custom-tag> c</div>")
    == "<div>a <b>b</b> c</div>"
}

pub fn a_bare_ampersand_stays_test() {
  let text = fn(html) { html.clean(html, None) |> html.to_text }
  assert text("Q&A: tea & toast &amp; caf&eacute; &#233;")
    == "Q&A: tea & toast & café é"
  assert html.clean("<a href=\"https://a.example/?a=1&b=2&copy=3\">l</a>", None)
    |> html.links
    == ["https://a.example/?a=1&b=2&copy=3"]
}

pub fn text_test() {
  let text =
    html.clean(
      "<h2>Title</h2><p>One\n  <b>t</b>wo&nbsp;three</p><p>four</p>",
      None,
    )
    |> html.to_text
  assert text == "Title One two three four"
  assert html.excerpt(text, 100) == text
  assert html.excerpt(text, 12) == "Title One…"
}
