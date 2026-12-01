# Contributing

Thanks for taking a look! A quick heads-up before you open anything:

MarkView is a **personal tool**. I built it for my own day-to-day Markdown reading and
writing on macOS, and I share it in case it's useful to someone else. That shapes how
contributions work:

- **Bug reports are very welcome.** Please include your macOS version, how you installed
  MarkView, and a small Markdown snippet that reproduces the problem.
- **Small fixes are welcome** — rendering bugs, crashes, typos, build issues.
- **New features:** please open an issue first. I want the app to stay small and
  lightweight, so I may say no to features I wouldn't use myself — even good ones.
  That's not a judgement on the idea; forking is completely fine and encouraged
  (the MIT license allows it).
- Response times are best-effort. This is a side project.

## Development

Requirements: macOS 15+, Xcode / Swift 6 toolchain.

```bash
scripts/build.sh        # build/MarkView.app (universal, ad-hoc signed)
scripts/install.sh      # build + install to ~/Applications, mdv to ~/.local/bin
```

The app itself builds with SwiftPM (`swift build`); the Quick Look extension is compiled
separately by `scripts/build.sh`, because app extensions need a custom entry point.

Handy for manual testing:

```bash
MV_SELFTEST=1    ~/Applications/MarkView.app/Contents/MacOS/MarkView samples/showcase.md
MV_SELFTEST=find ~/Applications/MarkView.app/Contents/MacOS/MarkView samples/showcase.md
```

The first runs a few interactions automatically (jump via TOC, scroll, toggle a checkbox);
the second exercises search and content width.

## Pull requests

- Keep PRs focused: one fix or feature per PR.
- Match the existing code style; no new dependencies without discussing it first.
- Make sure `scripts/build.sh` succeeds and check your change with `samples/showcase.md`
  (and `samples/math-and-diagrams.md` for math/diagram rendering).
- If you vendor or update a third-party library, update `THIRD_PARTY_NOTICES.md`.

By submitting a pull request you agree that your contribution is licensed under the
[MIT License](LICENSE) of this project.
