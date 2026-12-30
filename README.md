# Inkwell

A fast markdown editor and viewer for Windows, built with Rust and Tauri 2.

- **Editor:** CodeMirror 6 with markdown highlighting, including highlighting inside fenced code blocks.
- **Rendering:** [comrak](https://github.com/kivikakk/comrak) in Rust, giving GitHub-flavoured markdown (tables, task lists, footnotes, strikethrough). Raw HTML is sanitized with ammonia.
- **Scroll sync:** the editor and preview stay aligned using comrak's `data-sourcepos` line anchors.
- **Math and diagrams:** `$inline$`, `$$display$$` and ```` ```math ```` blocks render with KaTeX, and ```` ```mermaid ```` blocks render with Mermaid. Both load only when a document uses them.
- **Tabs:** IDE-style tabs with temporary preview tabs, Ctrl+Tab switching, drag to reorder and session restore. Background tabs load only when first shown.
- **Sidebar (Ctrl+\\):** files (recent plus a folder tree), an outline of the document (Ctrl+Shift+O), folder search (Ctrl+Shift+F) and the Ask panel.
- **Several folders at once:** add folders to the sidebar from its folder menu or the command palette ("Add folder to sidebar…"), or drop folders on the window. Each shows as its own collapsible folder, they're remembered across restarts, and you can drag files between them. With no folder open, the sidebar follows the open document's folder.
- **Quick open (Ctrl+P):** fuzzy-find any document in the open folders; with several open, results show which folder each is in. Or paste a path: full, relative, quoted (Explorer's "Copy as path"), `~\`, `%APPDATA%\` or a `file:///` link, with `:42` or `#L42` to jump to a line. A folder's path adds it to the sidebar.
- **Writing:** GitHub's formatting shortcuts (Ctrl+B, Ctrl+I, Ctrl+E, Ctrl+K, Ctrl+Shift+7/8/.), and pasted screenshots saved to `./assets`.
- **Paste:** a URL pasted over selected text becomes a link, and rich text from a web page, Word or Google Docs arrives as markdown (headings, lists, links, tables). Ctrl+Shift+V pastes plain text.
- **Tables:** Tab and Shift+Tab move between cells and line the columns up; Tab in the last cell adds a row.
- **Scratch files (Ctrl+Shift+N):** a new, auto-named file (`scratch-2026-12-13-1432.md`) in a scratch folder that needs no open folder. Scratch files save as you type and close without asking, and one closed while empty goes to the Recycle Bin. "Open scratch folder" shows them in the sidebar, and "Scratch folder…" moves them somewhere else (the default is `%APPDATA%\app.inkwell.editor\scratch`). Rename one to `.txt` for plain text.
- **Hot exit:** quitting never asks to save. Unsaved edits, including untitled tabs, come back next time, and also survive crashes and update restarts.
- **Text and logs:** `.txt` and `.log` files open editor-only, without the preview or markdown formatting. Logs get line numbers, colored levels (ERROR, WARN, INFO, DEBUG) and timestamps, no wrapping, and follow new lines while scrolled to the end, like `tail -f`. Files that aren't UTF-8 (UTF-16, Windows-1252) open read-only so saving can't change their bytes. Files over 64 MB are refused.
- **Code, config and data:** web and script files (`.js`, `.ts`, `.tsx`, `.json`, `.css`, `.html`, `.vue`, `.py`, `.ps1`, `.sh`, `.sql`, `.yaml`, `.toml`, `.xml` and more), `.env` files (`.env`, `.env.local`, …) and config dotfiles like `.gitignore` and `.editorconfig` open editor-only with line numbers and syntax highlighting. `.csv` and `.tsv` show each column in its own color with a bold header row. They appear in the sidebar and workspace search too.
- **Export:** PDF (Ctrl+Shift+E), standalone HTML, and rich-text copy.
- **External changes:** open files are polled for changes. A tab with no unsaved edits reloads quietly, keeping scroll position and undo history; otherwise you're asked first.
- **Window:** Windows 11 Mica, a custom title bar, light and dark themes, and drag-and-drop to open files.

## Install

```bash
winget install TaylorAckley.Inkwell
```

Or download the installer from the [latest release](https://github.com/TaylorAckley/inkwell/releases/latest). Either way, Inkwell updates itself after that.

## Android

`mobile/` is a read-only Inkwell for Android, written in Flutter. It shows up under "Open with" for Markdown files (from OneDrive, Files, email and so on) and renders them in the desktop preview's style. See [mobile/README.md](mobile/README.md).

## Claude

Inkwell can use Claude with your own API key from [console.anthropic.com](https://console.anthropic.com/settings/keys) (billed by Anthropic, separately from a Claude subscription). The key is stored in Windows Credential Manager and only the Rust side reads it; text leaves your machine only when you use one of these:

- **Ctrl+J:** rewrite the selection, or the paragraph at the cursor: improve, fix grammar, shorten, change tone, turn into a list or table, or a custom instruction. The suggestion appears under the text; Enter accepts, Esc discards.
- **Ask panel (Ctrl+Shift+J):** chat about the open document. Answers can be copied or inserted at the cursor.
- **Design a page:** turn the document into a styled, self-contained HTML page (report, one-pager, article, slides, docs), previewed in a sandbox and saved as HTML or PDF. Generated pages can't run scripts or load anything from the network.

Pick Claude Opus 5.5 (default) or Claude Haiku 5.5 in **⋯ → AI settings**.

`inkwell --html-to-pdf page.html out.pdf` prints an HTML file to PDF without opening the editor.

## Develop

```bash
npm install
npm run tauri dev
```

## Build

```bash
npm run tauri build
```

This produces `target/release/inkwell.exe` and an NSIS installer that registers `.md` file associations.

> **Long paths:** if the project sits in a deeply nested folder, MSVC's linker can hit the 260-character path limit (`LNK1104`). Fix it by setting `CARGO_TARGET_DIR` to a short path, or by enabling Windows long-path support.

## Release

Inkwell updates itself from the latest published GitHub release: it checks at startup and every six hours, downloads in the background, and offers to restart. Updates are signed, and the app only installs builds signed with the release key.

Bump the version in all three manifests and their lockfiles (CI builds with `--locked`, so a stale `Cargo.lock` fails):

1. `npm version 0.2.0 --no-git-tag-version` (updates `package.json` and `package-lock.json`)
2. Set `version` in `src-tauri/Cargo.toml` and `src-tauri/tauri.conf.json`
3. `cargo update --workspace --manifest-path src-tauri/Cargo.toml` (updates only inkwell's own entry in `Cargo.lock`)

Commit all five files and merge to main. Then tag the merged commit on `origin/main` (not your local `HEAD`, which may still be the release branch) and push the tag. The workflow refuses a tag that differs from `tauri.conf.json`:

```bash
git fetch origin && git tag v0.2.0 origin/main && git push origin v0.2.0
```

The Release workflow builds and signs the installer and attaches it, with the `latest.json` the updater reads, to a draft release on GitHub. Publishing the draft is what ships the update to installed copies.

Publishing also runs the WinGet workflow, which opens a pull request to [microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs) for the new version. It needs a `WINGET_TOKEN` secret (a classic token with the `public_repo` and `workflow` scopes, from an account with a fork of winget-pkgs). Without the `workflow` scope, syncing the fork can fail: sync it on GitHub and rerun the workflow. `winget/` holds the manifests from the first submission.

The workflow reads the signing key from the `TAURI_SIGNING_PRIVATE_KEY` repository secret (the key file has no password). A local `tauri build` needs the same key in that environment variable, or it fails at the signing step. If the key is lost, installed copies can't update and must be reinstalled by hand.

## Layout

| Path | What it is |
| --- | --- |
| `src-tauri/src/main.rs` | Tauri commands: render, read, write (atomic), folder listing, file watcher, CLI args |
| `src-tauri/src/markdown.rs` | comrak options and the ammonia sanitizer |
| `src-tauri/src/workspace.rs` | Quick-open file list and search across the sidebar's folders, pasted-image saving |
| `src-tauri/src/paths.rs` | Works out what a path pasted into quick open points at |
| `src-tauri/src/shell.rs` | Create, rename, delete, reveal, terminal and editor launching |
| `src-tauri/src/pdf.rs` | WebView2 PrintToPdf, and printing generated pages in a locked-down hidden window |
| `src-tauri/src/ai.rs` | Claude API client: key storage, streaming, cancellation |
| `src/main.ts` | Tabs and documents, editor, preview pipeline, scroll sync, file ops, menus, shortcuts |
| `src/tabs.ts` | Tab strip |
| `src/sidebar.ts`, `src/outline.ts`, `src/search.ts` | Sidebar panels |
| `src/palette.ts` | Quick-open palette and fuzzy matching |
| `src/format.ts`, `src/images.ts` | Formatting shortcuts, image paste |
| `src/ai.ts`, `src/aiedit.ts`, `src/ask.ts`, `src/design.ts` | Claude: client and settings, Ctrl+J edits, Ask panel, page designer |
| `src/rich.ts` | Lazy KaTeX and Mermaid rendering with caches |
| `src/editor-theme.ts` | CodeMirror theme and highlight style |
| `src/styles.css` | Design tokens (light/dark), chrome, preview typography |
| `mobile/` | The Android viewer (Flutter) |

## License

MIT. See [LICENSE](LICENSE).
