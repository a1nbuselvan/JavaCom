import Foundation
import Testing
@testable import JavaComCore

@Suite("JavaComCore Suite")
struct JavaComCoreTests {
    @Test("CommandArgs splits quotes/escapes and formats cleanly")
    func commandArgsSplitAndFormat() {
        let parsed = CommandArgs.split(#"alpha "hello world" 'single quoted' escaped\ space ""#)
        #expect(parsed == ["alpha", "hello world", "single quoted", "escaped space", ""])

        let formatted = CommandArgs.formatForDisplay(["--name", "Jane Doe", "42"])
        #expect(formatted == #"--name "Jane Doe" 42"#)
    }

    @Test("resolveMainClass ignores comments and string literals")
    func resolveMainClassIgnoresComments() {
        let source = """
        /* package fake.pkg; */
        // package also.fake;
        package com.example.app; // trailing comment

        public class Main {
            String hint = "package not.this;";
        }
        """
        #expect(
            JavaSourceAnalysis.resolveMainClass(source: source, fallbackClass: "Main") == "com.example.app.Main"
        )
        #expect(
            JavaSourceAnalysis.resolveMainClass(source: "public class Plain {}", fallbackClass: "Plain") == "Plain"
        )
    }

    @Test("scanProject collects .java and .jar files and skips .javarun-build")
    func scanProjectCollectsJavaAndJar() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("javacom-scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("libs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent(".javarun-build"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent(".hidden"), withIntermediateDirectories: true)

        try "class A {}".write(to: tempRoot.appendingPathComponent("src/A.java"), atomically: true, encoding: .utf8)
        try "class B {}".write(to: tempRoot.appendingPathComponent("B.java"), atomically: true, encoding: .utf8)
        try "class Ignored {}".write(to: tempRoot.appendingPathComponent(".javarun-build/Ignored.java"), atomically: true, encoding: .utf8)
        try "class Hidden {}".write(to: tempRoot.appendingPathComponent(".hidden/Hidden.java"), atomically: true, encoding: .utf8)
        try Data().write(to: tempRoot.appendingPathComponent("libs/gson.jar"))

        let scan = JavaSourceAnalysis.scanProject(at: tempRoot)
        #expect(scan.javaFiles.map { JavaSourceAnalysis.relativePath(of: $0, from: tempRoot) } == ["B.java", "src/A.java"])
        #expect(scan.jarFiles.map { JavaSourceAnalysis.relativePath(of: $0, from: tempRoot) } == ["libs/gson.jar"])
    }

    @Test("JavacDiagnosticParser parses errors, warnings, and caret columns")
    func diagnosticParser() {
        let output = """
        /Users/dev/Proj/Main.java:4: error: ';' expected
                System.out.println("Hi")
                                        ^
        /Users/dev/Proj/Util.java:12:3: warning: [deprecation] foo() is deprecated
        2 errors
        """
        let diags = JavacDiagnosticParser.parse(output)
        #expect(diags.count == 2)

        #expect(diags[0].filePath == "/Users/dev/Proj/Main.java")
        #expect(diags[0].line == 4)
        #expect(diags[0].column == 33)
        #expect(diags[0].severity == .error)
        #expect(diags[0].message == "';' expected")

        #expect(diags[1].filePath == "/Users/dev/Proj/Util.java")
        #expect(diags[1].line == 12)
        #expect(diags[1].column == 3)
        #expect(diags[1].severity == .warning)
    }

    @Test("OutputCollector preserves split multi-byte UTF-8 and enforces cap")
    func outputCollectorUTF8AndCap() {
        let collector = OutputCollector(prefix: "", maxCharacters: 20) { _ in }
        let emojiBytes = Array("Hi 🚀".utf8)
        collector.append(data: Data(emojiBytes.prefix(4)))
        collector.append(data: Data(emojiBytes.suffix(from: 4)))
        collector.finishStreaming()
        #expect(collector.currentText() == "Hi 🚀")

        let capped = OutputCollector(prefix: "", maxCharacters: 5) { _ in }
        capped.append(text: "1234567890")
        capped.finishStreaming()
        #expect(capped.currentText().hasPrefix("12345"))
        #expect(capped.currentText().contains("truncated"))
    }

    @Test("OutputMatcher normalizes trailing whitespace and finds first diff")
    func outputMatcher() {
        let pass = OutputMatcher.compare(
            actualOutput: "Hello   \r\nWorld\t\n\n",
            expectedOutput: "Hello\nWorld"
        )
        #expect(pass.passed)

        let fail = OutputMatcher.compare(
            actualOutput: "1\n2\n3\n",
            expectedOutput: "1\n99\n3"
        )
        #expect(!fail.passed)
        #expect(fail.firstMismatchLine == 2)
        #expect(fail.expectedLine == "99")
        #expect(fail.actualLine == "2")
    }

    @Test("JavaTokenizer handles keywords, types, numbers, strings, and text blocks")
    func tokenizerHighlights() {
        let code = """
        @Override
        public String greet() {
            int n = 42;
            return \"\"\"
            hello
            \"\"\";
        }
        """
        let tokens = JavaTokenizer.tokenize(code)
        #expect(tokens.contains { $0.kind == .type })
        #expect(tokens.contains { $0.kind == .keyword })
        #expect(tokens.contains { $0.kind == .number })
        #expect(tokens.contains { $0.kind == .string })
    }

    @Test("JavaEditorSupport toggles comments, indents/outdents, and jumps to line")
    func editorSupportEditingAndNavigation() {
        let src = "    int a = 1;\n    int b = 2;\n"
        let fullSel = NSRange(location: 0, length: (src as NSString).length)

        let commented = JavaEditorSupport.toggleLineComments(in: src, selection: fullSel)
        #expect(commented.replacement == "    // int a = 1;\n    // int b = 2;\n")

        let uncommented = JavaEditorSupport.toggleLineComments(
            in: commented.replacement,
            selection: NSRange(location: 0, length: (commented.replacement as NSString).length)
        )
        #expect(uncommented.replacement == src)

        let indented = JavaEditorSupport.indentLines(in: src, selection: fullSel)
        #expect(indented.replacement == "        int a = 1;\n        int b = 2;\n")

        let outdented = JavaEditorSupport.outdentLines(
            in: indented.replacement,
            selection: NSRange(location: 0, length: (indented.replacement as NSString).length)
        )
        #expect(outdented?.replacement == src)

        let jump = JavaEditorSupport.utf16Range(forLine: 2, column: 5, in: src)
        #expect(jump == NSRange(location: 19, length: 0))
    }

    @Test("JavaEditorSupport newline expands empty braces")
    func editorSupportNewlineExpandsBraces() {
        let code = "if (true) {}"
        let cursorBetweenBraces = NSRange(location: 11, length: 0)
        let edit = JavaEditorSupport.newlineEdit(in: code, selection: cursorBetweenBraces)
        let ns = code as NSString
        let result = ns.replacingCharacters(in: edit.replaceRange, with: edit.replacement)
        #expect(result == "if (true) {\n    \n}")
        #expect(edit.newSelection == NSRange(location: 16, length: 0))
    }

    @Test("JavaSourceAnalysis computes zero-copy line and column accurately")
    func lineAndColumnAtUTF16Offset() {
        let text = "abc\n12345\nxy"
        #expect(JavaSourceAnalysis.lineAndColumn(atUTF16Offset: 0, in: text) == (1, 1))
        #expect(JavaSourceAnalysis.lineAndColumn(atUTF16Offset: 3, in: text) == (1, 4))
        #expect(JavaSourceAnalysis.lineAndColumn(atUTF16Offset: 4, in: text) == (2, 1))
        #expect(JavaSourceAnalysis.lineAndColumn(atUTF16Offset: 7, in: text) == (2, 4))
        #expect(JavaSourceAnalysis.lineAndColumn(atUTF16Offset: 12, in: text) == (3, 3))
    }

    @Test("matchingDelimiterPositions matches brackets and ignores strings/comments")
    func matchingDelimiterPositions() {
        let code = #"call("(") + arr[0]"#
        let openCall = JavaEditorSupport.matchingDelimiterPositions(in: code, at: 4)
        #expect(openCall?.open == 4 && openCall?.close == 8)

        let closeBracket = JavaEditorSupport.matchingDelimiterPositions(in: code, at: 18)
        #expect(closeBracket?.open == 15 && closeBracket?.close == 17)

        let insideString = JavaEditorSupport.matchingDelimiterPositions(in: code, at: 6)
        #expect(insideString == nil)
    }

    @Test("normalizeJavaFileName validates names and appends .java")
    func normalizeJavaFileName() {
        #expect(JavaSourceAnalysis.normalizeJavaFileName("Main") == "Main.java")
        #expect(JavaSourceAnalysis.normalizeJavaFileName("  Solution.java  ") == "Solution.java")
        #expect(JavaSourceAnalysis.normalizeJavaFileName("") == nil)
        #expect(JavaSourceAnalysis.normalizeJavaFileName("..") == nil)
        #expect(JavaSourceAnalysis.normalizeJavaFileName(".") == nil)
        #expect(JavaSourceAnalysis.normalizeJavaFileName("a/b.java") == nil)
        #expect(JavaSourceAnalysis.normalizeJavaFileName("a\\b.java") == nil)
    }
}
