import Foundation

/// Utilities for parsing and formatting command-line arguments entered in the UI.
public enum CommandArgs {
    /// Splits a shell-style argument string into individual arguments, supporting
    /// single quotes, double quotes, and backslash escapes.
    public static func split(_ raw: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var isEscaping = false
        var hasToken = false

        for ch in raw {
            if isEscaping {
                current.append(ch)
                isEscaping = false
                hasToken = true
                continue
            }

            if ch == "\\" && !inSingleQuote {
                isEscaping = true
                hasToken = true
                continue
            }

            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
                hasToken = true
                continue
            }

            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
                hasToken = true
                continue
            }

            if ch.isWhitespace && !inSingleQuote && !inDoubleQuote {
                if hasToken {
                    result.append(current)
                    current.removeAll(keepingCapacity: true)
                    hasToken = false
                }
                continue
            }

            current.append(ch)
            hasToken = true
        }

        if isEscaping {
            current.append("\\")
        }

        if hasToken {
            result.append(current)
        }

        return result
    }

    /// Formats parsed arguments for display in console command headers.
    public static func formatForDisplay(_ args: [String]) -> String {
        args.map { arg in
            if arg.isEmpty || arg.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" }) {
                let escaped = arg
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            return arg
        }.joined(separator: " ")
    }
}
