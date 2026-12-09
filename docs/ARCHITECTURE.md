# JavaCom Architecture

JavaCom is built as a native macOS application (`SwiftUI` + `AppKit`) backed by a pure-Foundation core library (`JavaComCore`). The design separates deterministic logic, process lifecycle, and UI rendering so every non-UI subsystem is fast, thread-safe, and unit-tested.

## Module Boundaries

```text
Sources/
├── JavaComCore/                 # Zero-UI, Foundation-only, unit-tested core
│   ├── CommandArgs.swift        # Shell-style args[] parser & display formatter
│   ├── JavaLexical.swift        # UTF-16 tokenizer, smart indent, comment toggle, line jumps
│   ├── JavaSourceAnalysis.swift # Recursive project scan (.java + .jar), package resolution
│   ├── JavacDiagnostic.swift    # javac error/warning parser with caret column extraction
│   ├── OutputCollector.swift    # Lock-protected streaming UTF-8 decoder & coalescer
│   └── OutputMatcher.swift      # Normalized expected-output diff engine
└── JavaRun/                     # Native macOS app layer (SwiftUI + AppKit)
    ├── JavaRun.swift            # Window scene, menus, accessibility, sheets, panels
    ├── RunnerModel.swift        # MainActor state, JDK discovery, javac/java orchestration
    ├── EditorView.swift         # NSTextView + NSRulerView line-number gutter + responder actions
    └── ConsoleViews.swift       # Streaming console NSTextView & stdin/args text inputs
```

## Key Engineering Decisions

### 1. Deterministic Process & Pipe Lifecycle
- `SIGPIPE` is ignored at launch (`signal(SIGPIPE, SIG_IGN)`) so closing or crashing child processes never terminate the host UI.
- Parent file descriptors for child pipes are closed immediately after `Process.run()` to guarantee clean EOF propagation.
- Pre-run `batchStdin` is written in bounded `32 KB` chunks on a dedicated serial queue (`com.javarun.stdin-write`), preventing pipe deadlocks on payloads larger than the 64 KB macOS pipe buffer.
- `stopRun()` closes `stdin`, sends `SIGTERM`, and schedules a `400 ms` `SIGKILL` escalation fallback so tight infinite loops or uncooperative child threads always stop cleanly.

### 2. Streaming UTF-8 Coalescing (`OutputCollector`)
- Child stdout/stderr is read in `64 KB` raw byte chunks via `Darwin.read`.
- Incomplete trailing multi-byte UTF-8 sequences are held across chunk boundaries rather than corrupted with replacement characters.
- UI snapshots are coalesced on a `40 ms` cadence and capped at `4,000,000` characters so high-throughput loops cannot freeze the main thread or exhaust memory.
- `ConsoleTextView` performs incremental `NSTextStorage` appends while auto-scrolling only when the user is already near the bottom.

### 3. Native AppKit Editing (`CodeTextView` & `LineNumberRulerView`)
- Uses `NSTextView` + `NSRulerView` instead of webviews or SwiftUI `TextEditor` for responsive 60/120fps scrolling, native Find Bar (`⌘F`), undo stack (`⌘Z`), and VoiceOver accessibility.
- Syntax highlighting uses `NSLayoutManager` temporary attributes (`JavaTokenizer` in `JavaComCore`), avoiding mutating `NSTextStorage` attributes and preserving undo history; files above 20,000 UTF-16 units automatically debounce highlighting (`120 ms`).
- Editing commands (`⌘/`, `⌘]`, `⌘[`, smart `Enter`, smart backspace, pair wrapping) operate via `JavaEditorSupport` pure functions covered by `JavaComCoreTests`.

### 4. Reproducible Packaging (`scripts/build-app.sh`)
- Builds `JavaRun` in release mode, converts `Resources/AppIcon.png` into `AppIcon.icns`, optionally bundles `Resources/jdk` (stripping `src.zip` and `man/` to save space), generates `Info.plist` with explicit version metadata, signs (ad-hoc by default, or hardened-runtime Developer ID with `scripts/entitlements.plist` when `SIGN_IDENTITY` is set), and produces `dist/JavaCom.dmg`.
