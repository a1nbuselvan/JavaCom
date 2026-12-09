# JavaCom for macOS

A fast, native macOS Java editor, compiler, and runner built with SwiftUI and AppKit. JavaCom bundles **Eclipse Temurin JDK 21** inside `JavaCom.app` so students, competitive programmers, and Java developers can write, compile, test, and run Java **100% offline** with zero setup.

---

## Features

- **Zero-Setup Offline Execution:** Bundled Eclipse Temurin JDK 21 (`aarch64`) with automatic fallback to local system JDKs (`JAVA_HOME`, `/usr/libexec/java_home`, Homebrew OpenJDK).
- **Native AppKit Code Editor:**
  - Line-number gutter, syntax highlighting (including Java text blocks `"""`), auto-indent, bracket/quote auto-closing, and smart backspace.
  - Line comments (`⌘/`), block indent/outdent (`⌘]` / `⌘[`), Go to Line (`⌘L`), Find (`⌘F`), Undo/Redo (`⌘Z`), and adjustable font size (`⌘=` / `⌘-` / `⌘0`).
- **Compiler Diagnostics & Jump-to-Line:** `javac` errors and warnings appear in a clickable diagnostics bar—click or press `⌘E` to jump directly to the file, line, and column.
- **Auto-`.jar` Classpath Support:** Drop any `.jar` library into your project folder (or a subfolder) and JavaCom automatically adds it to `javac` and `java` `-cp`.
- **Interactive Console & Test Verification:**
  - Live `stdin` streaming (`Enter` to send, `⇧Enter` for newline, **EOF** button) and runaway-process termination (`⌘.` with `SIGKILL` fallback).
  - Pre-run **Input & Args Drawer (`⌘I`)** with **Command-Line Arguments (`args[]`)**, multi-line **Stdin**, and optional **Expected Output** comparison (`PASS` / `FAIL` with first mismatched line).
- **Built-in Learning & Accessibility:**
  - **Learn** tab (`⌘3`) with guided Java 21 lessons (Basics, `args[]`, Algorithms, Collections & Streams, Records & Pattern-Matching `switch`, Exceptions) and hands-on prompts.
  - **Projects** (`⌘2`) and **Run History** (`⌘4`) tabs, plus VoiceOver accessibility labels and a built-in **Shortcuts & Guide (`⇧⌘/`)**.

---

## Requirements & Architecture

- **Prebuilt bundle (`dist/JavaCom.dmg`):** **macOS 13 (Ventura) or later** on **Apple Silicon (`arm64`)**. Both the `JavaRun` executable and the bundled Temurin JDK 21 are `arm64`.
- **Building from source:** macOS 13+ with Xcode Command Line Tools (`swift` 5.9+).

---

## Install from the DMG

1. Download or open `dist/JavaCom.dmg`.
2. Drag **`JavaCom.app`** to **`Applications`**.
3. *(Unsigned / free GitHub release)* On first launch, if macOS Gatekeeper blocks the app because it is not notarized with a paid Apple Developer ID, clear the quarantine attribute once in Terminal:
   ```sh
   xattr -cr /Applications/JavaCom.app
   ```
   Or open **System Settings → Privacy & Security → Open Anyway**.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘R` | Save all, compile project, and run selected file |
| `⌘.` | Stop running program |
| `⌘K` | Clear console output |
| `⌘I` | Toggle Args, Stdin & Expected Output drawer |
| `⌘E` / `⇧⌘E` | Jump to next / previous compiler error or warning |
| `⌘/` | Toggle `//` line comments |
| `⌘]` / `⌘[` | Indent / outdent selected lines |
| `⌘L` | Go to line number |
| `⌘F` | Find inside editor or console |
| `⌘=` / `⌘-` / `⌘0` | Increase / decrease / reset font size |
| `⌘N` / `⌘O` / `⌘S` | New file / Open project folder / Save |
| `⌘\` | Toggle file sidebar |
| `⌘1` – `⌘4` | Switch Editor, Projects, Learn, History tabs |
| `⇧⌘/` | Open Keyboard Shortcuts & Guide |

---

## Development, Testing & Packaging

```sh
# Run unit tests (JavaComCoreTests)
make test

# Build debug / release binary
make build
make release

# Build JavaCom.app only, or both JavaCom.app + JavaCom.dmg
make app
make dmg
```

For a versioned, Developer ID–signed, and Apple-notarized release:

```sh
APP_VERSION=1.0.0 APP_BUILD=1 \
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notary-profile" \
./scripts/build-app.sh
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for module boundaries and design details, and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for Eclipse Temurin JDK licensing notices.
