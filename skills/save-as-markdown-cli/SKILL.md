---
name: save-as-markdown-cli
description: "Sets up and checks Save as Markdown's CLI edition (a Safari page, any app's selected text or documents picked in Finder to a .md file from the right-click menu; no window) via save-as-markdown-cli: where files go, what is copied, the Safari extension's state, silent update. Use when installing, inspecting or configuring save-as-markdown-cli, or when Save as Markdown with no window must be set from a terminal."
license: MIT
compatibility: "Apple silicon Mac, macOS 13+, with Save as Markdown's CLI edition installed (brew install geragarazagh/tap/save-as-markdown-cli)."
---

# Save as Markdown (CLI edition)

Save as Markdown puts «Save as Markdown» into the right-click menu: in Safari (a Safari Web Extension) it saves the page, and on selected text in any app (a Services item) it saves the selection, as a `.md` file named «YYYY-MM-DD HH-MM-SS Title.md». Title is the page's title in Safari, the selection's first line elsewhere. The same item on documents in Finder (docx, doc, odt, rtf, rtfd, html; several at once too) saves their text, each under the document's name, with headings and list numbers from Word and OpenDocument files (rtf and rtfd: list numbers, headings only as far as their size shows them; doc: the same of headings, and its list numbers are lost, so save it as docx first; footnotes and equations are not kept). The CLI edition has no window: every setting is a `save-as-markdown-cli` command, and updates install themselves silently. The system shows it as «Save as Markdown» with its icon. The windowed edition (`brew install geragarazagh/tap/save-as-markdown`) is the same app with a settings window; only one of the two is installed at a time (same bundle id, same settings).

## Locate the CLI

```sh
save-as-markdown-cli --help
```

If it is missing, install with `brew install geragarazagh/tap/save-as-markdown-cli`. The windowed edition has no command line.

## Set it up once

After `brew install`, first run the two commands it prints (`brew info save-as-markdown-cli` shows them again): `open` registers the Services item, `pluginkit -a` the Safari extension. Then:

```sh
save-as-markdown-cli status --json       # version, saveTo, folder, copy, safariExtension, lastUpdateCheck
save-as-markdown-cli safari-settings     # Safari opens at the extension: the user ticks it and allows websites
save-as-markdown-cli save-to desktop     # or downloads | documents | none | a folder under the home or /Volumes
save-as-markdown-cli copy none           # or markdown | path | file (with save-to none, copy is always markdown)
```

The Safari extension must be switched on by the user in Safari > Settings > Extensions (Safari's rule; no command can do it). The Services item is on by default; it may sit in the Services submenu when many services are on.

## Commands

- `status [--json]`: version, Save To, the folder it means, Copy (what a save puts on the clipboard), the Safari extension (on, off, unknown), the last update check.
- `save-to [desktop|downloads|documents|none|FOLDER]`: prints or sets where files go. `none` saves no file and copies the Markdown. A folder must exist and lie under the home folder or /Volumes.
- `copy [none|markdown|path|file]`: prints or sets the clipboard result: nothing, the Markdown, the saved file's path, or the saved file itself (a file URL, as Finder copies a file: Finder, Mail and chat apps paste it as a file).
- `safari-settings`: opens Safari's settings at this extension.
- `update`: checks now and installs a found update silently; prints its steps. Otherwise the app checks by itself after a save, at most once a day.
- `--version`, `--help`. Unknown commands and flags exit 1.

Nothing runs in the background: Safari runs the extension, macOS starts the Services helper for a save, and the app itself starts only for a command or its update check, then quits.

## Customizing & rebuilding from source

Clone `https://github.com/geragarazagh/save-as-markdown-cli`, read `AGENTS.md`, run `./build` (full Xcode with Icon Composer; the signing identity in `build`, the team in the Xcode project and the team prefix of the app group are the author's: put your own there, the extension and the app group need Developer ID signing).
