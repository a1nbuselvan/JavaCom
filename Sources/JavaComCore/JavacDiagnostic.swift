import Foundation

/// A structured compiler diagnostic parsed from `javac` output.
public struct JavacDiagnostic: Identifiable, Equatable, Sendable {
    public enum Severity: String, Sendable, Equatable {
        case error
        case warning
        case note
    }

    public let id: UUID
    public let filePath: String
    public let line: Int
    public let column: Int?
    public let severity: Severity
    public let message: String

    public init(
        id: UUID = UUID(),
        filePath: String,
        line: Int,
        column: Int? = nil,
        severity: Severity,
        message: String
    ) {
        self.id = id
        self.filePath = filePath
        self.line = line
        self.column = column
        self.severity = severity
        self.message = message
    }

    public var fileName: String {
        URL(fileURLWithPath: filePath).lastPathComponent
    }
}

/// Parses standard `javac` stdout/stderr diagnostics into jump-to-line entries.
public enum JavacDiagnosticParser {
    public static func parse(_ output: String) -> [JavacDiagnostic] {
        let lines = output.components(separatedBy: .newlines)
        var diagnostics: [JavacDiagnostic] = []

        for index in lines.indices {
            let lineText = lines[index]
            guard let parsed = parseHeaderLine(lineText) else { continue }

            // Look ahead up to 3 lines for a caret (`^`) indicator if column wasn't inline.
            var caretColumn = parsed.column
            if caretColumn == nil {
                let upper = min(lines.count, index + 4)
                for lookahead in (index + 1)..<upper {
                    let candidate = lines[lookahead]
                    if let caretOffset = candidate.firstIndex(of: "^") {
                        let col = candidate.distance(from: candidate.startIndex, to: caretOffset) + 1
                        caretColumn = col
                        break
                    }
                    if parseHeaderLine(candidate) != nil { break }
                }
            }

            diagnostics.append(
                JavacDiagnostic(
                    filePath: parsed.filePath,
                    line: parsed.line,
                    column: caretColumn,
                    severity: parsed.severity,
                    message: parsed.message
                )
            )
        }

        return diagnostics
    }

    private struct HeaderMatch {
        let filePath: String
        let line: Int
        let column: Int?
        let severity: JavacDiagnostic.Severity
        let message: String
    }

    private static func parseHeaderLine(_ line: String) -> HeaderMatch? {
        for (marker, severity) in [
            (": error: ", JavacDiagnostic.Severity.error),
            (": warning: ", JavacDiagnostic.Severity.warning),
            (": note: ", JavacDiagnostic.Severity.note)
        ] {
            guard let markerRange = line.range(of: marker) else { continue }
            let prefix = String(line[..<markerRange.lowerBound])
            let message = String(line[markerRange.upperBound...]).trimmingCharacters(in: .whitespaces)

            let parts = prefix.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }

            // Handle either `path:line` or `path:line:col`.
            if parts.count >= 3,
               let lineNum = Int(parts[parts.count - 2]),
               let colNum = Int(parts[parts.count - 1]),
               lineNum > 0 {
                let path = parts.dropLast(2).joined(separator: ":")
                guard !path.isEmpty else { continue }
                return HeaderMatch(filePath: path, line: lineNum, column: colNum, severity: severity, message: message)
            }

            if let lineNum = Int(parts[parts.count - 1]), lineNum > 0 {
                let path = parts.dropLast(1).joined(separator: ":")
                guard !path.isEmpty else { continue }
                return HeaderMatch(filePath: path, line: lineNum, column: nil, severity: severity, message: message)
            }
        }
        return nil
    }
}
