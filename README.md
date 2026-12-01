# MarkView

A small, lightweight, native Markdown viewer (and editor) for macOS.

> **About this project:** MarkView is a personal tool. I built it purely around my own needs —
> a fast way to read and lightly edit Markdown files on my Mac without opening a full editor
> or an Electron app. It is intentionally simple and has no roadmap beyond what I use day to day.
> I'm sharing it in case it's useful to someone else, as-is. Bug reports are welcome; see
> [CONTRIBUTING.md](CONTRIBUTING.md) for what to expect.

Swift + SwiftUI, with the system's WebKit for the preview — no Electron, ~9 MB app (universal).
Each window is one document; saving, versions and tabs come from macOS's own document system.

## Features

- **Three view modes** — source only (⌘1), split (⌘2), preview only (⌘3)
- **Source editor** — syntax highlighting, find/replace (⌘F), undo, autosave
- **Readable preview** — adjustable line length (default 50em), comfortable line height, light/dark
  theme, code highlighting, tables, task lists (clicking a checkbox in the preview toggles `[ ]` ↔ `[x]`
  in the source), footnotes, GitHub callouts (`> [!NOTE]`), YAML front matter table, relative images
- **Math** — LaTeX via KaTeX: `$inline$`, `$$display$$` blocks and ```` ```math ```` fences
  (`$5 and $10` stays plain text)
- **Diagrams** — ```` ```mermaid ```` fences rendered with Mermaid (flowcharts, sequence, pie, gantt…),
  following the light/dark theme; syntax errors are shown inline. KaTeX and Mermaid are bundled
  (works offline) and only loaded when a document actually uses them
- **Table of contents sidebar** — click to jump; the current section is highlighted while reading
- **Scroll sync** — in split mode the editor and preview scroll together (both directions)
- **Live reload** — if the file changes on disk (git, another editor, an AI tool…) and there are no
  unsaved edits, it reloads automatically
- **Find (⌘F)** — the native find/replace bar in the editor; a search bar with a match counter in the
  preview (Enter / ⇧Enter / ⌘G to navigate, ⌘E to use the selection)
- **Content width** — drag the edge of the text in the preview, or use the ↔ toolbar menu
  (Narrow / Medium / Wide / Full Width), ⌥⌘[ and ⌥⌘]
- **Quick Look** — select a `.md` file in Finder and press Space: same renderer
- Font size: ⌘+ / ⌘− / ⌘0 · optional serif preview font in the View menu
- Links to other `.md` files open in MarkView, web links open in your browser

## Install

There are no signed releases; build it from source:

```bash
git clone https://github.com/b3vet/markview.git
cd markview
scripts/install.sh            # build + ~/Applications/MarkView.app + ~/.local/bin/mdv
scripts/install.sh --default  # also make it the default app for .md files
```

Requirements: macOS 15+, Xcode / Swift 6 toolchain.

### Sharing a build

```bash
scripts/package.sh   # build/MarkView.zip (universal: Apple Silicon + Intel, macOS 15+)
```

Drag `MarkView.app` into Applications and open it. On first launch:

- **`mdv` command** — the app offers to install it (asks for an admin password, creates
  `/usr/local/bin/mdv`). Later: *MarkView menu → Install “mdv” Command…*
- **Quick Look** — enabled automatically once the app has been opened.
- **Double-click to open** — *MarkView menu → Make MarkView the Default Markdown App*.

The app is only ad-hoc signed (no Apple Developer ID / notarization), so macOS blocks a downloaded
copy on first launch. Open it via *System Settings → Privacy & Security → Open Anyway*, or run
`xattr -dr com.apple.quarantine /Applications/MarkView.app`.

## Command line

```bash
mdv README.md               # open (creates the file if it doesn't exist)
mdv docs/*.md               # open several files
mdv .                       # open README.md in a folder
cat notes.md | mdv          # preview stdin
```

## Project layout

```
Sources/MarkView/
  MarkViewApp.swift          App, menu commands, --register-default
  ContentView.swift          Window: sidebar (TOC) + toolbar + WorkspaceView
  WorkspaceController.swift  Editor (NSTextView) + preview (WKWebView), sync, file watching
  MarkdownHighlighter.swift  Editor syntax highlighting
  Outline.swift              Heading extraction (TOC), word count
  MarkdownDocument.swift     FileDocument
  PreviewFindBar.swift       Preview search bar
  SystemIntegration.swift    mdv install, default app, Quick Look registration, ⌘F routing
Sources/Shared/              PreviewPage (shared by the app and Quick Look)
Sources/MarkViewQL/          Quick Look extension (Contents/PlugIns/MarkViewQL.appex)
Resources/web/               preview.html/css/js + vendor (markdown-it, highlight.js, KaTeX, Mermaid)
Resources/QuickLook/         Extension Info.plist + entitlements
scripts/                     build.sh, install.sh, package.sh, make-icon.swift
bin/mdv                      CLI
samples/                     Markdown files for manual testing
```

## License

[MIT](LICENSE). Bundled third-party libraries keep their own licenses — see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
