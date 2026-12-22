# Tomm

Menu bar notes app for macOS (Swift / AppKit, SwiftPM, one dependency: Sparkle for auto-updates), inspired by apps like Tot and QuickDraft (own code, own palette; don't copy their assets). A row of colored "dots" (tabs) in the titlebar, one document per dot, live Markdown styling.

## Build & run

- `swift build` : debug build, quick compile check (no test suite).
- `./install.sh` : release build, kills the running app, installs to `/Applications/Tomm.app`, relaunches. Use this to ship a change to the user's installed copy.
- `./scripts/make-icon.sh` : regenerates `assets/Tomm.icns` (drawn by `scripts/make-icon.swift`); `build-app.sh` embeds it.
- `./build-app.sh` : builds `Tomm.app` in the repo only (`LSUIElement`, URL scheme `tomm://`, bundle id `io.github.hamzstramgram.tomm`, version from `VERSION`). Embeds `Sparkle.framework` and signs inside-out with the keychain's "Developer ID Application" identity + hardened runtime, ad hoc if none (`SIGN_ID=-` forces ad hoc).
- `./scripts/release.sh <version> [notes]` : ships an update. Bumps `VERSION`, builds, notarizes (`notarytool` keychain profile `tomm-notary`), staples, signs the zip with the Sparkle EdDSA key (keychain account `tomm`), writes a one-item `appcast.xml`, commits/tags `v<version>`, and publishes a GitHub release with the zip and appcast. The app's feed is `releases/latest/download/appcast.xml`, so the newest release must always carry an appcast. `NO_PUBLISH=1` stops after `dist/<version>/`. Never change the bundle id, `SUPublicEDKey` or the feed URL: installed copies would stop updating.
- If `open` fails with error -600 after install, just `open /Applications/Tomm.app` again.

## Layout (`Sources/Tomm/`)

- `main.swift` : themes, `Store` (persistence + iCloud backup), `DotButton`, `MainController` (window, dots, text view, status bar), `AppDelegate` (menu, status item, `tomm://` URL handling).
- `TommTextView.swift` : editing helpers (bold/italic wrapping, checkboxes, lists, smart paste, tables, date stamps, pasted images).
- `Markdown.swift` : `MarkdownStyler`, recomputes attributes from the Markdown source. Syntax markers are hidden except on the paragraph(s) holding the selection (`reveal`).
- `History.swift` : version snapshots under `history/dotN/`.
- `Reminders.swift` : `@date time` reminders as notifications, checkbox counting for badges.
- `Daily.swift` : the optional fixed Daily dot, one Markdown file per day.
- `HotKey.swift` : global show/hide shortcut (Carbon hot key, default ⌥N, configurable from the status item menu).

## Things to know

- **Storage is positional.** Dot i lives in `~/Library/Application Support/Tomm/dot{i+1}.rtf|txt`, with history in `history/dot{i+1}/`, and reminder ids keyed by index. Anything that inserts, deletes or reorders dots must shift/swap all of: `State` arrays (`rich`, `labels`, `locked`, `themeIDs`), content files, history dirs, reminders, `unlocked`, `taskCounts`. See `deleteDot` and `moveDot`; `Store.State` arrays must stay the same length.
- Theme identity is `themeIDs[i]` (stable per dot), not the position, so a dot keeps its color when others move or are deleted.
- Locked dots (Touch ID) are never backed up to iCloud Drive (`Store.backup` skips `lockedIndices`).
- The text view starts below the titlebar accessory via `window.contentLayoutGuide`; the window uses `.fullSizeContentView` with a transparent titlebar.
- Attached mode hides the window on `windowDidResignKey` unless `suspendAutoHide` or `pinned` is set. Set `suspendAutoHide` (and lower `window.level`) around modal alerts.
- UI is built in code (no storyboards/xibs); the app is UI-only, so verify behavior by running it. Compiling is not proof a UI change works.
- Updates: `SPUStandardUpdaterController` in `AppDelegate`; status item menu has "Check for Updates…" and "Update Automatically".
- **Daily dot** (status item menu → "Fixed Daily Dot"). `State.dailyThemeID` marks it (identity by theme, not index); it can't be moved, deleted or locked, and bypasses the positional `dotN` files: its text lives in `~/.tomm/daily/YYYY-MM-DD.md` (outside Application Support so other tools can reach it), shown day by day (picker in the status bar, ⌘[ / ⌘], resets to today when the window hides). A 2s timer reloads the file when another process edits it, unless the user has unsaved typing. No version history/reminders for it. `tomm://add?dot=daily` works.
