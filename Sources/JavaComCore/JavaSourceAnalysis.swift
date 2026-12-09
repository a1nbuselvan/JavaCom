import Foundation

/// Result of scanning a project directory for Java sources and bundled JAR dependencies.
public struct JavaProjectScan: Sendable, Equatable {
    public let javaFiles: [URL]
    public let jarFiles: [URL]

    public init(javaFiles: [URL], jarFiles: [URL]) {
        self.javaFiles = javaFiles
        self.jarFiles = jarFiles
    }
}

/// Pure utilities for inspecting Java project trees and source files.
public enum JavaSourceAnalysis {
    /// Scans a folder recursively for `.java` source files and `.jar` libraries,
    /// skipping hidden directories and `.javarun-build`.
    public static func scanProject(at root: URL) -> JavaProjectScan {
        let fm = FileManager.default
        let standardizedRoot = root.standardizedFileURL
        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return JavaProjectScan(javaFiles: [], jarFiles: [])
        }

        var javaFiles: [URL] = []
        var jarFiles: [URL] = []

        for case let item as URL in enumerator {
            let name = item.lastPathComponent
            if name == ".javarun-build" || name.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            let ext = item.pathExtension.lowercased()
            if ext == "java" {
                javaFiles.append(item)
            } else if ext == "jar" {
                jarFiles.append(item)
            }
        }

        javaFiles.sort {
            relativePath(of: $0, from: standardizedRoot)
                .localizedStandardCompare(relativePath(of: $1, from: standardizedRoot)) == .orderedAscending
        }
        jarFiles.sort {
            relativePath(of: $0, from: standardizedRoot)
                .localizedStandardCompare(relativePath(of: $1, from: standardizedRoot)) == .orderedAscending
        }

        return JavaProjectScan(javaFiles: javaFiles, jarFiles: jarFiles)
    }

    /// Returns a project-relative display path for a file inside `root`.
    public static func relativePath(of file: URL, from root: URL) -> String {
        let base = root.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        if path.hasPrefix(base + "/") {
            return String(path.dropFirst(base.count + 1))
        }
        return file.lastPathComponent
    }

    /// Counts lines in source text (minimum 1).
    public static func countLines(in text: String) -> Int {
        var count = 1
        for ch in text where ch == "\n" { count += 1 }
        return count
    }

    /// Computes 1-based line and column at a UTF-16 offset without copying substrings.
    public static func lineAndColumn(atUTF16Offset offset: Int, in text: String) -> (line: Int, column: Int) {
        let utf16 = text.utf16
        let clamped = max(0, min(offset, utf16.count))
        var line = 1
        var lineStart = 0
        var index = 0

        for unit in utf16 {
            if index >= clamped { break }
            index += 1
            if unit == 10 {
                line += 1
                lineStart = index
            }
        }
        return (line, (clamped - lineStart) + 1)
    }

    /// Validates and normalizes a user-supplied Java filename, appending `.java` if omitted.
    /// Returns `nil` if empty or containing path traversal / folder separators.
    public static func normalizeJavaFileName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        guard !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else {
            return nil
        }
        if URL(fileURLWithPath: name).pathExtension.isEmpty {
            name += ".java"
        }
        if !name.hasSuffix(".java") {
            name += ".java"
        }
        guard name != ".java" else { return nil }
        return name
    }

    /// Resolves the fully qualified main class name by inspecting any `package` declaration
    /// outside comments and string literals.
    public static func resolveMainClass(source: String, fallbackClass: String) -> String {
        let stripped = stripComments(from: source)
        let packageName = stripped.split(separator: "\n").compactMap { rawLine -> String? in
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("package "), let semi = trimmed.firstIndex(of: ";") else { return nil }
            let pkg = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 8)..<semi]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return pkg.isEmpty ? nil : pkg
        }.first
        return packageName.map { "\($0).\(fallbackClass)" } ?? fallbackClass
    }

    private static func stripComments(from source: String) -> String {
        let utf16 = Array(source.utf16)
        let count = utf16.count
        var output: [UInt16] = []
        output.reserveCapacity(count)

        var inLineComment = false
        var inBlockComment = false
        var inString = false
        var inChar = false
        var i = 0

        while i < count {
            let c = utf16[i]
            if inLineComment {
                if c == 10 {
                    inLineComment = false
                    output.append(10)
                }
                i += 1
            } else if inBlockComment {
                if c == 42, i + 1 < count, utf16[i + 1] == 47 {
                    inBlockComment = false
                    i += 2
                } else {
                    if c == 10 { output.append(10) }
                    i += 1
                }
            } else if inString {
                output.append(c)
                if c == 92, i + 1 < count {
                    output.append(utf16[i + 1])
                    i += 2
                    continue
                }
                if c == 34 || c == 10 { inString = false }
                i += 1
            } else if inChar {
                output.append(c)
                if c == 92, i + 1 < count {
                    output.append(utf16[i + 1])
                    i += 2
                    continue
                }
                if c == 39 || c == 10 { inChar = false }
                i += 1
            } else {
                if c == 47, i + 1 < count, utf16[i + 1] == 47 {
                    inLineComment = true
                    i += 2
                } else if c == 47, i + 1 < count, utf16[i + 1] == 42 {
                    inBlockComment = true
                    i += 2
                } else {
                    if c == 34 { inString = true }
                    else if c == 39 { inChar = true }
                    output.append(c)
                    i += 1
                }
            }
        }

        return String(utf16CodeUnits: output, count: output.count)
    }
}
