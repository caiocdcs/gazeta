# Themes

A theme is a folder with a `theme.css`. Panels say what they show and never how it looks, so every theme works with
every panel, including ones written after it.

```
data/themes/evening/theme.css
data/themes/evening/some-font.woff2
```

`just new-theme evening` makes one to start from. **Settings, Appearance** lists it at once, with a
preview that has one of everything. Choose it there, or in the config file:

```toml
[settings.appearance]
theme = "evening"
mode = "system"       # or "light", "dark"
```

Changes to the file show on reload. A theme of yours with the name of a built-in one takes its place. If the chosen
theme is gone, Gazeta uses `gazette`.

Anyone who can reach Gazeta can read the files of a theme, since the page to sign in uses them too.

## Light and dark

There is one stylesheet for both: give each color as `light-dark(<light>, <dark>)`. Gazeta decides which one counts, from
the `mode` setting, the button at the top right, which each browser remembers, or the device.

## What a theme sets

Set these on `:root`. All are optional.

| Name | What it is |
|---|---|
| `--paper`, `--ink` | background and text |
| `--soft` | text that matters less: sources, notes |
| `--rule` | lines |
| `--accent` | links under the pointer, errors, the stamp |
| `--field` | background of form fields |
| `--text`, `--display` | typefaces for text, and for titles |
| `--display-weight` | weight of titles |
| `--size`, `--leading` | size and line height of text |
| `--radius` | corners of buttons and fields |
| `--masthead` | size of the paper's name on an edition |
| `--page`, `--measure` | widest edition, and widest page of text |

Keep text at a contrast of 4.5 to 1 or more against `--paper`, in both modes.

## Going further

Any other rule in a `theme.css` wins over Gazeta's own, whatever its specificity, because those are in a cascade layer.
These classes stay the same between releases:

| Class | What it is |
|---|---|
| `.masthead`, `.dateline`, `.stamp` | the top of an edition; the stamp is there once you have finished it |
| `.bar`, `.pages`, `.mode` | the top of every page: the menu, and the button for light and dark |
| `.panel`, `.panel-list`, `.panel-stats`, … | a panel, and its `display` |
| `.row` | narrow panels that share a row |
| `.lead` | the main item of a panel |
| `.group`, `.group-lines` | items under one heading; the second when they are only titles |
| `.item`, `.line`, `.value`, `.source`, `.links` | an item and its parts |
| `.fold`, `.folded`, `.more` | a long text, what is cut on small screens, and what opens it |
| `.article`, `.summary`, `.body` | an article |
| `.missing` | the note that a panel could not be made today |
| `.finished` | the end of an edition |
| `.notice` | the note that a newer edition is there |

Fonts and images must be in the theme's folder, written from the root, such as `url(/themes/evening/some-font.woff2)`; the browser is told to load nothing from other sites but images.
`priv/themes/plain` is the shortest example, `priv/themes/gazette` the longest.
