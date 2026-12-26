//// The few icons there are, in the color of the text around them.

import gazeta/config.{type Mode, Dark, Light, System}
import lustre/attribute.{attribute as attr}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/svg

pub fn mode(mode: Mode) -> Element(a) {
  case mode {
    Light -> [
      svg.circle([attr("cx", "12"), attr("cy", "12"), attr("r", "4.2")]),
      line(
        "M12 2.5v2.3M12 19.2v2.3M2.5 12h2.3M19.2 12h2.3M5.3 5.3l1.6 1.6M17.1 17.1l1.6 1.6M5.3 18.7l1.6-1.6M17.1 6.9l1.6-1.6",
      ),
    ]
    Dark -> [line("M20 14.2A8.3 8.3 0 0 1 9.8 4 8.3 8.3 0 1 0 20 14.2Z")]
    System -> [
      svg.circle([attr("cx", "12"), attr("cy", "12"), attr("r", "8.5")]),
      svg.path([
        attr("d", "M12 3.5a8.5 8.5 0 0 1 0 17Z"),
        attr("fill", "currentColor"),
      ]),
    ]
  }
  |> html.svg(
    [
      attr("viewBox", "0 0 24 24"),
      attr("width", "22"),
      attr("height", "22"),
      attr("fill", "none"),
      attr("stroke", "currentColor"),
      attr("stroke-width", "1.7"),
      attr("stroke-linecap", "round"),
      attr("stroke-linejoin", "round"),
      attr("aria-hidden", "true"),
    ],
    _,
  )
}

fn line(path: String) -> Element(a) {
  svg.path([attr("d", path)])
}
