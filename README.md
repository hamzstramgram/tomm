# Tomm

A tiny notes app that lives in your macOS menu bar. A row of colored dots sits in the titlebar: each dot is one note, styled as you type in Markdown.

**[⬇ Download the latest version](https://github.com/hamzstramgram/tomm/releases/latest)** (macOS 13 Ventura or later, Apple silicon and Intel)

Signed with a Developer ID and notarized by Apple. Tomm updates itself.

## Install

1. Download `Tomm-x.y.zip` from the [latest release](https://github.com/hamzstramgram/tomm/releases/latest).
2. Unzip it and drag **Tomm** into your **Applications** folder.
3. Open it. Tomm runs from the menu bar (no Dock icon). Press **⌥N** from any app to show or hide it.

Updates are offered automatically. You can also use **Check for Updates…** in the menu bar icon's right-click menu.

## Features

- **Dots**: one note per dot, each with its own color. Add, rename (double-click), reorder or delete them. Switch with ⌘1…⌘9.
- **Live Markdown**: headings, bold, italic, links, lists, checkboxes (⌘↩), tables, pasted images. Syntax markers stay hidden except on the line you are editing.
- **Version history** for each note (⌥⌘H).
- **Reminders**: write `@tomorrow 9h`, `@monday`, `@14:30` or `@2026-11-02 8h30` in a note to get a notification (English or French day names).
- **Touch ID lock** for private notes.
- **Daily dot** (optional): a note per day, stored as Markdown files in `~/.tomm/daily/`.
- **Find** (⌘F), date and time stamps (⇧⌘D, ⇧⌘T), export as Markdown.
- **Attached or floating** window, configurable global shortcut, launch at login, optional backup to iCloud Drive (locked notes are never backed up).
- **URL scheme** for scripts and automations:
  - `tomm://add?dot=2&text=Hello` appends text to a note
  - `tomm://set?dot=yellow&text=…` replaces a note's text
  - `tomm://copy?dot=1` copies a note to the clipboard
  - `tomm://show?dot=daily`, `tomm://toggle`, `tomm://hide`

Notes are stored locally in `~/Library/Application Support/Tomm`.

## Build from source

Requires Xcode command line tools (Swift 5.9+).

```sh
./build-app.sh   # builds Tomm.app in the repo
./install.sh     # builds, installs to /Applications and relaunches
```

Releases are published with `./scripts/release.sh <version>`. It builds, signs, notarizes, signs the update for Sparkle, and creates the GitHub release.

## Credits

Inspired by menu bar notes apps like Tot and QuickDraft. Not affiliated with them. Auto-updates by [Sparkle](https://sparkle-project.org).

## License

[MIT](LICENSE)
