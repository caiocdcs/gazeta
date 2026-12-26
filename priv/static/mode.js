// Changes between light, dark and the device's choice at once, and lets the
// server remember it. Without this file the button reloads the page.
const root = document.documentElement;

document.querySelector(".mode")?.addEventListener("submit", (event) => {
  event.preventDefault();
  const address = event.submitter.formAction;
  const mode = new URL(address).searchParams.get("mode");
  root.dataset.mode = mode;
  document.querySelector('meta[name="color-scheme"]').content =
    mode === "system" ? "light dark" : mode;
  // Each mode has its own button and only the current one shows.
  event.target.querySelector(`[data-of="${mode}"]`)?.focus({ focusVisible: false });
  fetch(address, { method: "POST", redirect: "manual", keepalive: true });
});
