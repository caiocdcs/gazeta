//// Draws cleaned HTML. It goes through Lustre like the rest of the page, so
//// text and attributes are escaped once more.

import gazeta/html.{type Node, Element, Text}
import gleam/list
import lustre/attribute.{attribute as attr}
import lustre/element
import lustre/element/html as page

pub fn view(nodes: List(Node)) -> List(element.Element(a)) {
  list.map(nodes, view_node)
}

fn view_node(node: Node) -> element.Element(a) {
  case node {
    Text(text) -> page.text(text)
    Element(tag:, attributes:, children:) -> {
      let extra = case tag {
        "a" -> [attribute.rel("noreferrer noopener")]
        "img" -> [attribute.loading("lazy")]
        _ -> []
      }
      let attributes =
        list.map(attributes, fn(attribute) { attr(attribute.0, attribute.1) })
      element.element(
        tag,
        list.append(attributes, extra),
        list.map(children, view_node),
      )
    }
  }
}
