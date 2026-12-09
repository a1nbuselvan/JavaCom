import Foundation

/// Outcome of comparing program output against an optional expected output.
public struct OutputAssertionResult: Equatable, Sendable {
    public let passed: Bool
    public let summary: String
    public let firstMismatchLine: Int?
    public let expectedLine: String?
    public let actualLine: String?

    public init(
        passed: Bool,
        summary: String,
        firstMismatchLine: Int? = nil,
        expectedLine: String? = nil,
        actualLine: String? = nil
    ) {
        self.passed = passed
        self.summary = summary
        self.firstMismatchLine = firstMismatchLine
        self.expectedLine = expectedLine
        self.actualLine = actualLine
    }
}

/// Normalizes whitespace and compares actual program output against expected output.
public enum OutputMatcher {
    public static func compare(actualOutput: String, expectedOutput: String) -> OutputAssertionResult {
        let actualLines = normalizeLines(actualOutput)
        let expectedLines = normalizeLines(expectedOutput)

        if actualLines == expectedLines {
            return OutputAssertionResult(
                passed: true,
                summary: "PASS · Output matched (\(expectedLines.count) line(s))"
            )
        }

        let limit = max(actualLines.count, expectedLines.count)
        for index in 0..<limit {
            let exp = index < expectedLines.count ? expectedLines[index] : "<EOF>"
            let act = index < actualLines.count ? actualLines[index] : "<EOF>"
            if exp != act {
                return OutputAssertionResult(
                    passed: false,
                    summary: "FAIL · Line \(index + 1): expected \"\(exp)\", got \"\(act)\"",
                    firstMismatchLine: index + 1,
                    expectedLine: exp,
                    actualLine: act
                )
            }
        }

        return OutputAssertionResult(passed: false, summary: "FAIL · Output differed")
    }

    private static func normalizeLines(_ text: String) -> [String] {
        var lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line in
                String(line.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
            }

        while let last = lines.last, last.isEmpty {
            lines.removeLast()
        }
        return lines
    }
}
