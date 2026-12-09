import AppKit
import Darwin
import JavaComCore
import SwiftUI
import UniformTypeIdentifiers

enum Palette {
    static let paper = Color(red: 0.957, green: 0.949, blue: 0.933)
    static let ink = Color(red: 0.122, green: 0.118, blue: 0.118)
    static let mutedInk = Color(red: 0.45, green: 0.43, blue: 0.41)
    static let yellow = Color(red: 0.941, green: 0.902, blue: 0.369)
    static let blue = Color(red: 0.612, green: 0.796, blue: 0.937)
    static let orange = Color(red: 0.918, green: 0.416, blue: 0.169)
    static let teal = Color(red: 0.016, green: 0.098, blue: 0.114)
    static let mint = Color(red: 0.494, green: 0.878, blue: 0.765)
    static let consoleText = Color(red: 0.91, green: 0.94, blue: 0.93)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: RunnerModel?
    var pendingOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent SIGPIPE from terminating the app when writing to a closed child stdin pipe.
        signal(SIGPIPE, SIG_IGN)
        NSApp.appearance = NSAppearance(named: .aqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if let model {
                model.handleIncomingURLs(urls)
            } else {
                pendingOpenURLs.append(contentsOf: urls)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            model?.saveCurrent()
        }
    }
}

final class WorkspaceLayoutState: ObservableObject {
    @Published var showSidebar = true
    @Published var showBatchInput = false
    @Published var showShortcutsSheet = false
    @Published var showGoToLineSheet = false
    @Published var goToLineText = ""
    @Published var consoleWidth: CGFloat = 370
    @Published var isHoveringDivider = false
    var dragStartConsoleWidth: CGFloat?
}

@main
struct JavaRunApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = RunnerModel()
    @StateObject private var layout = WorkspaceLayoutState()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model, layout: layout)
                .frame(minWidth: 820, minHeight: 540)
                .background(Palette.paper)
                .preferredColorScheme(.light)
                .onAppear {
                    appDelegate.model = model
                    if !appDelegate.pendingOpenURLs.isEmpty {
                        let urls = appDelegate.pendingOpenURLs
                        appDelegate.pendingOpenURLs.removeAll()
                        model.handleIncomingURLs(urls)
                    }
                    NSApp.appearance = NSAppearance(named: .aqua)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Java File…") { model.createFile() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Open Project Folder…") { model.chooseProject() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.saveCurrent() }
                    .keyboardShortcut("s", modifiers: .command)
            }
            CommandGroup(after: .saveItem) {
                Divider()
                Button("Run Project") { model.run() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isRunning)
                Button("Stop Program") { model.stopRun() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.isRunning)
                Button("Clear Console") { model.clearOutput() }
                    .keyboardShortcut("k", modifiers: .command)
            }
            CommandGroup(after: .textEditing) {
                Divider()
                Button("Toggle Line Comment") {
                    NSApp.sendAction(#selector(CodeTextView.toggleLineComment(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("/", modifiers: .command)
                Button("Indent Lines") {
                    NSApp.sendAction(#selector(CodeTextView.indentSelection(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("]", modifiers: .command)
                Button("Outdent Lines") {
                    NSApp.sendAction(#selector(CodeTextView.outdentSelection(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("[", modifiers: .command)
                Divider()
                Button("Go to Line…") {
                    layout.goToLineText = "\(model.cursorLine)"
                    layout.showGoToLineSheet = true
                }
                .keyboardShortcut("l", modifiers: .command)
                Button("Jump to Next Error") {
                    model.jumpToNextDiagnostic()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(model.diagnostics.isEmpty)
                Button("Jump to Previous Error") {
                    model.jumpToPreviousDiagnostic()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.diagnostics.isEmpty)
            }
            CommandGroup(after: .sidebar) {
                Button("Toggle Sidebar") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        layout.showSidebar.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)
                Button("Toggle Input & Args Drawer") {
                    layout.showBatchInput.toggle()
                }
                .keyboardShortcut("i", modifiers: .command)
                Divider()
                Button("Editor Tab") { model.activeTab = "Editor" }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Projects Tab") { model.activeTab = "Projects" }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Learn & Snippets Tab") { model.activeTab = "Learn" }
                    .keyboardShortcut("3", modifiers: .command)
                Button("History Tab") { model.activeTab = "History" }
                    .keyboardShortcut("4", modifiers: .command)
                Divider()
                Button("Increase Font Size") { model.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                Button("Decrease Font Size") { model.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Reset Font Size") { model.resetZoom() }
                    .keyboardShortcut("0", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts & Guide") {
                    layout.showShortcutsSheet = true
                }
                .keyboardShortcut("/", modifiers: [.command, .shift])
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: RunnerModel
    @ObservedObject var layout: WorkspaceLayoutState

    private let tabs = ["Editor", "Projects", "Learn", "History"]

    var body: some View {
        VStack(spacing: 10) {
            header
            workspaceBody
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.paper)
        .foregroundStyle(Palette.ink)
        .sheet(isPresented: $layout.showGoToLineSheet) {
            GoToLineSheet(
                lineText: $layout.goToLineText,
                maxLines: model.lineCount,
                onJump: { line in
                    model.jumpToLine(line)
                    layout.showGoToLineSheet = false
                },
                onCancel: { layout.showGoToLineSheet = false }
            )
        }
        .sheet(isPresented: $layout.showShortcutsSheet) {
            ShortcutsGuideSheet(onClose: { layout.showShortcutsSheet = false })
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDroppedProviders(providers)
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                DispatchQueue.main.async {
                    model.handleIncomingURLs([url])
                }
            }
        }
        return accepted
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    layout.showSidebar.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(layout.showSidebar ? Palette.ink : Palette.mutedInk)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Toggle Sidebar (⌘\\)")
            .accessibilityLabel(layout.showSidebar ? "Hide file sidebar" : "Show file sidebar")

            HStack(spacing: 2) {
                ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                    Button(tab) { model.activeTab = tab }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: model.activeTab == tab ? .semibold : .medium))
                        .foregroundStyle(model.activeTab == tab ? Palette.ink : Palette.mutedInk)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            model.activeTab == tab ? Color.white.opacity(0.85) : .clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(model.activeTab == tab ? Palette.ink.opacity(0.12) : .clear, lineWidth: 1)
                        )
                        .help("\(tab) (⌘\(index + 1))")
                        .accessibilityLabel("\(tab) tab")
                        .accessibilityAddTraits(model.activeTab == tab ? .isSelected : [])
                }
            }

            Spacer()

            Text(model.jdkVersionLabel)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(model.hasLocalJDK || model.isCheckingForJDK ? Palette.mutedInk : Palette.orange)
                .padding(.horizontal, 6)
                .accessibilityLabel("Java runtime status: \(model.jdkVersionLabel)")

            Button {
                layout.showShortcutsSheet = true
            } label: {
                Image(systemName: "keyboard")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.mutedInk)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Keyboard Shortcuts & Guide (⇧⌘/)")
            .accessibilityLabel("Open keyboard shortcuts and learning guide")

            if model.isRunning {
                Button(action: model.stopRun) {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text("Stop")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Palette.orange, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("Stop (⌘.)")
                .accessibilityLabel("Stop running Java program")
            } else {
                Button { model.run() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text("Run")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Palette.yellow, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.ink.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Compile and Run (⌘R)")
                .accessibilityLabel("Compile and run current Java file")
            }
        }
        .padding(.leading, 72)
        .frame(height: 30)
    }

    private var workspaceBody: some View {
        GeometryReader { geo in
            let sidebarSpace: CGFloat = layout.showSidebar ? 178 : 0
            let minCenter: CGFloat = 290
            let minConsole: CGFloat = 260
            let maxConsole = max(minConsole, geo.size.width - sidebarSpace - minCenter - 10)
            let effectiveConsoleWidth = min(max(layout.consoleWidth, minConsole), maxConsole)

            HStack(spacing: 0) {
                if layout.showSidebar {
                    fileSidebar
                        .frame(width: 168)
                        .frame(maxHeight: .infinity)
                        .padding(.trailing, 10)
                }

                centerPanel
                    .frame(minWidth: minCenter, maxWidth: .infinity, maxHeight: .infinity)

                SplitDivider(isHovering: layout.isHoveringDivider) { hovering in
                    layout.isHoveringDivider = hovering
                } onDrag: { delta in
                    if layout.dragStartConsoleWidth == nil {
                        layout.dragStartConsoleWidth = effectiveConsoleWidth
                    }
                    if let base = layout.dragStartConsoleWidth {
                        layout.consoleWidth = min(max(base - delta, minConsole), maxConsole)
                    }
                } onEnd: {
                    layout.dragStartConsoleWidth = nil
                }
                .accessibilityLabel("Resize editor and console panes")

                consolePanel
                    .frame(width: effectiveConsoleWidth)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var fileSidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(model.projectName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.mutedInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.projectURL.path)
                Spacer(minLength: 4)
                Button { model.createFile() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.mutedInk)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("New Java File (⌘N)")
                .accessibilityLabel("New Java file")

                Button(action: model.chooseProject) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.mutedInk)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Open Project Folder (⌘O)")
                .accessibilityLabel("Open project folder")
            }
            .padding(.horizontal, 4)

            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(model.files, id: \.path) { file in
                        Button {
                            model.select(file)
                            model.activeTab = "Editor"
                        } label: {
                            HStack(spacing: 6) {
                                Text(model.displayName(for: file))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 11.5, weight: model.selectedFile == file ? .semibold : .regular))
                            .foregroundStyle(model.selectedFile == file ? Palette.ink : Palette.ink.opacity(0.8))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                model.selectedFile == file ? Palette.yellow.opacity(0.7) : .clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(model.displayName(for: file))
                        .accessibilityAddTraits(model.selectedFile == file ? .isSelected : [])
                        .contextMenu {
                            Button("Rename…") {
                                model.renameFile(file)
                            }
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([file])
                            }
                            Divider()
                            Button("Move to Trash", role: .destructive) {
                                model.deleteFile(file)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)

            if !model.jarFiles.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 10))
                    Text("\(model.jarFiles.count) JAR(s) on classpath")
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.mutedInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                .help(model.jarFiles.map { model.displayName(for: $0) }.joined(separator: "\n"))
                .accessibilityLabel("\(model.jarFiles.count) JAR libraries on classpath")
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var centerPanel: some View {
        switch model.activeTab {
        case "Projects":
            projectsPanel
        case "Learn":
            learnPanel
        case "History":
            historyPanel
        default:
            editorPanel
        }
    }

    private var editorPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(model.selectedFile.map { model.displayName(for: $0) } ?? "No file selected")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    layout.goToLineText = "\(model.cursorLine)"
                    layout.showGoToLineSheet = true
                } label: {
                    Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(Palette.mutedInk)
                }
                .buttonStyle(.plain)
                .help("Go to Line (⌘L)")
                .accessibilityLabel("Cursor at line \(model.cursorLine), column \(model.cursorColumn). Activate to go to a line.")

                Text("· \(model.lineCount) ln")
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(Palette.mutedInk)

                if abs(model.editorFontSize - 13) > 0.1 {
                    Text("· \(Int(model.editorFontSize))pt")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.mutedInk)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color(red: 0.985, green: 0.982, blue: 0.974))

            Divider()

            NativeSourceEditor(
                text: model.source,
                documentID: "\(model.selectedFile?.path ?? "__none__")::\(model.documentVersion)",
                fontSize: model.editorFontSize,
                jumpRequest: model.jumpRequest,
                onTextChange: { model.sourceChanged($0) },
                onCursorPositionChange: { line, col in
                    if model.cursorLine != line { model.cursorLine = line }
                    if model.cursorColumn != col { model.cursorColumn = col }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)

            if !model.diagnostics.isEmpty {
                diagnosticsBar
            }
        }
        .frame(maxHeight: .infinity)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.14), lineWidth: 1))
    }

    private var diagnosticsBar: some View {
        let index = min(model.selectedDiagnosticIndex ?? 0, model.diagnostics.count - 1)
        let diag = model.diagnostics[index]
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Button {
                    model.jumpToDiagnostic(at: index)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(diag.severity == .error ? Palette.orange : Palette.yellow)
                            .frame(width: 7, height: 7)
                        Text("\(diag.fileName):\(diag.line)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.ink)
                        Text(diag.message)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.ink.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .buttonStyle(.plain)
                .help("Jump to \(diag.fileName) line \(diag.line)")

                Spacer(minLength: 6)

                Text("\(index + 1)/\(model.diagnostics.count)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.mutedInk)

                if model.diagnostics.count > 1 {
                    Button("Prev") {
                        model.jumpToPreviousDiagnostic()
                    }
                    .buttonStyle(PanelActionButtonStyle(fill: Palette.paper))
                    .help("Previous Error (⇧⌘E)")
                    .accessibilityLabel("Jump to previous compiler diagnostic")
                }

                Button("Next (⌘E)") {
                    model.jumpToNextDiagnostic()
                }
                .buttonStyle(PanelActionButtonStyle(fill: Palette.paper))
                .accessibilityLabel("Jump to next compiler diagnostic")

                Button {
                    model.dismissDiagnostics()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.mutedInk)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Dismiss diagnostics bar")
                .accessibilityLabel("Dismiss diagnostics bar")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Palette.orange.opacity(0.08))
        }
    }

    private var projectsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Projects")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Open Folder…") { model.chooseProject() }
                    .buttonStyle(PanelActionButtonStyle(fill: Palette.yellow))
                Button("New Project…") { model.createNewProjectFolder() }
                    .buttonStyle(PanelActionButtonStyle(fill: Palette.paper))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Current Folder")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.mutedInk)
                Text(model.projectURL.path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.paper.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.recentProjects, id: \.path) { url in
                        Button {
                            model.openProject(at: url)
                        } label: {
                            HStack {
                                Image(systemName: "folder")
                                    .foregroundStyle(Palette.mutedInk)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Palette.ink)
                                    Text(url.path)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Palette.mutedInk)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                if url.standardizedFileURL == model.projectURL.standardizedFileURL {
                                    Text("Active")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Palette.yellow.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .padding(10)
                            .background(Color(red: 0.985, green: 0.982, blue: 0.974), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.ink.opacity(0.1), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open project \(url.lastPathComponent)")
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.14), lineWidth: 1))
    }

    private var learnPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Learn Java & Snippets")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Guided examples to explore Java 21 features and test JavaCom workflows.")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.mutedInk)
                }
                Spacer()
            }

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(RunnerModel.snippets) { snippet in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(snippet.category.uppercased())
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(Palette.mutedInk)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Palette.paper, in: RoundedRectangle(cornerRadius: 4))
                                        Text(snippet.level)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(Palette.ink)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Palette.blue.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
                                    }
                                    Text(snippet.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(Palette.ink)
                                    Text(snippet.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Palette.mutedInk)
                                }
                                Spacer()
                                Button("Replace") {
                                    model.insertSnippet(snippet)
                                }
                                .buttonStyle(PanelActionButtonStyle(fill: Palette.paper))
                                Button("New File") {
                                    model.createFileFromSnippet(snippet)
                                }
                                .buttonStyle(PanelActionButtonStyle(fill: Palette.yellow))
                            }

                            Text(snippet.lessonNote)
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.ink.opacity(0.88))

                            Text(snippet.code)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Palette.ink)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Palette.paper.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))

                            HStack(spacing: 6) {
                                Image(systemName: "lightbulb")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Palette.orange)
                                Text(snippet.tryPrompt)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Palette.mutedInk)
                            }
                        }
                        .padding(10)
                        .background(Color(red: 0.985, green: 0.982, blue: 0.974), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.ink.opacity(0.1), lineWidth: 1))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.14), lineWidth: 1))
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Run History")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !model.history.isEmpty {
                    Button("Clear") { model.history.removeAll() }
                        .buttonStyle(PanelActionButtonStyle(fill: Palette.paper))
                }
            }

            if model.history.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("No runs yet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text("Press Run (⌘R) to compile and execute.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.mutedInk)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.history) { entry in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(entry.succeeded ? Color(red: 0.08, green: 0.55, blue: 0.35) : Palette.orange)
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.className)
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Palette.ink)
                                    Text(String(format: "Exit %d · %.2fs · %@", entry.exitCode, entry.elapsedSeconds, Self.timeFormatter.string(from: entry.timestamp)))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Palette.mutedInk)
                                }
                                Spacer()
                                Button("Show") {
                                    model.showHistoryOutput(entry)
                                }
                                .buttonStyle(PanelActionButtonStyle(fill: Palette.paper))
                            }
                            .padding(10)
                            .background(Color(red: 0.985, green: 0.982, blue: 0.974), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.ink.opacity(0.1), lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.14), lineWidth: 1))
    }

    private var hasPreRunInputs: Bool {
        !model.batchStdin.isEmpty || !model.programArgs.isEmpty || !model.expectedOutput.isEmpty
    }

    private var consolePanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 7, height: 7)
                Text("Output")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                Text(model.exitSummary)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(exitSummaryColor)
                    .lineLimit(1)

                Spacer()

                if model.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .colorScheme(.dark)
                }

                Button {
                    layout.showBatchInput.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text("Input")
                        if hasPreRunInputs {
                            Circle()
                                .fill(Palette.yellow)
                                .frame(width: 5, height: 5)
                        }
                    }
                }
                .buttonStyle(ConsoleToolbarButtonStyle(active: layout.showBatchInput))
                .help("Program Args, Stdin & Expected Output (⌘I)")
                .accessibilityLabel("Toggle pre-run arguments, stdin, and expected output drawer")

                Button("Clear") { model.clearOutput() }
                    .buttonStyle(ConsoleToolbarButtonStyle())
                    .help("Clear Console (⌘K)")
                    .accessibilityLabel("Clear console output")

                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.output, forType: .string)
                }
                .buttonStyle(ConsoleToolbarButtonStyle())
                .accessibilityLabel("Copy console output to clipboard")
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Color(red: 0.025, green: 0.125, blue: 0.145))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)

            ConsoleTextView(
                text: model.output,
                generation: model.outputGeneration,
                isRunning: model.isRunning,
                fontSize: max(10, model.editorFontSize - 1)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.isRunning && !model.stdinClosed {
                liveStdinBar
            } else if !model.isRunning && layout.showBatchInput {
                batchStdinDrawer
            }
        }
        .background(Palette.teal)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.2), lineWidth: 1))
    }

    private var liveStdinBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(height: 1)
            HStack(alignment: .bottom, spacing: 6) {
                StdinTextView(
                    text: $model.stdinInput,
                    placeholder: "Send stdin (Enter to send, ⇧Enter for newline)…",
                    accessibilityLabel: "Live standard input field",
                    submitOnReturn: true,
                    onSubmit: { model.sendStdin() }
                )
                .frame(height: model.stdinInput.contains("\n") ? 76 : 28)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.14), lineWidth: 1))

                Button("Send") { model.sendStdin() }
                    .buttonStyle(ConsoleActionButtonStyle())
                Button("EOF") { model.closeStdin() }
                    .buttonStyle(ConsoleToolbarButtonStyle())
                    .help("Close stdin (send EOF)")
            }
            .padding(8)
            .background(Color(red: 0.022, green: 0.112, blue: 0.130))
        }
    }

    private var batchStdinDrawer: some View {
        VStack(spacing: 6) {
            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(height: 1)

            HStack(spacing: 6) {
                Text("ARGS")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .frame(width: 44, alignment: .leading)
                StdinTextView(
                    text: $model.programArgs,
                    placeholder: "Optional args[] (e.g. --count 5 \"hello world\")",
                    accessibilityLabel: "Program command-line arguments",
                    submitOnReturn: false
                )
                .frame(height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.14), lineWidth: 1))

                if hasPreRunInputs {
                    Button("Clear") {
                        model.programArgs = ""
                        model.batchStdin = ""
                        model.expectedOutput = ""
                    }
                    .buttonStyle(ConsoleToolbarButtonStyle())
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)

            VStack(alignment: .leading, spacing: 3) {
                Text("STDIN FOR NEXT RUN (SENT WITH EOF)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                StdinTextView(
                    text: $model.batchStdin,
                    placeholder: "Paste large or multi-line test input before pressing Run…",
                    accessibilityLabel: "Pre-run standard input",
                    submitOnReturn: false
                )
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .padding(.horizontal, 8)

            VStack(alignment: .leading, spacing: 3) {
                Text("EXPECTED OUTPUT (OPTIONAL TEST CHECK)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                StdinTextView(
                    text: $model.expectedOutput,
                    placeholder: "Paste expected stdout to verify PASS / FAIL automatically…",
                    accessibilityLabel: "Expected output for automatic test check",
                    submitOnReturn: false
                )
                .frame(height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .background(Color(red: 0.022, green: 0.112, blue: 0.130))
    }

    private var statusDotColor: Color {
        let lower = model.status.lowercased()
        if model.isRunning { return Palette.yellow }
        if lower.contains("error") || lower.contains("failed") || model.status == "JDK not found" {
            return Palette.orange
        }
        return Palette.mint
    }

    private var exitSummaryColor: Color {
        if let assertion = model.lastAssertion {
            return assertion.passed ? Palette.mint : Palette.orange
        }
        return Palette.mint.opacity(0.85)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .medium
        return df
    }()
}

private struct GoToLineSheet: View {
    @Binding var lineText: String
    let maxLines: Int
    let onJump: (Int) -> Void
    let onCancel: () -> Void

    private var parsedLine: Int? {
        guard let line = Int(lineText.trimmingCharacters(in: .whitespacesAndNewlines)), line >= 1 else {
            return nil
        }
        return min(line, maxLines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Go to Line")
                .font(.system(size: 14, weight: .semibold))
            Text("Enter a line number between 1 and \(maxLines):")
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.mutedInk)

            TextField("Line number", text: $lineText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Go", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(parsedLine == nil)
            }
        }
        .padding(18)
        .frame(width: 280)
    }

    private func submit() {
        if let line = parsedLine {
            onJump(line)
        }
    }
}

private struct ShortcutsGuideSheet: View {
    let onClose: () -> Void

    private let groups: [(String, [(String, String)])] = [
        ("Run & Build", [
            ("⌘R", "Save all, compile project, and run selected file"),
            ("⌘.", "Stop running program (with SIGKILL fallback)"),
            ("⌘K", "Clear console output"),
            ("⌘I", "Toggle Args, Stdin & Expected Output drawer"),
            ("⌘E / ⇧⌘E", "Jump to next / previous compiler diagnostic")
        ]),
        ("Editor & Navigation", [
            ("⌘/", "Toggle // line comments"),
            ("⌘] / ⌘[", "Indent / outdent selected lines"),
            ("⌘L", "Go to line number"),
            ("⌘F", "Find inside source or console"),
            ("⌘= / ⌘- / ⌘0", "Zoom font in / out / reset")
        ]),
        ("Workspace", [
            ("⌘N / ⌘O / ⌘S", "New file / Open project folder / Save"),
            ("⌘\\", "Toggle file sidebar"),
            ("⌘1 – ⌘4", "Switch Editor, Projects, Learn, History tabs"),
            ("⇧⌘/", "Show this Keyboard Shortcuts & Guide")
        ])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("JavaCom Shortcuts & Quick Guide")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Drop .jar libraries into your project folder to include them on the classpath automatically.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.mutedInk)
                }
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(groups, id: \.0) { groupTitle, rows in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(groupTitle.uppercased())
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Palette.mutedInk)
                            ForEach(rows, id: \.0) { shortcut, description in
                                HStack {
                                    Text(shortcut)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Palette.paper, in: RoundedRectangle(cornerRadius: 5))
                                        .frame(width: 115, alignment: .leading)
                                    Text(description)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Palette.ink)
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 500, height: 420)
    }
}

private struct SplitDivider: View {
    let isHovering: Bool
    let onHoverChange: (Bool) -> Void
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void

    var body: some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 1)
                .fill(Palette.ink.opacity(isHovering ? 0.25 : 0.0))
                .frame(width: 2, height: 32)
        }
        .frame(width: 10)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            onHoverChange(hovering)
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    onDrag(value.translation.width)
                }
                .onEnded { _ in
                    onEnd()
                }
        )
    }
}

struct ConsoleToolbarButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(active ? Color.white : Color.white.opacity(0.72))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                active ? Color.white.opacity(0.16) : Color.white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 5)
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

struct ConsoleActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Palette.consoleText, in: RoundedRectangle(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct PanelActionButtonStyle: ButtonStyle {
    let fill: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.ink.opacity(0.18), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
