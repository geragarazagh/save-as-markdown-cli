# AGENTS.md — Save as Markdown (CLI edition)

Save as Markdown with no window: «Save as Markdown» in the right-click menu saves a Safari page (Safari Web Extension) or any app's selected text (Services item) as a .md file; every setting the window had is a `save-as-markdown-cli` command and Sparkle updates install silently. The windowed edition is a separate repo (geragarazagh/save-as-markdown); this one is a copy of its source with the settings window cut out. A fix in the function code (the extension's Resources and handler, the Services helper, `Shared/MarkdownFile.swift` apart from `startAppForUpdates`) goes into both repos. Opus 5.5, 2026-12-09.

## Architecture

- `app/Save as Markdown/Save as Markdown/AppDelegate.swift` — entry. With a command: `CLI.swift`. Without one (a save started it, `open`, Sparkle's relaunch): launch the Services helper so Launch Services registers it, `NSUpdateDynamicServices`, the update run, quit. LSUIElement, no window, nothing left running.
- `CLI.swift` — `save-as-markdown-cli`: `status [--json]`, `save-to [desktop|downloads|documents|none|FOLDER]`, `copy [none|markdown|path|file]` (file: the saved file on the pasteboard as a file URL, as Finder copies it), `safari-settings`, `update`, `--version`, `--help`; unknown commands and flags exit 1. Commands refuse to run when the process was launched as an app (`answersForItself`). Sandboxed: «~» and relative paths are resolved against the real home and the shell's PWD, not the container's.
- `Updates.swift` — Sparkle 2.10.1 with a user driver that shows nothing. A plain launch checks when the last check is ≥ 1 h old (background check: automatic download, installed at once in `willInstallUpdateOnQuit`), or runs a user-initiated check when the CLI left `update.request` in the app group's container, writing its steps to `update.log` there.
- `Shared/MarkdownFile.swift` — settings (app group `4PWXU4KC48.com.geragaraza.SaveAsMarkdown`) and the one writer; `Settings.startAppForUpdates()` (CLI edition only) starts the app after a save when a day has passed since the last start.
- `Save as Markdown Extension/` — the Safari Web Extension (extract.js, defuddle.js, background.js; native handler calls `MarkdownFile.deliver`).
- `selection.js` (the extension, on every page) and `Shared/PageSource.swift` — a selection saved in Safari begins with its page’s title and address, as a page does: the right click hands them to the app group (one record, gone once used or after two minutes), the helper takes them when the text’s first or last forty letters agree. No record, no address: WebKit’s own web archive names the address the page was first loaded from.
- `Save as Markdown Service/` — the windowless Services helper, built by `./build` with swiftc; its failure alert («The selection was not saved.») is the function's, kept.

## Build

- `./build` — Developer ID signed app in `out/` (Xcode project for the app and appex, swiftc for the helper, Sparkle from vendor/ with a pinned checksum, Defuddle pinned by sha256). `./build install` — notarise, staple, install to `~/.local/apps/Save as Markdown.app`, register app, helper and appex, link `~/.local/bin/save-as-markdown-cli`, check that pluginkit lists exactly one appex, the installed one.
- `VERSION=… FEED=… ./build` only for a local update test (an http FEED also allows plain http in that build).
- Release: `~/.local/share/signing/release .` (notarised app, SaveAsMarkdown.dmg, `appcast.xml` for `releases/latest/download/appcast.xml` of this repo).

## Invariants

- **No window of the app's own**: no NSWindow or NSAlert in the app target; what the function shows stays (Safari's «!» on the toolbar button, the helper's failure alert). Nothing runs in the background; no login item.
- **Same bundle ids as the windowed edition** (`com.geragaraza.SaveAsMarkdown`, `.Extension`, `.Service`): settings and Safari's permission carry over; the two are alternatives (cask `conflicts_with`), never installed together.
- **Settings never written for Sparkle**: automatic updates come from Info.plist only, so the windowed edition, sharing the sandbox container, stays asking.
- **One registered copy**: Launch Services and pluginkit must know only the installed bundle (two copies give Safari two extensions); `build` forgets every copy it makes.
- **Not in /Applications**: installed where Spotlight does not index apps (Homebrew's Caskroom, `~/.local`).
