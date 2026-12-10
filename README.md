<picture><source media="(prefers-color-scheme: dark)" srcset="docs/icon-github-dark.png"><img src="docs/icon-github.png" width="128" alt="Save as Markdown icon"></picture>

# Save as Markdown CLI

Save as Markdown without its window: a Markdown clipper for Mac, set from the command line by a person or an AI agent. Save as Markdown in the right-click menu turns a Safari page or text selected in any app into a .md file, links and tables kept, a YouTube video with its transcript.

Apple silicon.

## Install

```sh
brew install geragarazagh/tap/save-as-markdown-cli
```

After a Homebrew install, open the app once and add its extension as `brew info save-as-markdown-cli` shows; then turn the extension on in Safari’s settings:

```sh
save-as-markdown-cli safari-settings
```

Or download [`SaveAsMarkdown.dmg`](https://github.com/geragarazagh/save-as-markdown-cli/releases/latest/download/SaveAsMarkdown.dmg).

## Commands

```text
Usage: save-as-markdown-cli status [--json]       version, Save To, folder, Copy, Safari extension, last update check
       save-as-markdown-cli save-to [VALUE]       prints or sets where files go: desktop | downloads | documents | none | FOLDER
       save-as-markdown-cli copy [VALUE]          prints or sets what goes to the clipboard: none | markdown | path | file
       save-as-markdown-cli safari-settings       opens Safari's settings at the extension (turn it on, allow websites)
       save-as-markdown-cli update                checks for an update now and installs it silently
       save-as-markdown-cli --version | --help
Saving is done from the right-click menu: «Save as Markdown» in Safari and in any app's selected text.
```

The same app with its window: [Save as Markdown](https://github.com/geragarazagh/save-as-markdown).
