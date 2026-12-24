# Inkwell for Android

A Markdown viewer for Android, written in Flutter. It doesn't edit or browse folders. It opens one file at a time and renders it the way the desktop preview does.

## What it does

- **Opening files:** Inkwell appears under "Open with" for Markdown files from OneDrive, Files, email attachments and other apps, and as a "Share" target. Started from the home screen, it offers the system file picker.
- **Rendering:** GitHub-flavoured Markdown (tables, task lists, strikethrough, autolinks, footnotes), code blocks with syntax highlighting, `$inline$`, `$$display$$`, `$$` blocks and ```` ```math ```` blocks. YAML front matter and HTML comments are hidden.
- **Raw HTML:** headings, links, images, lists, tables, `<details>`, `<kbd>`, `<sub>` and similar tags show like their Markdown equivalents. Other tags are dropped and their text kept.
- **Finding your way:** the outline button lists the headings and marks the section you're in. Tapping a footnote number shows the note without leaving the page.
- **Recent files:** the last 12 files are listed when you start Inkwell from the home screen, and behind the clock button in a document. A file opens where you stopped reading, even if other parts of it changed.
  - Android lets Inkwell read a picked file again, but seldom one that was opened from another app. It keeps a copy of those, and shows "Copy from" with the date when that's what you're reading. To see a newer version, open the file from the other app again.
  - The list and the copies stay in the app's private storage and aren't backed up. A copy is deleted when its file leaves the list.
- **Copying:** text can be selected, and each code block has a copy button.
- **Long documents:** only the part around the screen is laid out, so they open and scroll quickly. This changes a few things:
  - "Select all" covers only what's laid out in documents over 32 KB. Shorter ones are copied whole.
  - Tables over 75 rows repeat their header every 50 rows.
  - Code blocks over 150 lines are highlighted about 100 lines at a time, so a comment or string that spans two parts can get the wrong colour in the second.
  - Paragraphs over 16 KB, such as a log without blank lines, are split.
- **Look:** the desktop preview's colours and type, light or dark to match the phone.
- **Links:** web and email links open in their apps, and `#heading` links scroll to the heading.
- **Limits:** files up to 5 MB, as UTF-8 or UTF-16 with a byte-order mark.

Not supported:

- Images stored next to the file. Android only lets an app read the one file it was given. Web images and `data:` images work, SVG included.
- Mermaid diagrams, which show as code.
- HTML alignment (`align="center"`), and collapsing `<details>`, which always show open.

Because apps often label `.md` files `text/plain`, Inkwell also shows up under "Open with" for plain text files.

## Layout

| Path | What it is |
| --- | --- |
| `lib/main.dart` | App setup |
| `lib/src/viewer_page.dart` | The screen: opening files, link handling, empty and error states |
| `lib/src/sheets.dart` | The outline, recent files and footnote sheets |
| `lib/src/recent_files.dart` | The recent files: the list, reading positions and copies on disk |
| `lib/src/recent_list.dart` | The rows of the recent files |
| `lib/src/document_view.dart` | The scrolling page: lays out blocks near the screen, jumps to headings |
| `lib/src/markdown_view.dart` | Rendering a block: headings, code blocks, math, footnote references |
| `lib/src/inline_text.dart` | Inline formatting and math for headings and footnotes |
| `lib/src/images.dart` | Web, `data:` and SVG images |
| `lib/src/syntax.dart` | Math and HTML-comment syntax added to GitHub-flavoured Markdown |
| `lib/src/html.dart` | Raw HTML as Markdown elements |
| `lib/src/theme.dart` | The desktop palette and type |
| `lib/src/document.dart` | A file's bytes as a document: decoding, stripping front matter, splitting into blocks, finding headings and footnotes, reading positions |
| `lib/src/anchors.dart` | Heading slugs for `#links` |
| `lib/src/file_channel.dart` | The channel to `MainActivity.kt` |
| `android/app/src/main/AndroidManifest.xml` | "Open with" and "Share" registration |
| `android/app/src/main/kotlin/app/inkwell/viewer/MainActivity.kt` | Reads opened, shared, picked and recent files |

## Develop

Needs Flutter 3.50.1 and the Android SDK. With a phone connected (USB debugging on) or an emulator running:

```bash
cd mobile
flutter pub get
flutter test
flutter run
```

To try "Open with" from the emulator, push a file and open it from the Files app:

```bash
adb push notes.md /sdcard/Download/
```

The Mobile workflow runs `flutter analyze`, `flutter test` and a release build on every pull request that touches `mobile/`. The APK it attaches to the run is signed with a debug key, which is fine for trying a change but can't update an installed release.

## Release

1. Bump `version:` in `pubspec.yaml`: the name, and the number after `+`, which must go up every release or Android refuses the update (`0.1.0+1` → `0.1.1+2`).
2. Merge to main, then tag the merged commit and push the tag:

   ```bash
   git fetch origin && git tag mobile-v0.1.1 origin/main && git push origin mobile-v0.1.1
   ```

3. The Mobile release workflow builds a signed APK and attaches it to a draft pre-release. Publish the draft and install the APK on the phone. Android asks once to allow installs from the browser or file manager.

Keep mobile releases marked as pre-releases. The desktop app updates from `releases/latest`, which never points at a pre-release. Publishing a pre-release also doesn't trigger the WinGet workflow.

### Signing key

The workflow signs with an upload keystore from four repository secrets: `ANDROID_KEYSTORE_BASE64` (the `.jks` file, base64-encoded), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Make it once with `keytool` (it comes with Android Studio), outside the repository so it can't be committed by accident:

```bash
keytool -genkey -v -keystore ~/inkwell-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
base64 < ~/inkwell-upload.jks | tr -d '\n'   # paste the output into ANDROID_KEYSTORE_BASE64
```

Every update must be signed with the same key. If the keystore is lost, installed copies can't update and must be uninstalled first. Keep a backup somewhere safe, and never commit it (`mobile/.gitignore` ignores `*.jks` and `*.keystore` as a backstop).

Without the secrets, release builds fall back to the debug key, so local `flutter build apk --release` still works.
