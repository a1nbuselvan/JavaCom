import Foundation

public enum JavaTokenKind: Equatable, Sendable {
    case keyword
    case type
    case string
    case comment
    case number
}

public struct JavaToken: Equatable, Sendable {
    public let range: NSRange
    public let kind: JavaTokenKind

    public init(range: NSRange, kind: JavaTokenKind) {
        self.range = range
        self.kind = kind
    }
}

/// Fast UTF-16 Java syntax tokenizer supporting comments, strings, text blocks (`"""`),
/// annotations, numeric literals, keywords, and type names.
public enum JavaTokenizer {
    private static let keywords: Set<String> = [
        "abstract", "assert", "boolean", "break", "byte", "case", "catch", "char",
        "class", "const", "continue", "default", "do", "double", "else", "enum",
        "extends", "false", "final", "finally", "float", "for", "goto", "if",
        "implements", "import", "instanceof", "int", "interface", "long", "native",
        "new", "null", "package", "private", "protected", "public", "record",
        "return", "sealed", "short", "static", "strictfp", "super", "switch",
        "synchronized", "this", "throw", "throws", "transient", "true", "try",
        "var", "void", "volatile", "while", "yield"
    ]

    public static func tokenize(_ source: String) -> [JavaToken] {
        let utf16 = Array(source.utf16)
        let count = utf16.count
        var tokens: [JavaToken] = []
        tokens.reserveCapacity(max(16, count / 12))

        var i = 0
        while i < count {
            let c = utf16[i]

            // Line comment //
            if c == 47, i + 1 < count, utf16[i + 1] == 47 {
                let start = i
                i += 2
                while i < count, utf16[i] != 10 { i += 1 }
                tokens.append(JavaToken(range: NSRange(location: start, length: i - start), kind: .comment))
                continue
            }

            // Block comment /* ... */
            if c == 47, i + 1 < count, utf16[i + 1] == 42 {
                let start = i
                i += 2
                while i + 1 < count, !(utf16[i] == 42 && utf16[i + 1] == 47) { i += 1 }
                i = (i + 1 < count) ? (i + 2) : count
                tokens.append(JavaToken(range: NSRange(location: start, length: i - start), kind: .comment))
                continue
            }

            // Text block """ ... """
            if c == 34, i + 2 < count, utf16[i + 1] == 34, utf16[i + 2] == 34 {
                let start = i
                i += 3
                while i < count {
                    if utf16[i] == 92 {
                        i = min(count, i + 2)
                        continue
                    }
                    if utf16[i] == 34, i + 2 < count, utf16[i + 1] == 34, utf16[i + 2] == 34 {
                        i += 3
                        break
                    }
                    i += 1
                }
                tokens.append(JavaToken(range: NSRange(location: start, length: i - start), kind: .string))
                continue
            }

            // String literal "..." or char literal '...'
            if c == 34 || c == 39 {
                let quote = c
                let start = i
                i += 1
                while i < count {
                    if utf16[i] == 92 {
                        i = min(count, i + 2)
                        continue
                    }
                    if utf16[i] == quote {
                        i += 1
                        break
                    }
                    if utf16[i] == 10 { break }
                    i += 1
                }
                tokens.append(JavaToken(range: NSRange(location: start, length: i - start), kind: .string))
                continue
            }

            // Annotation @Name
            if c == 64, i + 1 < count, isIdentStart(utf16[i + 1]) {
                let start = i
                i += 2
                while i < count, isIdentPart(utf16[i]) { i += 1 }
                tokens.append(JavaToken(range: NSRange(location: start, length: i - start), kind: .type))
                continue
            }

            // Number literal
            if isDigit(c) {
                let start = i
                i += 1
                while i < count, isNumericContinuation(utf16[i]) {
                    i += 1
                }
                tokens.append(JavaToken(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }

            // Identifier / Keyword
            if isIdentStart(c) {
                let start = i
                i += 1
                while i < count, isIdentPart(utf16[i]) { i += 1 }
                let len = i - start
                let word = utf16.withUnsafeBufferPointer { buf in
                    String(utf16CodeUnits: buf.baseAddress! + start, count: len)
                }
                if keywords.contains(word) {
                    tokens.append(JavaToken(range: NSRange(location: start, length: len), kind: .keyword))
                } else if let first = word.first, first.isUppercase {
                    tokens.append(JavaToken(range: NSRange(location: start, length: len), kind: .type))
                }
                continue
            }

            i += 1
        }
        return tokens
    }

    private static func isDigit(_ c: UInt16) -> Bool {
        c >= 48 && c <= 57
    }

    private static func isNumericContinuation(_ c: UInt16) -> Bool {
        isDigit(c)
            || c == 46 || c == 95
            || c == 120 || c == 88
            || (c >= 97 && c <= 102)
            || (c >= 65 && c <= 70)
            || c == 76 || c == 108
    }

    private static func isIdentStart(_ c: UInt16) -> Bool {
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36
    }

    private static func isIdentPart(_ c: UInt16) -> Bool {
        isIdentStart(c) || isDigit(c)
    }
}

/// Pure lexical, indentation, comment-toggle, and line-navigation support for Java code.
public enum JavaEditorSupport {
    public static let indentUnit = "    "

    public static let autoClosePairs: [Character: Character] = [
        "{": "}",
        "(": ")",
        "[": "]",
        "\"": "\"",
        "'": "'"
    ]

    public static let closingToOpenUTF16: [Character: (open: UInt16, close: UInt16)] = [
        "}": (123, 125),
        ")": (40, 41),
        "]": (91, 93)
    ]

    public enum LexicalState: Equatable, Sendable {
        case code
        case lineComment
        case blockComment
        case string
        case textBlock
        case char
    }

    public struct LexicalContext: Equatable, Sendable {
        public let state: LexicalState
        public let isEscapedAtCursor: Bool
        public let openBraceOffsets: [Int]
    }

    public struct TextEdit: Equatable, Sendable {
        public let replaceRange: NSRange
        public let replacement: String
        public let newSelection: NSRange

        public init(replaceRange: NSRange, replacement: String, newSelection: NSRange) {
            self.replaceRange = replaceRange
            self.replacement = replacement
            self.newSelection = newSelection
        }
    }

    public static func character(in nsString: NSString, at utf16Index: Int) -> Character? {
        guard utf16Index >= 0 && utf16Index < nsString.length else { return nil }
        let unit = nsString.character(at: utf16Index)
        guard let scalar = UnicodeScalar(unit) else { return nil }
        return Character(scalar)
    }

    public static func shouldAutoClose(nextChar: Character?) -> Bool {
        guard let nextChar else { return true }
        return nextChar.isWhitespace || ")}],;:.".contains(nextChar)
    }

    public static func visualColumn(of text: String) -> Int {
        var col = 0
        for ch in text {
            col += (ch == "\t") ? (4 - (col % 4)) : 1
        }
        return col
    }

    public static func dedentedIndent(_ indent: String) -> String {
        if indent.hasSuffix(indentUnit) {
            return String(indent.dropLast(indentUnit.count))
        }
        if indent.hasSuffix("\t") {
            return String(indent.dropLast())
        }
        let trailingSpaces = indent.reversed().prefix(while: { $0 == " " }).count
        if trailingSpaces > 0 {
            return String(indent.dropLast(min(4, trailingSpaces)))
        }
        return ""
    }

    public static func lexicalContext(in source: String, at utf16Offset: Int) -> LexicalContext {
        scanLexical(in: source, upTo: utf16Offset).context
    }

    public static func delimiterBalance(in source: String, open: UInt16, close: UInt16) -> Int {
        let counts = scanLexical(in: source, upTo: nil)
        switch open {
        case 123: return counts.braceBalance
        case 40: return counts.parenBalance
        case 91: return counts.bracketBalance
        default: return 0
        }
    }

    public static func matchingOpenBraceIndent(in source: String, before utf16Offset: Int) -> String? {
        let context = lexicalContext(in: source, at: utf16Offset)
        guard let braceOffset = context.openBraceOffsets.last else { return nil }
        let nsString = source as NSString
        let lineRange = nsString.lineRange(for: NSRange(location: braceOffset, length: 0))
        let line = nsString.substring(with: lineRange)
        return String(line.prefix(while: { $0 == " " || $0 == "\t" }))
    }

    /// Computes a UTF-16 `NSRange` for jumping to a 1-based line (and optional 1-based column).
    public static func utf16Range(forLine targetLine: Int, column: Int? = nil, in source: String) -> NSRange {
        let nsString = source as NSString
        let totalLength = nsString.length
        guard totalLength > 0 else { return NSRange(location: 0, length: 0) }

        let clampedLine = max(1, targetLine)
        var currentLine = 1
        var index = 0

        while currentLine < clampedLine && index < totalLength {
            let lineRange = nsString.lineRange(for: NSRange(location: index, length: 0))
            if lineRange.upperBound <= index { break }
            index = lineRange.upperBound
            currentLine += 1
        }

        let targetLineRange = nsString.lineRange(for: NSRange(location: min(index, totalLength), length: 0))
        let contentUpper = contentEnd(of: targetLineRange, in: nsString)
        let lineLen = max(0, contentUpper - targetLineRange.location)

        if let column, column > 0 {
            let colOffset = min(column - 1, lineLen)
            return NSRange(location: targetLineRange.location + colOffset, length: 0)
        }
        return NSRange(location: targetLineRange.location, length: 0)
    }

    /// Finds the matching delimiter UTF-16 range when `utf16Offset` is immediately before or after
    /// `(`, `)`, `[`, `]`, `{`, or `}` in code context (ignoring comments and strings).
    public static func matchingDelimiterPositions(in source: String, at utf16Offset: Int) -> (open: Int, close: Int)? {
        let utf16 = Array(source.utf16)
        guard !utf16.isEmpty else { return nil }

        let probeIndex: Int?
        if utf16Offset > 0, isBracketUnit(utf16[utf16Offset - 1]) {
            probeIndex = utf16Offset - 1
        } else if utf16Offset < utf16.count, isBracketUnit(utf16[utf16Offset]) {
            probeIndex = utf16Offset
        } else {
            probeIndex = nil
        }
        guard let target = probeIndex else { return nil }

        // Single pass building lexical token positions and matching pairs.
        var stack: [(char: UInt16, pos: Int)] = []
        var state: LexicalState = .code
        var i = 0
        let count = utf16.count

        while i < count {
            let c = utf16[i]
            switch state {
            case .code:
                if c == 47, i + 1 < count, utf16[i + 1] == 47 {
                    state = .lineComment
                    i += 2
                    continue
                }
                if c == 47, i + 1 < count, utf16[i + 1] == 42 {
                    state = .blockComment
                    i += 2
                    continue
                }
                if c == 34, i + 2 < count, utf16[i + 1] == 34, utf16[i + 2] == 34 {
                    state = .textBlock
                    i += 3
                    continue
                }
                if c == 34 {
                    state = .string
                    i += 1
                    continue
                }
                if c == 39 {
                    state = .char
                    i += 1
                    continue
                }

                if c == 40 || c == 91 || c == 123 {
                    stack.append((c, i))
                } else if c == 41 || c == 93 || c == 125 {
                    let expectedOpen: UInt16 = (c == 41) ? 40 : (c == 93 ? 91 : 123)
                    if let last = stack.last, last.char == expectedOpen {
                        stack.removeLast()
                        if last.pos == target || i == target {
                            return (last.pos, i)
                        }
                    } else if i == target {
                        return nil
                    }
                }
                i += 1

            case .lineComment:
                if c == 10 { state = .code }
                i += 1
            case .blockComment:
                if c == 42, i + 1 < count, utf16[i + 1] == 47 {
                    state = .code
                    i += 2
                    continue
                }
                i += 1
            case .string:
                if c == 92 { i = min(count, i + 2); continue }
                if c == 34 || c == 10 { state = .code }
                i += 1
            case .textBlock:
                if c == 92 { i = min(count, i + 2); continue }
                if c == 34, i + 2 < count, utf16[i + 1] == 34, utf16[i + 2] == 34 {
                    state = .code
                    i += 3
                    continue
                }
                i += 1
            case .char:
                if c == 92 { i = min(count, i + 2); continue }
                if c == 39 || c == 10 { state = .code }
                i += 1
            }
        }
        return nil
    }

    private static func isBracketUnit(_ c: UInt16) -> Bool {
        c == 40 || c == 41 || c == 91 || c == 93 || c == 123 || c == 125
    }

    /// Toggles `// ` line comments across all lines covered by `selection` (⌘/).
    public static func toggleLineComments(in source: String, selection: NSRange) -> TextEdit {
        let nsString = source as NSString
        let safeLoc = min(max(0, selection.location), nsString.length)
        let safeUpper = min(max(safeLoc, selection.upperBound), nsString.length)
        let lineRange = nsString.lineRange(for: NSRange(location: safeLoc, length: safeUpper - safeLoc))
        let block = nsString.substring(with: lineRange)
        let hasTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if hasTrailingNewline && lines.last == "" {
            lines.removeLast()
        }

        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let shouldUncomment = !nonEmptyLines.isEmpty && nonEmptyLines.allSatisfy {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }

        let updatedLines: [String] = lines.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return line }
            if shouldUncomment {
                let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                let rest = String(line.dropFirst(indent.count))
                if rest.hasPrefix("// ") {
                    return indent + String(rest.dropFirst(3))
                } else if rest.hasPrefix("//") {
                    return indent + String(rest.dropFirst(2))
                }
                return line
            } else {
                let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                let rest = String(line.dropFirst(indent.count))
                return indent + "// " + rest
            }
        }

        let replacement = updatedLines.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        let replacementNSLength = (replacement as NSString).length
        let newSel: NSRange
        if selection.length == 0 {
            let delta = replacementNSLength - lineRange.length
            let nextLoc = max(lineRange.location, min(lineRange.location + replacementNSLength, selection.location + delta))
            newSel = NSRange(location: nextLoc, length: 0)
        } else {
            let selectLen = max(0, replacementNSLength - (hasTrailingNewline ? 1 : 0))
            newSel = NSRange(location: lineRange.location, length: selectLen)
        }
        return TextEdit(replaceRange: lineRange, replacement: replacement, newSelection: newSel)
    }

    /// Indents all lines touched by `selection` by 4 spaces (⌘]).
    public static func indentLines(in source: String, selection: NSRange) -> TextEdit {
        let nsString = source as NSString
        let safeLoc = min(max(0, selection.location), nsString.length)
        let safeUpper = min(max(safeLoc, selection.upperBound), nsString.length)
        let lineRange = nsString.lineRange(for: NSRange(location: safeLoc, length: safeUpper - safeLoc))
        let block = nsString.substring(with: lineRange)
        let hasTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if hasTrailingNewline && lines.last == "" {
            lines.removeLast()
        }

        let updated = lines.map { $0.isEmpty ? "" : (indentUnit + $0) }
        let replacement = updated.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        let replacementLen = (replacement as NSString).length
        let newSel: NSRange
        if selection.length == 0 {
            let added = lines.first?.isEmpty == false ? indentUnit.count : 0
            newSel = NSRange(location: selection.location + added, length: 0)
        } else {
            newSel = NSRange(location: lineRange.location, length: max(0, replacementLen - (hasTrailingNewline ? 1 : 0)))
        }
        return TextEdit(replaceRange: lineRange, replacement: replacement, newSelection: newSel)
    }

    /// Outdents all lines touched by `selection` by up to 4 spaces or 1 tab (⌘[).
    public static func outdentLines(in source: String, selection: NSRange) -> TextEdit? {
        let nsString = source as NSString
        let safeLoc = min(max(0, selection.location), nsString.length)
        let safeUpper = min(max(safeLoc, selection.upperBound), nsString.length)
        let lineRange = nsString.lineRange(for: NSRange(location: safeLoc, length: safeUpper - safeLoc))
        let block = nsString.substring(with: lineRange)
        let hasTrailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if hasTrailingNewline && lines.last == "" {
            lines.removeLast()
        }

        var changed = false
        var firstLineRemoved = 0
        let updated = lines.enumerated().map { index, line -> String in
            if line.hasPrefix(indentUnit) {
                changed = true
                if index == 0 { firstLineRemoved = 4 }
                return String(line.dropFirst(4))
            } else if line.hasPrefix("\t") {
                changed = true
                if index == 0 { firstLineRemoved = 1 }
                return String(line.dropFirst(1))
            } else {
                let leadingSpaces = line.prefix(while: { $0 == " " }).count
                if leadingSpaces > 0 {
                    changed = true
                    if index == 0 { firstLineRemoved = leadingSpaces }
                    return String(line.dropFirst(leadingSpaces))
                }
            }
            return line
        }
        guard changed else { return nil }

        let replacement = updated.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        let replacementLen = (replacement as NSString).length
        let newSel: NSRange
        if selection.length == 0 {
            newSel = NSRange(location: max(lineRange.location, selection.location - firstLineRemoved), length: 0)
        } else {
            newSel = NSRange(location: lineRange.location, length: max(0, replacementLen - (hasTrailingNewline ? 1 : 0)))
        }
        return TextEdit(replaceRange: lineRange, replacement: replacement, newSelection: newSel)
    }

    public static func newlineEdit(in source: String, selection sel: NSRange) -> TextEdit {
        let nsString = source as NSString
        let startLineRange = nsString.lineRange(for: NSRange(location: sel.location, length: 0))
        let endLineRange = nsString.lineRange(for: NSRange(location: sel.upperBound, length: 0))
        let prefixLength = max(0, sel.location - startLineRange.location)
        let lineBeforeCursor = nsString.substring(with: NSRange(location: startLineRange.location, length: prefixLength))

        let endLineContentEnd = contentEnd(of: endLineRange, in: nsString)
        let suffixLength = max(0, endLineContentEnd - sel.upperBound)
        let lineAfterCursor = nsString.substring(with: NSRange(location: sel.upperBound, length: suffixLength))

        let baseIndent = String(lineBeforeCursor.prefix(while: { $0 == " " || $0 == "\t" }))
        let context = lexicalContext(in: source, at: sel.location)
        let trimmedBefore = stripTrailingLineComment(lineBeforeCursor).trimmingCharacters(in: .whitespaces)
        let trimmedAfter = lineAfterCursor.trimmingCharacters(in: .whitespaces)

        // 1. Expand empty paired delimiters across lines: {|} -> {\n    |\n}
        let isEmptyPairSplit = context.state == .code && (
            (trimmedBefore.hasSuffix("{") && trimmedAfter.hasPrefix("}")) ||
            (trimmedBefore.hasSuffix("(") && trimmedAfter.hasPrefix(")")) ||
            (trimmedBefore.hasSuffix("[") && trimmedAfter.hasPrefix("]"))
        )
        if isEmptyPairSplit {
            let leadingAfterSpaces = lineAfterCursor.prefix(while: { $0 == " " || $0 == "\t" })
            let replaceRange = NSRange(location: sel.location, length: sel.length + (leadingAfterSpaces as NSString).length)
            let middleIndent = baseIndent + indentUnit
            let replacement = "\n" + middleIndent + "\n" + baseIndent
            let cursorLoc = sel.location + 1 + (middleIndent as NSString).length
            return TextEdit(replaceRange: replaceRange, replacement: replacement, newSelection: NSRange(location: cursorLoc, length: 0))
        }

        // 2. Continue block comments cleanly
        if context.state == .blockComment {
            let rawTrimmedBefore = lineBeforeCursor.trimmingCharacters(in: .whitespaces)
            if rawTrimmedBefore.hasPrefix("/**") || rawTrimmedBefore.hasPrefix("/*") {
                if trimmedAfter.hasPrefix("*/") {
                    let leadingAfterSpaces = lineAfterCursor.prefix(while: { $0 == " " || $0 == "\t" })
                    let replaceRange = NSRange(location: sel.location, length: sel.length + (leadingAfterSpaces as NSString).length)
                    let middleLine = baseIndent + " * "
                    let replacement = "\n" + middleLine + "\n" + baseIndent + " "
                    let cursorLoc = sel.location + 1 + (middleLine as NSString).length
                    return TextEdit(replaceRange: replaceRange, replacement: replacement, newSelection: NSRange(location: cursorLoc, length: 0))
                }
                let nextIndent = baseIndent + " * "
                let replacement = "\n" + nextIndent
                return TextEdit(replaceRange: sel, replacement: replacement, newSelection: NSRange(location: sel.location + (replacement as NSString).length, length: 0))
            } else if rawTrimmedBefore.hasPrefix("*") {
                let nextIndent = baseIndent + "* "
                let replacement = "\n" + nextIndent
                return TextEdit(replaceRange: sel, replacement: replacement, newSelection: NSRange(location: sel.location + (replacement as NSString).length, length: 0))
            }
        }

        // 3. Trim whitespace-only line when pressing Enter so blank lines stay clean
        if lineBeforeCursor.allSatisfy({ $0 == " " || $0 == "\t" }) && lineAfterCursor.isEmpty && !baseIndent.isEmpty {
            let replaceRange = NSRange(location: startLineRange.location, length: prefixLength + sel.length)
            let replacement = "\n" + baseIndent
            let cursorLoc = startLineRange.location + (replacement as NSString).length
            return TextEdit(replaceRange: replaceRange, replacement: replacement, newSelection: NSRange(location: cursorLoc, length: 0))
        }

        // 4. Compute next line indentation
        var nextIndent = baseIndent
        if context.state == .code {
            if trimmedBefore.hasSuffix("{") ||
               isUnbracedControlHeader(trimmedBefore) ||
               isSwitchLabel(trimmedBefore) ||
               hasUnclosedOpenDelimiter(trimmedBefore) {
                nextIndent = baseIndent + indentUnit
            } else if trimmedBefore.hasSuffix(";") {
                nextIndent = dedentedAfterSingleLineControl(baseIndent: baseIndent, beforeLineStart: startLineRange.location, in: nsString)
            }
        }

        let replacement = "\n" + nextIndent
        let cursorLoc = sel.location + (replacement as NSString).length
        return TextEdit(replaceRange: sel, replacement: replacement, newSelection: NSRange(location: cursorLoc, length: 0))
    }

    private struct ScanResult {
        let context: LexicalContext
        let braceBalance: Int
        let parenBalance: Int
        let bracketBalance: Int
    }

    private static func scanLexical(in source: String, upTo utf16Offset: Int?) -> ScanResult {
        let utf16 = Array(source.utf16)
        let limit = utf16Offset.map { min(max(0, $0), utf16.count) } ?? utf16.count
        var state: LexicalState = .code
        var isEscapedAtCursor = false
        var openBraces: [Int] = []
        var braceBalance = 0
        var parenBalance = 0
        var bracketBalance = 0

        var i = 0
        while i < limit {
            let c = utf16[i]
            switch state {
            case .code:
                if c == 47, i + 1 < limit, utf16[i + 1] == 47 {
                    state = .lineComment
                    i += 2
                    continue
                }
                if c == 47, i + 1 < limit, utf16[i + 1] == 42 {
                    state = .blockComment
                    i += 2
                    continue
                }
                if c == 34, i + 2 < limit, utf16[i + 1] == 34, utf16[i + 2] == 34 {
                    state = .textBlock
                    i += 3
                    continue
                }
                if c == 34 {
                    state = .string
                    i += 1
                    continue
                }
                if c == 39 {
                    state = .char
                    i += 1
                    continue
                }
                switch c {
                case 123:
                    openBraces.append(i)
                    braceBalance += 1
                case 125:
                    if !openBraces.isEmpty { openBraces.removeLast() }
                    braceBalance -= 1
                case 40:
                    parenBalance += 1
                case 41:
                    parenBalance -= 1
                case 91:
                    bracketBalance += 1
                case 93:
                    bracketBalance -= 1
                default:
                    break
                }
                i += 1

            case .lineComment:
                if c == 10 { state = .code }
                i += 1

            case .blockComment:
                if c == 42, i + 1 < limit, utf16[i + 1] == 47 {
                    state = .code
                    i += 2
                    continue
                }
                i += 1

            case .string:
                if c == 92 {
                    if i + 1 < limit {
                        i += 2
                        continue
                    } else {
                        isEscapedAtCursor = true
                        i += 1
                        continue
                    }
                }
                if c == 34 || c == 10 {
                    state = .code
                }
                i += 1

            case .textBlock:
                if c == 92 {
                    if i + 1 < limit {
                        i += 2
                        continue
                    } else {
                        isEscapedAtCursor = true
                        i += 1
                        continue
                    }
                }
                if c == 34, i + 2 < limit, utf16[i + 1] == 34, utf16[i + 2] == 34 {
                    state = .code
                    i += 3
                    continue
                }
                i += 1

            case .char:
                if c == 92 {
                    if i + 1 < limit {
                        i += 2
                        continue
                    } else {
                        isEscapedAtCursor = true
                        i += 1
                        continue
                    }
                }
                if c == 39 || c == 10 {
                    state = .code
                }
                i += 1
            }
        }

        return ScanResult(
            context: LexicalContext(state: state, isEscapedAtCursor: isEscapedAtCursor, openBraceOffsets: openBraces),
            braceBalance: braceBalance,
            parenBalance: parenBalance,
            bracketBalance: bracketBalance
        )
    }

    private static func contentEnd(of lineRange: NSRange, in nsString: NSString) -> Int {
        var end = lineRange.upperBound
        while end > lineRange.location {
            let c = nsString.character(at: end - 1)
            if c == 10 || c == 13 {
                end -= 1
            } else {
                break
            }
        }
        return end
    }

    private static func stripTrailingLineComment(_ line: String) -> String {
        let utf16 = Array(line.utf16)
        var inString = false
        var inChar = false
        var i = 0
        while i < utf16.count {
            let c = utf16[i]
            if inString {
                if c == 92 { i += 2; continue }
                if c == 34 { inString = false }
            } else if inChar {
                if c == 92 { i += 2; continue }
                if c == 39 { inChar = false }
            } else {
                if c == 34 { inString = true }
                else if c == 39 { inChar = true }
                else if c == 47, i + 1 < utf16.count, utf16[i + 1] == 47 {
                    return utf16.withUnsafeBufferPointer { buf in
                        String(utf16CodeUnits: buf.baseAddress!, count: i)
                    }
                }
            }
            i += 1
        }
        return line
    }

    private static func isUnbracedControlHeader(_ trimmed: String) -> Bool {
        if trimmed == "else" || trimmed == "do" {
            return true
        }
        for prefix in ["else if", "if", "for", "while"] {
            if let rest = remainderAfterKeyword(prefix, in: trimmed) {
                return isBalancedSingleParenthesizedExpression(rest)
            }
        }
        return false
    }

    private static func remainderAfterKeyword(_ keyword: String, in text: String) -> String? {
        guard text.hasPrefix(keyword) else { return nil }
        let after = text.dropFirst(keyword.count)
        guard let first = after.first, first == "(" || first.isWhitespace else { return nil }
        return String(after).trimmingCharacters(in: .whitespaces)
    }

    private static func isBalancedSingleParenthesizedExpression(_ text: String) -> Bool {
        guard text.hasPrefix("("), text.hasSuffix(")") else { return false }
        let utf16 = Array(text.utf16)
        var inString = false
        var inChar = false
        var depth = 0
        var i = 0
        while i < utf16.count {
            let c = utf16[i]
            if inString {
                if c == 92 { i += 2; continue }
                if c == 34 { inString = false }
            } else if inChar {
                if c == 92 { i += 2; continue }
                if c == 39 { inChar = false }
            } else {
                if c == 34 { inString = true }
                else if c == 39 { inChar = true }
                else if c == 40 { depth += 1 }
                else if c == 41 {
                    depth -= 1
                    if depth == 0 {
                        return i == utf16.count - 1
                    }
                    if depth < 0 { return false }
                }
            }
            i += 1
        }
        return false
    }

    private static func isSwitchLabel(_ trimmed: String) -> Bool {
        guard trimmed.hasSuffix(":") else { return false }
        return trimmed.hasPrefix("case ") || trimmed.hasPrefix("default:") || trimmed.hasPrefix("default ")
    }

    private static func hasUnclosedOpenDelimiter(_ trimmed: String) -> Bool {
        let utf16 = Array(trimmed.utf16)
        var inString = false
        var inChar = false
        var parenDepth = 0
        var bracketDepth = 0
        var i = 0
        while i < utf16.count {
            let c = utf16[i]
            if inString {
                if c == 92 { i += 2; continue }
                if c == 34 { inString = false }
            } else if inChar {
                if c == 92 { i += 2; continue }
                if c == 39 { inChar = false }
            } else {
                if c == 34 { inString = true }
                else if c == 39 { inChar = true }
                else if c == 40 { parenDepth += 1 }
                else if c == 41 { parenDepth = max(0, parenDepth - 1) }
                else if c == 91 { bracketDepth += 1 }
                else if c == 93 { bracketDepth = max(0, bracketDepth - 1) }
            }
            i += 1
        }
        return parenDepth > 0 || bracketDepth > 0
    }

    private static func dedentedAfterSingleLineControl(baseIndent: String, beforeLineStart: Int, in nsString: NSString) -> String {
        var currentIndent = baseIndent
        var searchPos = beforeLineStart

        while searchPos > 0 {
            let prevRange = nsString.lineRange(for: NSRange(location: searchPos - 1, length: 0))
            let prevEnd = contentEnd(of: prevRange, in: nsString)
            let prevLine = nsString.substring(with: NSRange(location: prevRange.location, length: max(0, prevEnd - prevRange.location)))
            let prevTrimmed = stripTrailingLineComment(prevLine).trimmingCharacters(in: .whitespaces)
            searchPos = prevRange.location

            if prevTrimmed.isEmpty {
                continue
            }
            let prevIndent = String(prevLine.prefix(while: { $0 == " " || $0 == "\t" }))
            if isUnbracedControlHeader(prevTrimmed),
               visualColumn(of: prevIndent) < visualColumn(of: currentIndent) {
                currentIndent = prevIndent
                continue
            }
            break
        }

        return currentIndent
    }
}
