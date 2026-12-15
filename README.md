# SimpleMath

A small native macOS app (SwiftUI, under 1 MB) that typesets LaTeX formulas with your installed TeX distribution.

![SimpleMath main window](docs/screenshots/main-window.png)

Type LaTeX at the top and see it typeset below as you type. Every formula is saved to a searchable library, and the
result can be copied, dragged or exported as a small PDF, PNG, SVG or EPS. Press **⌃⌥M** anywhere for a
Spotlight-style quick-entry panel that puts the image on your clipboard.

| Quick entry | Completion | Style |
|---|---|---|
| ![Quick entry](docs/screenshots/quick-entry.png) | ![Completion](docs/screenshots/completion.png) | ![Style popover](docs/screenshots/style-popover.png) |

![Chalkboard theme](docs/screenshots/themes.png)

## Requirements

- macOS 15 or later (built and tested on macOS 27, Apple silicon)
- A TeX distribution: [MacTeX](https://tug.org/mactex/), BasicTeX, or Homebrew `texlive`
- To build: the Xcode Command Line Tools (full Xcode is not needed)

## Install

```sh
git clone https://github.com/co-NP/SimpleMath.git
cd SimpleMath
./scripts/build-app.sh
cp -R build/SimpleMath.app /Applications/
```

The app is signed for local use only (ad hoc), not notarized, so build it on the Mac where you will use it.

The app looks for TeX in `/Library/TeX/texbin`, `/opt/homebrew/bin`, `/usr/local/bin` and `/opt/local/bin`. You can
set a different folder in Settings › General.

## Features

| | |
|---|---|
| Library | Every formula is saved automatically in the sidebar, with a thumbnail of its last render. You can search, star (⇧⌘L), duplicate (⌘D) and delete them. ⌘N starts a new formula. |
| Quick entry | Press **⌃⌥M** anywhere for a Spotlight-style panel with a live preview. ⏎ copies the image (PDF + PNG), files the formula in your library and closes, so you can paste straight into Keynote, Mail or Pages. ⇧⏎ adds a new line, ⌘⏎ opens the formula in the main window, and Esc or clicking elsewhere closes. Completion works here too. The app you were in stays in front. |
| Menu bar | An optional menu-bar icon offers quick entry, the main window, and your six most recent formulas (click to copy the image). While it is on, SimpleMath keeps running after you close the window, so the shortcut keeps working. Configure both in Settings › General. |
| Live render | Renders 0.35 s after you stop typing. Uses pdflatex, xelatex or lualatex and takes about 0.4 s. |
| Multi-line | In **Math** mode, separate lines with `\\` and align with `&`. You can also paste `align*`, `gather`, `alignat`, `multline`, `equation`, `\[…\]` or `$…$`. These become their inner forms (`aligned`, …), so the output stays tightly cropped. |
| Text mode | The input is used as a document body: TikZ, tables, mixed text. |
| Style | 13 math fonts, the font for `\text{}`, size, display or inline style, line spacing, margin, and a boxed formula with its own padding, line width and color. |
| Colors | Foreground, background, a separate color for function names (`\sin`, `\lim`, `\operatorname`…), frame color, transparent background, and six themes. |
| Macros and packages | Editable in Settings, with line numbers and error highlighting. |
| Editor | Line numbers and syntax colors. Typing `\` suggests about 300 commands with symbol previews, plus your own macros (↑↓ to choose, ⏎ or ⇥ to insert). `{ ( [` close automatically, `\left(` adds `\right)`, `\begin{env}` adds `\end{env}`, and matching brackets are highlighted. Errors are underlined in place. |
| Style popover | Math and text font, size, display or inline style, boxed, themes, function-name color, and canvas fill (⌥⌘T). |
| Canvas | The formula is fitted to the window until you zoom by hand. The canvas is neutral with a dot grid, or filled with the formula's background. Click to copy (a confirmation appears), drag into another app, or right-click for more. |
| Zoom | Fit (⌘9), ⌘+ / ⌘− / ⌘0, pinch, or the slider. The preview is vector, so it stays sharp. |
| Export | PDF (⌘E), PNG at 1×–8× (⇧⌘E), SVG and EPS (through `pdftocairo`). Copy as PDF+PNG (⇧⌘C). You can also drag the preview into another app. |
| Errors | The TeX error is shown with its location in the formula, macros, preamble or settings. The line is highlighted in its editor, and the full log is one click away. |

## Configuration

Settings (⌘,) and three plain files edit the same configuration. A change in either place applies at once.

```
~/Library/Application Support/SimpleMath/
    settings.json    style, colours, engine
    macros.tex       \newcommand … definitions
    preamble.tex     \usepackage … lines
    Library/         formulas.json and thumbnails (the sidebar)
```

`settings.json` (every key is optional, so leave out what you don't need):

```json
{
  "displayStyle": true,
  "mathFont": "times",
  "textFont": "sans",
  "fontSize": 12,
  "boxed": true,
  "boxPadding": 4,
  "boxRule": 0.4,
  "rowSpacing": 3,
  "padding": 2,
  "colors": {
    "foreground": "#000000",
    "background": "#FFFFFF",
    "functions": "RoyalBlue",
    "box": "red!60!black"
  },
  "transparentBackground": false,
  "engine": "pdflatex",
  "mode": "math",
  "pngScale": 4,
  "texPath": ""
}
```

- `mathFont`: `computer-modern`, `latin-modern`, `times`, `palatino`, `charter`, `libertinus`, `utopia`, `kp`,
  `euler`, `concrete`, `noto`, `fira-sans`, `cm-bright`
- `textFont` (text inside math, e.g. `\text{for all}`): `auto`, `serif`, `sans`, `mono`
- Colors: `"#RRGGBB"`, or any xcolor name or expression: `blue`, `RoyalBlue` (dvipsnames), `Crimson` (svgnames),
  `blue!60!black`. Use `""` for `functions` or `box` to match the foreground.
- If a value is invalid, the app falls back to its default and shows a note saying what was wrong. It never stops
  rendering because of a bad value.

Set `SIMPLEMATH_CONFIG_DIR` to use a different folder.

## Testing

```sh
swift build
SIMPLEMATH_CONFIG_DIR=/tmp/sm-cfg SIMPLEMATH_SELFTEST=/tmp/sm-shots .build/debug/SimpleMath
```

This debug-only self-test drives the real app. It types into the editor to check completion, bracket pairing and
environments, and it exercises the library, fit zoom, the error strip and the style popover. It opens every Settings
tab and creates and destroys the editors many times, and it edits settings.json from outside the app.
It saves window snapshots to the output folder and exits non-zero if any check fails.

## Layout

```
Sources/SimpleMath/
  SimpleMathApp.swift   app, window, menus and shortcuts
  ContentView.swift     split view, toolbar, log sheet
  TeXEditor.swift       NSTextView editor with TeX colouring
  PreviewView.swift     vector preview, zoom, error banner, status bar
  SettingsView.swift    Settings window (General, Style, Colors, Macros, Preamble)
  StyleConfig.swift     settings.json model, fonts, colours, themes
  ConfigFiles.swift     config folder, JSON decoding, folder watcher
  AppModel.swift        state, config sync, debounced rendering, export
  SidebarView.swift     formula library sidebar
  History.swift         formula library storage and thumbnails
  StylePopover.swift    toolbar style popover
  Completion.swift      command catalog and completion popup
  QuickEntry.swift      quick-entry panel
  HotKey.swift          global shortcut (Carbon, no Accessibility permission needed) and recorder
  SelfTest.swift        debug-only scripted UI test
  TeXDocument.swift     builds the standalone .tex and maps lines back to the input
  LaTeXRenderer.swift   runs TeX in a temp dir, parses errors, pdftocairo
scripts/                build-app.sh, make-icon.swift
```

Note: the macOS 27 SDK implements `@State` as a macro, and the macro plugin only ships with full Xcode. The code
therefore avoids `@State`, so it builds with the Command Line Tools alone. The editor uses TextKit 1 on purpose: on
macOS 27, a TextKit 2 `NSTextView` that SwiftUI tears down can crash in `-[_NSTextViewportElementView dealloc]`.

## License

MIT. See [LICENSE](LICENSE).
