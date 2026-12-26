// Reading without a mouse. Every key does what a link or button on the page
// already does, so nothing depends on this file.
const click = (selector) => {
  // A connected part shows its own content in place of what the page had.
  for (const part of document.querySelectorAll("lustre-server-component")) {
    const found = part.shadowRoot?.querySelector(selector);
    if (found) return found.click();
  }
  document.querySelector(selector)?.click();
};

// The first link of each item.
const items = () =>
  [...document.querySelectorAll(".panels .item, .lines li")]
    .map((item) => item.querySelector("a[href]"))
    .filter(Boolean);

function move(step) {
  const links = items();
  if (links.length === 0) return;
  const current = links.indexOf(document.activeElement);
  const next = current < 0 ? (step > 0 ? 0 : links.length - 1) : current + step;
  const link = links[Math.min(Math.max(next, 0), links.length - 1)];
  link.focus({ preventScroll: true });
  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  link.scrollIntoView({ block: "center", behavior: calm ? "auto" : "smooth" });
}

const keys = {
  j: ["Next item", () => move(1)],
  k: ["Previous item", () => move(-1)],
  o: ["Open it; on an article, the original", () =>
    items().includes(document.activeElement)
      ? document.activeElement.click()
      : click(".actions a.button")],
  s: ["Save the article, or remove it", () =>
    click('.actions form[action$="/star"] button, .actions form[action$="/unstar"] button')],
  u: ["Mark the article unread, or read", () => click('.actions form[action$="read"] button')],
  p: ["Previous day", () => click('.dateline a[rel="prev"]')],
  n: ["Next day", () => click('.dateline a[rel="next"]')],
  g: ["Latest edition", () => location.assign("/")],
  "?": ["Show these keys", help],
};

function help() {
  let dialog = document.querySelector("dialog.keys");
  if (!dialog) {
    dialog = document.createElement("dialog");
    dialog.className = "keys";
    const list = document.createElement("dl");
    for (const [key, [does]] of Object.entries(keys)) {
      const name = document.createElement("dt");
      const text = document.createElement("dd");
      name.textContent = key;
      text.textContent = does;
      list.append(name, text);
    }
    const close = document.createElement("button");
    close.textContent = "Close";
    close.addEventListener("click", () => dialog.close());
    dialog.append(list, close);
    document.body.append(dialog);
  }
  dialog.open ? dialog.close() : dialog.showModal();
}

document.addEventListener("keydown", (event) => {
  if (event.ctrlKey || event.metaKey || event.altKey || event.isComposing) return;
  if (event.target.closest?.("input, textarea, select, [contenteditable]")) return;
  if (document.querySelector("dialog[open]") && event.key !== "?") return;
  const action = keys[event.key];
  if (!action) return;
  event.preventDefault();
  action[1]();
});
