import AppKit
import Darwin
import Foundation
import JavaComCore

struct JavaSnippet: Identifiable {
    let id = UUID()
    let category: String
    let level: String
    let title: String
    let subtitle: String
    let lessonNote: String
    let tryPrompt: String
    let fileName: String
    let code: String
}

struct RunHistoryEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let className: String
    let exitCode: Int32
    let elapsedSeconds: Double
    let output: String
    let assertionPassed: Bool?

    var succeeded: Bool { exitCode == 0 && (assertionPassed ?? true) }
}

@MainActor
final class RunnerModel: ObservableObject {
    @Published var projectURL: URL
    @Published var recentProjects: [URL] = []
    @Published var files: [URL] = []
    @Published private(set) var jarFiles: [URL] = []
    @Published var selectedFile: URL?
    @Published private(set) var documentVersion = 0
    @Published private(set) var lineCount = 1
    @Published var cursorLine = 1
    @Published var cursorColumn = 1
    @Published var jumpRequest: EditorJumpRequest?

    @Published var output = "Choose a Java project or start with Main.java."
    @Published private(set) var outputGeneration = 0
    @Published var isRunning = false
    @Published var status = "Ready"
    @Published var exitSummary = "READY"
    @Published var activeTab = "Editor"

    @Published private(set) var hasLocalJDK = false
    @Published private(set) var jdkVersionLabel = "CHECKING..."
    @Published private(set) var isCheckingForJDK = true

    @Published var history: [RunHistoryEntry] = []
    @Published var diagnostics: [JavacDiagnostic] = []
    @Published var selectedDiagnosticIndex: Int?

    @Published var stdinInput = ""
    @Published var batchStdin = "" { didSet { persistRunConfig() } }
    @Published var programArgs = "" { didSet { persistRunConfig() } }
    @Published var expectedOutput = "" { didSet { persistRunConfig() } }
    @Published private(set) var lastAssertion: OutputAssertionResult?
    @Published private(set) var stdinClosed = false
    private var isRestoringRunConfig = false

    @Published var editorFontSize: CGFloat {
        didSet {
            let clamped = min(max(editorFontSize, 10), 24)
            if clamped != editorFontSize {
                editorFontSize = clamped
                return
            }
            UserDefaults.standard.set(Double(clamped), forKey: Self.fontSizeKey)
        }
    }

    var source = ""
    private var draft = ""
    private var localJavaHome: URL?
    private var pendingSave: DispatchWorkItem?
    private let saveQueue = DispatchQueue(label: "com.javarun.source-save", qos: .utility)
    private let stdinQueue = DispatchQueue(label: "com.javarun.stdin-write", qos: .userInitiated)
    private var runningProcess: Process?
    private var stdinPipe: Pipe?
    private var activeCollector: OutputCollector?
    private var activeRunID: UUID?
    private var runCancelled = false
    private var jumpNonce = 0

    private static let recentProjectsKey = "com.javarun.recentProjects"
    private static let fontSizeKey = "com.javarun.editorFontSize"
    private static let lastProjectKey = "com.javarun.lastProjectPath"
    private static let lastFileKey = "com.javarun.lastSelectedFilePath"
    private static let runConfigKeyPrefix = "com.javarun.runConfig::"

    private struct ProjectRunConfig: Codable {
        var programArgs: String
        var batchStdin: String
        var expectedOutput: String
    }

    static let snippets: [JavaSnippet] = [
        JavaSnippet(
            category: "Basics",
            level: "Beginner",
            title: "Hello World",
            subtitle: "Minimal runnable entry point",
            lessonNote: "Every standalone Java program starts inside `public static void main(String[] args)`. The file name must match the public class name (`HelloWorld.java`).",
            tryPrompt: "Try changing `println` to `printf(\"Hello, %s!%n\", \"Java 21\")`.",
            fileName: "HelloWorld.java",
            code: """
            public class HelloWorld {
                public static void main(String[] args) {
                    System.out.println("Hello, Java!");
                }
            }
            """
        ),
        JavaSnippet(
            category: "Input & CLI",
            level: "Beginner",
            title: "Scanner User Input",
            subtitle: "Read interactive lines from stdin",
            lessonNote: "Use `Scanner(System.in)` for interactive prompts or paste multi-line test inputs in the Input drawer (⌘I) before pressing Run (⌘R).",
            tryPrompt: "Open Input (⌘I), type a name, press Run (⌘R), or try interactive mode directly!",
            fileName: "InputDemo.java",
            code: """
            import java.util.Scanner;

            public class InputDemo {
                public static void main(String[] args) {
                    try (Scanner scanner = new Scanner(System.in)) {
                        System.out.print("Enter your name: ");
                        String name = scanner.hasNextLine() ? scanner.nextLine() : "Friend";
                        System.out.println("Welcome, " + name + "!");
                    }
                }
            }
            """
        ),
        JavaSnippet(
            category: "Input & CLI",
            level: "Beginner",
            title: "Command-Line Arguments",
            subtitle: "Read `args[]` passed at launch",
            lessonNote: "Arguments typed into the Args field in the Input drawer (⌘I) arrive in `String[] args`, supporting quoted strings with spaces.",
            tryPrompt: "Open Input (⌘I), enter `alpha \"beta gamma\" 42` in Args, and run.",
            fileName: "ArgsDemo.java",
            code: """
            public class ArgsDemo {
                public static void main(String[] args) {
                    System.out.println("Received " + args.length + " argument(s):");
                    for (int i = 0; i < args.length; i++) {
                        System.out.printf("  args[%d] = %s%n", i, args[i]);
                    }
                }
            }
            """
        ),
        JavaSnippet(
            category: "Algorithms",
            level: "Beginner",
            title: "Fibonacci Loop",
            subtitle: "Iterative O(n) sequence calculation",
            lessonNote: "Iterative loops avoid stack overflow and redundant recursion, running in linear time with O(1) extra memory.",
            tryPrompt: "Set Expected Output to `0 1 1 2 3 5 8 13 21 34` in the Input drawer to verify automatically.",
            fileName: "Fibonacci.java",
            code: """
            public class Fibonacci {
                public static void main(String[] args) {
                    int a = 0, b = 1;
                    for (int i = 0; i < 10; i++) {
                        System.out.print(a + (i < 9 ? " " : "\\n"));
                        int next = a + b;
                        a = b;
                        b = next;
                    }
                }
            }
            """
        ),
        JavaSnippet(
            category: "Collections",
            level: "Intermediate",
            title: "Collections & Streams",
            subtitle: "Immutable List, Map, and Stream pipeline",
            lessonNote: "`List.of` and `Map.of` create immutable collections. Streams let you express filter-map-collect transformations declaratively.",
            tryPrompt: "Try sorting the filtered stream with `.sorted()` before `.forEach(...)`.",
            fileName: "CollectionsDemo.java",
            code: """
            import java.util.List;
            import java.util.Map;

            public class CollectionsDemo {
                public static void main(String[] args) {
                    List<String> languages = List.of("Java", "Swift", "Kotlin", "Rust");
                    languages.stream()
                        .filter(lang -> lang.length() >= 4)
                        .map(String::toUpperCase)
                        .forEach(System.out::println);

                    Map<String, Integer> scores = Map.of("Alice", 95, "Bob", 88);
                    System.out.println("Scores: " + scores);
                }
            }
            """
        ),
        JavaSnippet(
            category: "Modern Java",
            level: "Intermediate",
            title: "Records & Switch Patterns",
            subtitle: "Java 21 records and text blocks",
            lessonNote: "Records generate constructors, `equals`, `hashCode`, and `toString` automatically. Java 21 switch expressions make branching concise and exhaustive.",
            tryPrompt: "Add a `Circle(double radius)` record implementing `Shape` and handle it in `area(...)`.",
            fileName: "RecordDemo.java",
            code: """
            public class RecordDemo {
                sealed interface Shape permits Point, Rect {}
                record Point(int x, int y) implements Shape {
                    double distanceToOrigin() {
                        return Math.hypot(x, y);
                    }
                }
                record Rect(double width, double height) implements Shape {}

                static String describe(Shape shape) {
                    return switch (shape) {
                        case Point p -> String.format("Point(%d, %d) dist=%.2f", p.x(), p.y(), p.distanceToOrigin());
                        case Rect r -> String.format("Rect(%.1f x %.1f) area=%.2f", r.width(), r.height(), r.width() * r.height());
                    };
                }

                public static void main(String[] args) {
                    System.out.println(describe(new Point(3, 4)));
                    System.out.println(describe(new Rect(5, 2.5)));
                }
            }
            """
        ),
        JavaSnippet(
            category: "Error Handling",
            level: "Intermediate",
            title: "Try-Catch & Exceptions",
            subtitle: "Defensive validation and exception handling",
            lessonNote: "Throw specific unchecked exceptions like `IllegalArgumentException` when invariants are violated, and catch only what you can handle meaningfully.",
            tryPrompt: "Introduce a deliberate syntax error (e.g. remove a semicolon) and press ⌘R, then ⌘E to jump to it!",
            fileName: "ExceptionDemo.java",
            code: """
            public class ExceptionDemo {
                static int divide(int a, int b) {
                    if (b == 0) {
                        throw new IllegalArgumentException("Divisor cannot be zero");
                    }
                    return a / b;
                }

                public static void main(String[] args) {
                    try {
                        System.out.println("10 / 2 = " + divide(10, 2));
                        System.out.println("10 / 0 = " + divide(10, 0));
                    } catch (IllegalArgumentException e) {
                        System.out.println("Caught: " + e.getMessage());
                    }
                }
            }
            """
        )
    ]

    static let example = """
    public class Main {
        public static void main(String[] args) {
            System.out.println("Hello, Java!");
        }
    }
    """

    init() {
        let savedSize = UserDefaults.standard.double(forKey: Self.fontSizeKey)
        self.editorFontSize = savedSize > 0 ? min(max(CGFloat(savedSize), 10), 24) : 13

        let defaultProjects = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("JavaProjects", isDirectory: true)
        try? FileManager.default.createDirectory(at: defaultProjects, withIntermediateDirectories: true)

        var initialProject = defaultProjects
        if let savedProjectPath = UserDefaults.standard.string(forKey: Self.lastProjectKey) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: savedProjectPath, isDirectory: &isDir), isDir.boolValue {
                initialProject = URL(fileURLWithPath: savedProjectPath, isDirectory: true)
            }
        }

        projectURL = initialProject
        loadRecentProjects()
        recordRecentProject(initialProject)
        loadRunConfig(for: initialProject)
        reloadFiles()

        if let savedFilePath = UserDefaults.standard.string(forKey: Self.lastFileKey),
           let matching = files.first(where: { $0.standardizedFileURL.path == URL(fileURLWithPath: savedFilePath).standardizedFileURL.path }) {
            select(matching)
        } else if let first = files.first {
            select(first)
        } else if initialProject.standardizedFileURL == defaultProjects.standardizedFileURL {
            let starter = defaultProjects.appendingPathComponent("Main.java")
            try? Self.example.write(to: starter, atomically: true, encoding: .utf8)
            reloadFiles()
            if let first = files.first { select(first) }
        }
        detectJDK()
    }

    var projectName: String { projectURL.lastPathComponent }

    func displayName(for file: URL) -> String {
        JavaSourceAnalysis.relativePath(of: file, from: projectURL)
    }

    func zoomIn() {
        editorFontSize = min(24, editorFontSize + 1)
    }

    func zoomOut() {
        editorFontSize = max(10, editorFontSize - 1)
    }

    func resetZoom() {
        editorFontSize = 13
    }

    func detectJDK() {
        isCheckingForJDK = true
        jdkVersionLabel = "CHECKING..."
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.findJavaHome()
            let version = found.flatMap { Self.readJDKVersion(at: $0) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.localJavaHome = found
                self.hasLocalJDK = found != nil
                self.jdkVersionLabel = version ?? (found != nil ? "JDK READY" : "JDK NEEDED")
                self.isCheckingForJDK = false
            }
        }
    }

    func chooseProject() {
        let panel = NSOpenPanel()
        panel.title = "Open Java project folder"
        panel.message = "Choose a folder containing your .java files (and optional .jar libraries)."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openProject(at: url)
    }

    func createNewProjectFolder() {
        let panel = NSSavePanel()
        panel.title = "Create New Java Project Folder"
        panel.nameFieldStringValue = "MyJavaApp"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let starter = url.appendingPathComponent("Main.java")
            if !FileManager.default.fileExists(atPath: starter.path) {
                try Self.example.write(to: starter, atomically: true, encoding: .utf8)
            }
            openProject(at: url)
        } catch {
            output = "Could not create project folder: \(error.localizedDescription)"
        }
    }

    func openProject(at url: URL) {
        saveCurrent()
        projectURL = url
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: Self.lastProjectKey)
        diagnostics = []
        selectedDiagnosticIndex = nil
        lastAssertion = nil
        recordRecentProject(url)
        loadRunConfig(for: url)
        reloadFiles()
        if let first = files.first {
            select(first)
        } else {
            selectedFile = nil
            source = ""
            draft = ""
            lineCount = 1
            cursorLine = 1
            cursorColumn = 1
            documentVersion += 1
        }
        activeTab = "Editor"
        resetOutput("Project opened: \(url.path)\nReady to run.")
        status = "Ready"
        exitSummary = "READY"
    }

    func reloadFiles() {
        let scan = JavaSourceAnalysis.scanProject(at: projectURL)
        files = scan.javaFiles
        jarFiles = scan.jarFiles
    }

    func select(_ url: URL) {
        if selectedFile == url && documentVersion > 0 { return }
        saveCurrent()
        selectedFile = url
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: Self.lastFileKey)
        source = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        draft = source
        lineCount = JavaSourceAnalysis.countLines(in: source)
        cursorLine = 1
        cursorColumn = 1
        documentVersion += 1
    }

    func sourceChanged(_ value: String) {
        source = value
        draft = value
        let updatedLineCount = JavaSourceAnalysis.countLines(in: value)
        if updatedLineCount != lineCount { lineCount = updatedLineCount }
        pendingSave?.cancel()
        guard let target = selectedFile else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.saveQueue.async { [weak self] in
                do {
                    try value.write(to: target, atomically: true, encoding: .utf8)
                } catch {
                    DispatchQueue.main.async {
                        self?.output = "Could not save file: \(error.localizedDescription)"
                    }
                }
            }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func saveCurrent() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let selectedFile else { return }
        let target = selectedFile
        let contents = draft
        saveQueue.sync {
            do {
                try contents.write(to: target, atomically: true, encoding: .utf8)
            } catch {
                DispatchQueue.main.async {
                    self.output = "Could not save file: \(error.localizedDescription)"
                }
            }
        }
    }

    func createFile(suggestedName: String = "NewClass.java", initialCode: String? = nil) {
        let alert = NSAlert()
        alert.messageText = "Create Java file"
        alert.informativeText = "Enter a file name. The .java extension will be added if needed."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = suggestedName
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let name = JavaSourceAnalysis.normalizeJavaFileName(field.stringValue) else {
            output = "Enter a valid Java file name without a folder path."
            return
        }

        let url = projectURL.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            output = "A file named \(name) already exists."
            return
        }
        let className = url.deletingPathExtension().lastPathComponent
        let body = initialCode ?? """
        public class \(className) {
            public static void main(String[] args) {
                System.out.println("Hello, Java!");
            }
        }
        """
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            reloadFiles()
            select(url)
            activeTab = "Editor"
        } catch {
            output = "Could not create file: \(error.localizedDescription)"
        }
    }

    func deleteFile(_ url: URL) {
        let alert = NSAlert()
        alert.messageText = "Delete \(url.lastPathComponent)?"
        alert.informativeText = "This will move the file to the Trash."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            if selectedFile == url {
                pendingSave?.cancel()
                pendingSave = nil
            }
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            reloadFiles()
            diagnostics = []
            selectedDiagnosticIndex = nil
            if selectedFile == url {
                if let first = files.first {
                    selectedFile = nil
                    select(first)
                } else {
                    selectedFile = nil
                    source = ""
                    draft = ""
                    lineCount = 1
                    cursorLine = 1
                    cursorColumn = 1
                    documentVersion += 1
                }
            }
        } catch {
            output = "Could not delete file: \(error.localizedDescription)"
        }
    }

    func renameFile(_ url: URL) {
        let alert = NSAlert()
        alert.messageText = "Rename \(url.lastPathComponent)"
        alert.informativeText = "Enter a new Java file name."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = url.lastPathComponent
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let name = JavaSourceAnalysis.normalizeJavaFileName(field.stringValue) else {
            output = "Enter a valid Java file name without a folder path."
            return
        }

        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard destination.standardizedFileURL != url.standardizedFileURL else { return }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            output = "A file named \(name) already exists."
            return
        }

        saveCurrent()
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            reloadFiles()
            diagnostics = []
            selectedDiagnosticIndex = nil
            if selectedFile?.standardizedFileURL == url.standardizedFileURL {
                selectedFile = nil
                select(destination)
            }
        } catch {
            output = "Could not rename file: \(error.localizedDescription)"
        }
    }

    func handleIncomingURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var didImportJar = false
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                openProject(at: url)
                return
            }
            let ext = url.pathExtension.lowercased()
            if ext == "java" {
                let parent = url.deletingLastPathComponent()
                if parent.standardizedFileURL != projectURL.standardizedFileURL {
                    openProject(at: parent)
                }
                if let match = files.first(where: { $0.standardizedFileURL == url }) {
                    select(match)
                    activeTab = "Editor"
                }
                return
            }
            if ext == "jar" {
                let target = projectURL.appendingPathComponent(url.lastPathComponent)
                if url != target.standardizedFileURL {
                    try? FileManager.default.removeItem(at: target)
                    try? FileManager.default.copyItem(at: url, to: target)
                    didImportJar = true
                }
            }
        }
        if didImportJar {
            reloadFiles()
            resetOutput("Added JAR dependency to \(projectURL.lastPathComponent). Total JAR(s) on classpath: \(jarFiles.count).")
        }
    }

    func insertSnippet(_ snippet: JavaSnippet) {
        if selectedFile == nil {
            createFile(suggestedName: snippet.fileName, initialCode: snippet.code)
            return
        }
        source = snippet.code
        draft = snippet.code
        lineCount = JavaSourceAnalysis.countLines(in: source)
        cursorLine = 1
        cursorColumn = 1
        documentVersion += 1
        sourceChanged(snippet.code)
        saveCurrent()
        activeTab = "Editor"
    }

    func createFileFromSnippet(_ snippet: JavaSnippet) {
        var candidate = snippet.fileName
        let base = URL(fileURLWithPath: snippet.fileName).deletingPathExtension().lastPathComponent
        var index = 2
        while FileManager.default.fileExists(atPath: projectURL.appendingPathComponent(candidate).path) {
            candidate = "\(base)\(index).java"
            index += 1
        }
        createFile(suggestedName: candidate, initialCode: snippet.code)
    }

    func jumpToLine(_ line: Int, column: Int? = nil) {
        activeTab = "Editor"
        jumpNonce &+= 1
        jumpRequest = EditorJumpRequest(line: line, column: column, nonce: jumpNonce)
    }

    func jumpToDiagnostic(at index: Int) {
        guard diagnostics.indices.contains(index) else { return }
        selectedDiagnosticIndex = index
        let diag = diagnostics[index]
        let diagURL = resolveDiagnosticFileURL(diag.filePath)
        if let diagURL, FileManager.default.fileExists(atPath: diagURL.path) {
            if selectedFile?.standardizedFileURL != diagURL.standardizedFileURL {
                select(diagURL)
            }
        }
        jumpToLine(diag.line, column: diag.column)
    }

    func jumpToNextDiagnostic() {
        guard !diagnostics.isEmpty else { return }
        let nextIndex: Int
        if let current = selectedDiagnosticIndex {
            nextIndex = (current + 1) % diagnostics.count
        } else {
            nextIndex = 0
        }
        jumpToDiagnostic(at: nextIndex)
    }

    func jumpToPreviousDiagnostic() {
        guard !diagnostics.isEmpty else { return }
        let prevIndex: Int
        if let current = selectedDiagnosticIndex {
            prevIndex = (current - 1 + diagnostics.count) % diagnostics.count
        } else {
            prevIndex = diagnostics.count - 1
        }
        jumpToDiagnostic(at: prevIndex)
    }

    func dismissDiagnostics() {
        diagnostics = []
        selectedDiagnosticIndex = nil
    }

    private func resolveDiagnosticFileURL(_ rawPath: String) -> URL? {
        let candidate = URL(fileURLWithPath: rawPath)
        if candidate.path.hasPrefix("/") {
            return candidate.standardizedFileURL
        }
        let relative = projectURL.appendingPathComponent(rawPath).standardizedFileURL
        if FileManager.default.fileExists(atPath: relative.path) {
            return relative
        }
        return files.first { $0.lastPathComponent == candidate.lastPathComponent }
    }

    func run(cleanBuild: Bool = true) {
        guard !isRunning else { return }
        saveCurrent()
        reloadFiles()
        guard !files.isEmpty else {
            resetOutput("This project has no .java files yet. Create one with + New file.")
            return
        }
        guard let selectedFile else {
            resetOutput("Choose a Java file to run.")
            return
        }
        guard !isCheckingForJDK else {
            resetOutput("Still checking for a local JDK. Try again in a moment.")
            return
        }
        guard let javaHome = localJavaHome else {
            resetOutput("No JDK was found.\n\nReinstall JavaCom with the bundled JDK or install a local JDK 21 (e.g. Eclipse Temurin or `brew install openjdk@21`).")
            status = "JDK not found"
            exitSummary = "NO JDK"
            return
        }

        let runID = UUID()
        activeRunID = runID
        isRunning = true
        runCancelled = false
        diagnostics = []
        selectedDiagnosticIndex = nil
        lastAssertion = nil

        let initialBatchStdin = batchStdin
        let parsedArgs = CommandArgs.split(programArgs)
        let expectedText = expectedOutput
        let jars = jarFiles
        stdinClosed = !initialBatchStdin.isEmpty
        status = "Compiling…"
        exitSummary = "COMPILING"

        let jarFlagText = jars.isEmpty ? "" : " -cp \"*:\(jars.count) jar(s)\""
        let headerText = "$ javac\(jarFlagText) -d .javarun-build *.java\n"
        resetOutput(headerText)

        let project = projectURL
        let selected = selectedFile
        let filesToCompile = files
        let selectedSource = source
        let totalStart = DispatchTime.now()
        let stdinQueue = self.stdinQueue

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let build = project.appendingPathComponent(".javarun-build", isDirectory: true)
            do {
                if cleanBuild && FileManager.default.fileExists(atPath: build.path) {
                    try FileManager.default.removeItem(at: build)
                }
                try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)

                let compileStart = DispatchTime.now()
                let compiler = Process()
                compiler.executableURL = javaHome.appendingPathComponent("bin/javac")
                compiler.currentDirectoryURL = project
                var javacArgs = ["-encoding", "UTF-8"]
                if !jars.isEmpty {
                    javacArgs += ["-cp", jars.map(\.path).joined(separator: ":")]
                }
                javacArgs += ["-d", build.path] + filesToCompile.map(\.path)
                compiler.arguments = javacArgs

                let compilePipe = Pipe()
                compiler.standardOutput = compilePipe
                compiler.standardError = compilePipe
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activeRunID == runID else { return }
                    self.runningProcess = compiler
                }
                try compiler.run()
                let compileData = compilePipe.fileHandleForReading.readDataToEndOfFile()
                let compileText = String(decoding: compileData, as: UTF8.self)
                compiler.waitUntilExit()
                let compileSeconds = Double(DispatchTime.now().uptimeNanoseconds - compileStart.uptimeNanoseconds) / 1_000_000_000.0

                let parsedDiagnostics = JavacDiagnosticParser.parse(compileText)

                guard compiler.terminationStatus == 0 else {
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - totalStart.uptimeNanoseconds) / 1_000_000_000.0
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.activeRunID == runID else { return }
                        let wasCancelled = self.runCancelled
                        let fullText = wasCancelled
                            ? (headerText + compileText + "\n■ Compilation stopped by user")
                            : (headerText + compileText + "\nCompilation failed (exit \(compiler.terminationStatus)).")
                        self.finish(
                            fullText,
                            runID: runID,
                            status: wasCancelled ? "Stopped" : "Compile error",
                            exitSummary: wasCancelled ? String(format: "STOPPED · %.2fs", elapsed) : String(format: "EXIT %d · %.2fs", compiler.terminationStatus, elapsed),
                            className: selected.deletingPathExtension().lastPathComponent,
                            exitCode: compiler.terminationStatus,
                            elapsed: elapsed,
                            diagnostics: wasCancelled ? [] : parsedDiagnostics,
                            assertion: nil
                        )
                    }
                    return
                }

                let simpleClass = selected.deletingPathExtension().lastPathComponent
                let mainClass = JavaSourceAnalysis.resolveMainClass(source: selectedSource, fallbackClass: simpleClass)

                let program = Process()
                program.executableURL = javaHome.appendingPathComponent("bin/java")
                program.currentDirectoryURL = project
                let runtimeClasspath = ([build.path] + jars.map(\.path)).joined(separator: ":")
                program.arguments = ["-cp", runtimeClasspath, mainClass] + parsedArgs

                let runPipe = Pipe()
                let inputPipe = Pipe()
                program.standardOutput = runPipe
                program.standardError = runPipe
                program.standardInput = inputPipe

                let argsPreview = parsedArgs.isEmpty ? "" : " " + CommandArgs.formatForDisplay(parsedArgs)
                let jarSummary = jars.isEmpty ? "" : " · \(jars.count) JAR(s)"
                var runHeader = "$ javac\(jarFlagText) -d .javarun-build *.java\n✓ Compiled \(filesToCompile.count) file(s) in \(String(format: "%.2fs", compileSeconds))\(jarSummary)\n"
                if !compileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    runHeader += compileText + (compileText.hasSuffix("\n") ? "" : "\n")
                }
                runHeader += "\n$ java -cp .javarun-build \(mainClass)\(argsPreview)\n"
                if !initialBatchStdin.isEmpty {
                    let lineCount = JavaSourceAnalysis.countLines(in: initialBatchStdin)
                    let byteCount = ByteCountFormatter.string(fromByteCount: Int64(initialBatchStdin.utf8.count), countStyle: .file)
                    runHeader += "[stdin: \(lineCount) line(s), \(byteCount)]\n"
                }

                let programOutputCollector = OutputCollector(prefix: "") { _ in }
                let collector = OutputCollector(prefix: runHeader) { [weak self] snapshot in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.activeRunID == runID else { return }
                        self.output = snapshot
                    }
                }

                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activeRunID == runID else { return }
                    self.runningProcess = program
                    self.stdinPipe = inputPipe
                    self.activeCollector = collector
                    self.diagnostics = parsedDiagnostics
                    self.status = "Running…"
                    self.exitSummary = "RUNNING"
                    self.resetOutput(runHeader)
                }

                let runStart = DispatchTime.now()
                try program.run()

                // Close parent copies of child's pipe ends so EOF propagates cleanly.
                try? runPipe.fileHandleForWriting.close()
                try? inputPipe.fileHandleForReading.close()

                // Feed pre-filled batch stdin asynchronously so large inputs (>64KB) never deadlock.
                if !initialBatchStdin.isEmpty {
                    stdinQueue.async {
                        let payload = initialBatchStdin.hasSuffix("\n") ? initialBatchStdin : initialBatchStdin + "\n"
                        if let data = payload.data(using: .utf8) {
                            Self.writeAll(data, to: inputPipe.fileHandleForWriting)
                        }
                        try? inputPipe.fileHandleForWriting.close()
                    }
                }

                let outputGroup = DispatchGroup()
                outputGroup.enter()
                let readHandle = runPipe.fileHandleForReading
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { outputGroup.leave() }
                    withExtendedLifetime(readHandle) {
                        let fd = readHandle.fileDescriptor
                        var buffer = [UInt8](repeating: 0, count: 65_536)
                        while true {
                            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
                            if bytesRead > 0 {
                                let chunk = Data(buffer[0..<bytesRead])
                                collector.append(data: chunk)
                                programOutputCollector.append(data: chunk)
                            } else if bytesRead == 0 {
                                break
                            } else if errno != EINTR {
                                break
                            }
                        }
                    }
                }

                program.waitUntilExit()
                outputGroup.wait()
                collector.finishStreaming()
                programOutputCollector.finishStreaming()

                let runSeconds = Double(DispatchTime.now().uptimeNanoseconds - runStart.uptimeNanoseconds) / 1_000_000_000.0
                let totalElapsed = Double(DispatchTime.now().uptimeNanoseconds - totalStart.uptimeNanoseconds) / 1_000_000_000.0
                let currentBody = collector.currentText()
                let needsNewline = !currentBody.hasSuffix("\n") && !currentBody.isEmpty
                let exitCode = program.terminationStatus

                let trimmedExpected = expectedText.trimmingCharacters(in: .whitespacesAndNewlines)
                let assertion: OutputAssertionResult? = (!trimmedExpected.isEmpty && exitCode == 0)
                    ? OutputMatcher.compare(actualOutput: programOutputCollector.currentText(), expectedOutput: expectedText)
                    : nil

                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activeRunID == runID else { return }
                    let wasCancelled = self.runCancelled
                    let footer: String
                    let finalStatus: String
                    if wasCancelled {
                        footer = "\n■ Stopped by user"
                        finalStatus = "Stopped"
                    } else if exitCode == 0 {
                        if let assertion {
                            footer = assertion.passed
                                ? "\n✓ \(assertion.summary)"
                                : "\n✗ \(assertion.summary)"
                            finalStatus = assertion.passed ? "Test Passed" : "Test Failed"
                        } else {
                            footer = "\n✓ Finished, no errors"
                            finalStatus = "Finished"
                        }
                    } else {
                        footer = "\nProcess exited with code \(exitCode)"
                        finalStatus = "Runtime error"
                    }
                    let finalOutput = currentBody + (needsNewline ? "\n" : "") + footer
                    let summaryBadge: String
                    if let assertion, !wasCancelled, exitCode == 0 {
                        summaryBadge = String(format: "%@ · %.2fs", assertion.passed ? "PASS" : "FAIL", runSeconds)
                    } else {
                        summaryBadge = String(format: "EXIT %d · %.2fs (run %.2fs)", exitCode, totalElapsed, runSeconds)
                    }

                    self.finish(
                        finalOutput,
                        runID: runID,
                        status: finalStatus,
                        exitSummary: summaryBadge,
                        className: mainClass,
                        exitCode: exitCode,
                        elapsed: totalElapsed,
                        diagnostics: parsedDiagnostics,
                        assertion: wasCancelled ? nil : assertion
                    )
                }
            } catch {
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - totalStart.uptimeNanoseconds) / 1_000_000_000.0
                DispatchQueue.main.async { [weak self] in
                    self?.finish(
                        "Could not run Java: \(error.localizedDescription)",
                        runID: runID,
                        status: "Run failed",
                        exitSummary: "ERROR",
                        className: selected.deletingPathExtension().lastPathComponent,
                        exitCode: -1,
                        elapsed: elapsed,
                        diagnostics: [],
                        assertion: nil
                    )
                }
            }
        }
    }

    func stopRun() {
        guard isRunning, let process = runningProcess else { return }
        runCancelled = true
        if let pipe = stdinPipe {
            stdinQueue.async {
                try? pipe.fileHandleForWriting.close()
            }
        }
        let pid = process.processIdentifier
        process.terminate()
        // Escalate to SIGKILL if the JVM ignores SIGTERM (e.g., tight native wait/shutdown hook).
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
            if process.isRunning && pid > 0 {
                Darwin.kill(pid, SIGKILL)
            }
        }
    }

    func sendStdin() {
        guard isRunning, !stdinClosed, let pipe = stdinPipe else { return }
        let raw = stdinInput
        let line = raw.hasSuffix("\n") ? raw : raw + "\n"
        stdinInput = ""

        if raw.count <= 2_000 {
            activeCollector?.append(text: line)
        } else {
            let lineCount = JavaSourceAnalysis.countLines(in: raw)
            let byteCount = ByteCountFormatter.string(fromByteCount: Int64(line.utf8.count), countStyle: .file)
            activeCollector?.append(text: "[stdin: sent \(lineCount) line(s), \(byteCount)]\n")
        }

        if let data = line.data(using: .utf8) {
            let handle = pipe.fileHandleForWriting
            stdinQueue.async {
                Self.writeAll(data, to: handle)
            }
        }
    }

    func closeStdin() {
        guard isRunning, !stdinClosed, let pipe = stdinPipe else { return }
        stdinClosed = true
        let handle = pipe.fileHandleForWriting
        stdinQueue.async {
            try? handle.close()
        }
        activeCollector?.append(text: "[stdin closed (EOF)]\n")
    }

    func clearOutput() {
        if isRunning {
            activeCollector?.reset(to: "")
            resetOutput("")
        } else {
            diagnostics = []
            selectedDiagnosticIndex = nil
            lastAssertion = nil
            resetOutput("Console cleared. Ready to run.")
            status = "Ready"
            exitSummary = "READY"
        }
    }

    func showHistoryOutput(_ entry: RunHistoryEntry) {
        resetOutput(entry.output)
        status = entry.succeeded ? "Finished" : "Error"
        exitSummary = String(format: "EXIT %d · %.2fs", entry.exitCode, entry.elapsedSeconds)
    }

    private func resetOutput(_ text: String) {
        outputGeneration &+= 1
        output = text
    }

    private func finish(
        _ text: String,
        runID: UUID,
        status newStatus: String,
        exitSummary newSummary: String,
        className: String,
        exitCode: Int32,
        elapsed: Double,
        diagnostics newDiagnostics: [JavacDiagnostic],
        assertion: OutputAssertionResult?
    ) {
        guard activeRunID == runID else { return }
        activeRunID = nil
        activeCollector = nil
        runningProcess = nil
        stdinPipe = nil
        stdinClosed = false
        diagnostics = newDiagnostics
        selectedDiagnosticIndex = newDiagnostics.isEmpty ? nil : 0
        lastAssertion = assertion
        output = text
        status = newStatus
        exitSummary = newSummary
        isRunning = false

        let historyLimit = 500_000
        let storedOutput: String
        if text.count > historyLimit {
            storedOutput = String(text.prefix(historyLimit)) + "\n… [truncated in history]"
        } else {
            storedOutput = text
        }
        let entry = RunHistoryEntry(
            timestamp: Date(),
            className: className,
            exitCode: exitCode,
            elapsedSeconds: elapsed,
            output: storedOutput,
            assertionPassed: assertion?.passed
        )
        history.insert(entry, at: 0)
        if history.count > 30 {
            history.removeLast(history.count - 30)
        }
    }

    nonisolated private static func writeAll(_ data: Data, to handle: FileHandle) {
        let chunkSize = 32_768
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            do {
                try handle.write(contentsOf: data[offset..<end])
            } catch {
                break
            }
            offset = end
        }
    }

    private func loadRecentProjects() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.recentProjectsKey) ?? []
        recentProjects = paths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func recordRecentProject(_ url: URL) {
        let standardized = url.standardizedFileURL
        var updated = recentProjects.filter { $0.standardizedFileURL != standardized }
        updated.insert(standardized, at: 0)
        if updated.count > 8 { updated = Array(updated.prefix(8)) }
        recentProjects = updated
        UserDefaults.standard.set(updated.map(\.path), forKey: Self.recentProjectsKey)
    }

    private func loadRunConfig(for project: URL) {
        isRestoringRunConfig = true
        defer { isRestoringRunConfig = false }
        let key = Self.runConfigKeyPrefix + project.standardizedFileURL.path
        if let data = UserDefaults.standard.data(forKey: key),
           let config = try? JSONDecoder().decode(ProjectRunConfig.self, from: data) {
            programArgs = config.programArgs
            batchStdin = config.batchStdin
            expectedOutput = config.expectedOutput
        } else {
            programArgs = ""
            batchStdin = ""
            expectedOutput = ""
        }
    }

    private func persistRunConfig() {
        guard !isRestoringRunConfig else { return }
        let key = Self.runConfigKeyPrefix + projectURL.standardizedFileURL.path
        let config = ProjectRunConfig(
            programArgs: programArgs,
            batchStdin: batchStdin,
            expectedOutput: expectedOutput
        )
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    nonisolated private static func findJavaHome() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("jdk/Contents/Home"))
            candidates.append(resURL.appendingPathComponent("jdk"))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/JDK/Contents/Home"))

        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Resources/jdk/Contents/Home"))
        candidates.append(cwd.appendingPathComponent(".build/jdk/Contents/Home"))

        let env = ProcessInfo.processInfo.environment
        if let value = env["JAVA_HOME"], !value.isEmpty {
            candidates.append(URL(fileURLWithPath: value))
        }
        if let homeTool = ["/usr/libexec/java_home", "/usr/bin/java_home"].first(where: { fm.isExecutableFile(atPath: $0) }) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: homeTool)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            if (try? process.run()) != nil {
                let value = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                process.waitUntilExit()
                if !value.isEmpty { candidates.append(URL(fileURLWithPath: value)) }
            }
        }

        candidates += [
            URL(fileURLWithPath: "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home"),
            URL(fileURLWithPath: "/opt/homebrew/opt/openjdk/libexec/openjdk.jdk/Contents/Home"),
            URL(fileURLWithPath: "/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home")
        ]

        if let jvms = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: "/Library/Java/JavaVirtualMachines"), includingPropertiesForKeys: nil) {
            for jvm in jvms {
                candidates.append(jvm.appendingPathComponent("Contents/Home"))
            }
        }

        return candidates.first {
            fm.isExecutableFile(atPath: $0.appendingPathComponent("bin/javac").path) &&
            fm.isExecutableFile(atPath: $0.appendingPathComponent("bin/java").path)
        }
    }

    nonisolated private static func readJDKVersion(at javaHome: URL) -> String? {
        let releaseFile = javaHome.appendingPathComponent("release")
        if let contents = try? String(contentsOf: releaseFile, encoding: .utf8) {
            for line in contents.split(separator: "\n") where line.hasPrefix("JAVA_VERSION=") {
                let raw = line.dropFirst("JAVA_VERSION=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                if let major = raw.split(separator: ".").first {
                    return "JDK \(major)"
                }
            }
        }
        return nil
    }
}
