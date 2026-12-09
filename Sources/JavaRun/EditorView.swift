import AppKit
import JavaComCore
import SwiftUI

struct EditorJumpRequest: Equatable {
    let line: Int
    let column: Int?
    let nonce: Int
}

struct NativeSourceEditor: NSViewRepresentable {
    static let inkColor = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
    static let selectionColor = NSColor(srgbRed: 0.941, green: 0.902, blue: 0.369, alpha: 0.55)

    let text: String
    let documentID: String
    let fontSize: CGFloat
    let jumpRequest: EditorJumpRequest?
    let onTextChange: (String) -> Void
    let onCursorPositionChange: (Int, Int) -> Void

    static func editorFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func gutterFont(size: CGFloat) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: max(9, size - 2), weight: .regular)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> EditorScrollView {
        let initialSize = NSSize(width: 520, height: 420)
        let scrollView = EditorScrollView(frame: NSRect(origin: .zero, size: initialSize))
        scrollView.appearance = NSAppearance(named: .aqua)
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .white
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = CodeTextView(frame: NSRect(origin: .zero, size: initialSize))
        textView.appearance = NSAppearance(named: .aqua)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: initialSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.editorFontSize = fontSize
        textView.font = Self.editorFont(size: fontSize)
        textView.textColor = Self.inkColor
        textView.insertionPointColor = .black
        textView.backgroundColor = .white
        textView.drawsBackground = true
        textView.applyDefaultTypingAttributes()
        textView.selectedTextAttributes = [
            .backgroundColor: Self.selectionColor,
            .foregroundColor: NSColor.black
        ]
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: initialSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.setAccessibilityLabel("Java source code editor")
        textView.setAccessibilityRole(.textArea)

        scrollView.documentView = textView

        let ruler = LineNumberRulerView(textView: textView, scrollView: scrollView)
        ruler.gutterFontSize = fontSize
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        context.coordinator.currentDocumentID = documentID
        context.coordinator.currentFontSize = fontSize
        textView.string = text
        textView.applyDefaultTypingAttributes()
        textView.applyJavaSyntaxHighlighting()
        ruler.refreshLayout()

        return scrollView
    }

    func updateNSView(_ scrollView: EditorScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? CodeTextView else { return }

        if abs(context.coordinator.currentFontSize - fontSize) > 0.1 {
            context.coordinator.currentFontSize = fontSize
            textView.editorFontSize = fontSize
            let newFont = Self.editorFont(size: fontSize)
            textView.font = newFont
            textView.textStorage?.font = newFont
            textView.applyDefaultTypingAttributes()
            textView.applyJavaSyntaxHighlighting()
            if let ruler = scrollView.verticalRulerView as? LineNumberRulerView {
                ruler.gutterFontSize = fontSize
                ruler.refreshLayout()
            }
        }

        if context.coordinator.currentDocumentID != documentID {
            context.coordinator.pendingHighlight?.cancel()
            context.coordinator.pendingHighlight = nil
            context.coordinator.currentDocumentID = documentID
            textView.string = text
            textView.textColor = Self.inkColor
            textView.insertionPointColor = .black
            textView.font = Self.editorFont(size: fontSize)
            textView.applyDefaultTypingAttributes()
            textView.undoManager?.removeAllActions()
            textView.applyJavaSyntaxHighlighting()
            textView.scrollToBeginningOfDocument(nil)
            (scrollView.verticalRulerView as? LineNumberRulerView)?.refreshLayout()
            context.coordinator.publishCursorPosition(for: textView)
        }

        if let jumpRequest, context.coordinator.lastJumpNonce != jumpRequest.nonce {
            context.coordinator.lastJumpNonce = jumpRequest.nonce
            let range = JavaEditorSupport.utf16Range(
                forLine: jumpRequest.line,
                column: jumpRequest.column,
                in: textView.string
            )
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            textView.showFindIndicator(for: range)
            textView.window?.makeFirstResponder(textView)
            context.coordinator.publishCursorPosition(for: textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeSourceEditor
        var currentDocumentID = ""
        var currentFontSize: CGFloat = 13
        var lastJumpNonce = -1
        var isUpdatingFromTextView = false
        var pendingHighlight: DispatchWorkItem?

        init(_ parent: NativeSourceEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? CodeTextView else { return }
            if !textView.hasMarkedText() {
                textView.applyDefaultTypingAttributes()
                pendingHighlight?.cancel()
                let length = textView.textStorage?.length ?? 0
                if length <= 20_000 {
                    pendingHighlight = nil
                    textView.applyJavaSyntaxHighlighting()
                } else {
                    let work = DispatchWorkItem { [weak textView] in
                        textView?.applyJavaSyntaxHighlighting()
                    }
                    pendingHighlight = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
                }
            }
            (textView.enclosingScrollView?.verticalRulerView as? LineNumberRulerView)?.refreshLayout()

            let updated = textView.string
            isUpdatingFromTextView = true
            parent.onTextChange(updated)
            isUpdatingFromTextView = false
            publishCursorPosition(for: textView)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? CodeTextView else { return }
            textView.highlightMatchingDelimiter()
            publishCursorPosition(for: textView)
        }

        func publishCursorPosition(for textView: NSTextView) {
            let loc = textView.selectedRange().location
            let pos = JavaSourceAnalysis.lineAndColumn(atUTF16Offset: loc, in: textView.string)
            DispatchQueue.main.async { [weak self] in
                self?.parent.onCursorPositionChange(pos.line, pos.column)
            }
        }
    }
}

final class EditorScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        let targetWidth = max(contentSize.width, 120)
        let targetHeight = max(contentSize.height, 120)

        if abs(textView.minSize.height - targetHeight) > 0.5 || textView.minSize.width != 0 {
            textView.minSize = NSSize(width: 0, height: targetHeight)
        }
        if abs(textView.frame.width - targetWidth) > 0.5 {
            textView.setFrameSize(NSSize(width: targetWidth, height: max(targetHeight, textView.frame.height)))
        }
        if let container = textView.textContainer,
           container.widthTracksTextView,
           abs(container.containerSize.width - targetWidth) > 0.5 {
            container.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
        }
    }
}

final class CodeTextView: NSTextView {
    var editorFontSize: CGFloat = 13

    func applyDefaultTypingAttributes() {
        typingAttributes = [
            .font: NativeSourceEditor.editorFont(size: editorFontSize),
            .foregroundColor: NativeSourceEditor.inkColor
        ]
    }

    override func didChangeText() {
        super.didChangeText()
        applyDefaultTypingAttributes()
    }

    @objc func toggleLineComment(_ sender: Any?) {
        let edit = JavaEditorSupport.toggleLineComments(in: string, selection: selectedRange())
        _ = replace(range: edit.replaceRange, with: edit.replacement, newSelection: edit.newSelection)
    }

    @objc func indentSelection(_ sender: Any?) {
        let edit = JavaEditorSupport.indentLines(in: string, selection: selectedRange())
        _ = replace(range: edit.replaceRange, with: edit.replacement, newSelection: edit.newSelection)
    }

    @objc func outdentSelection(_ sender: Any?) {
        guard let edit = JavaEditorSupport.outdentLines(in: string, selection: selectedRange()) else { return }
        _ = replace(range: edit.replaceRange, with: edit.replacement, newSelection: edit.newSelection)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let raw: String
        if let s = string as? String {
            raw = s
        } else if let attr = string as? NSAttributedString {
            raw = attr.string
        } else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }

        if !hasMarkedText(),
           raw.count == 1,
           let ch = raw.first,
           handleTypedCharacter(ch, replacementRange: replacementRange) {
            return
        }

        super.insertText(string, replacementRange: replacementRange)
    }

    override func deleteBackward(_ sender: Any?) {
        if !hasMarkedText(), handleSmartBackspace() {
            return
        }
        super.deleteBackward(sender)
    }

    override func insertTab(_ sender: Any?) {
        let nsString = string as NSString
        let sel = selectedRange()

        if sel.length > 0 {
            let selectedText = nsString.substring(with: sel)
            if selectedText.contains("\n") {
                indentSelection(sender)
                return
            }
        }

        let lineRange = nsString.lineRange(for: NSRange(location: sel.location, length: 0))
        let prefixLength = max(0, sel.location - lineRange.location)
        let lineBeforeCursor = nsString.substring(with: NSRange(location: lineRange.location, length: prefixLength))
        let col = JavaEditorSupport.visualColumn(of: lineBeforeCursor)
        let spacesNeeded = 4 - (col % 4)
        let spaces = String(repeating: " ", count: spacesNeeded)
        let newSel = NSRange(location: sel.location + spacesNeeded, length: 0)
        _ = replace(range: sel, with: spaces, newSelection: newSel)
    }

    override func insertBacktab(_ sender: Any?) {
        outdentSelection(sender)
    }

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        let edit = JavaEditorSupport.newlineEdit(in: string, selection: sel)
        _ = replace(range: edit.replaceRange, with: edit.replacement, newSelection: edit.newSelection)
    }

    private func handleTypedCharacter(_ ch: Character, replacementRange: NSRange) -> Bool {
        let sel = selectedRange()
        if replacementRange.location != NSNotFound && replacementRange != sel {
            return false
        }

        let nsString = string as NSString

        // Wrap selection with matching pair
        if sel.length > 0, let close = JavaEditorSupport.autoClosePairs[ch] {
            let inner = nsString.substring(with: sel)
            let wrapped = "\(ch)\(inner)\(close)"
            let newSel = NSRange(location: sel.location + 1, length: sel.length)
            return replace(range: sel, with: wrapped, newSelection: newSel)
        }

        guard sel.length == 0 else { return false }

        let context = JavaEditorSupport.lexicalContext(in: string, at: sel.location)
        let nextChar = JavaEditorSupport.character(in: nsString, at: sel.location)

        if ch == "}" || ch == ")" || ch == "]" {
            if ch == "}" {
                let lineRange = nsString.lineRange(for: NSRange(location: sel.location, length: 0))
                let prefixLen = max(0, sel.location - lineRange.location)
                let lineBeforeCursor = nsString.substring(with: NSRange(location: lineRange.location, length: prefixLen))

                if lineBeforeCursor.allSatisfy({ $0 == " " || $0 == "\t" }) && context.state == .code {
                    let targetIndent = JavaEditorSupport.matchingOpenBraceIndent(in: string, before: lineRange.location)
                        ?? JavaEditorSupport.dedentedIndent(lineBeforeCursor)

                    if nextChar == "}", JavaEditorSupport.delimiterBalance(in: string, open: 123, close: 125) <= 0 {
                        setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                        applyDefaultTypingAttributes()
                        return true
                    }

                    if targetIndent != lineBeforeCursor {
                        let replaceRange = NSRange(location: lineRange.location, length: prefixLen)
                        let replacement = targetIndent + "}"
                        let newSel = NSRange(location: lineRange.location + (replacement as NSString).length, length: 0)
                        return replace(range: replaceRange, with: replacement, newSelection: newSel)
                    }
                }
            }

            if context.state == .code, nextChar == ch,
               let pair = JavaEditorSupport.closingToOpenUTF16[ch],
               JavaEditorSupport.delimiterBalance(in: string, open: pair.open, close: pair.close) <= 0 {
                setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                applyDefaultTypingAttributes()
                return true
            }
            return false
        }

        if ch == "\"" || ch == "'" {
            let inMatchingQuote = (ch == "\"" && context.state == .string) || (ch == "'" && context.state == .char)
            if inMatchingQuote {
                if !context.isEscapedAtCursor && nextChar == ch {
                    setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                    applyDefaultTypingAttributes()
                    return true
                }
                return false
            }

            if context.state == .code {
                if ch == "\"" {
                    let lineRange = nsString.lineRange(for: NSRange(location: sel.location, length: 0))
                    let prefixLen = max(0, sel.location - lineRange.location)
                    let lineBeforeCursor = nsString.substring(with: NSRange(location: lineRange.location, length: prefixLen))
                    if lineBeforeCursor.hasSuffix("\"\"") {
                        return false
                    }
                }
                if JavaEditorSupport.shouldAutoClose(nextChar: nextChar) {
                    let pair = "\(ch)\(ch)"
                    return replace(range: sel, with: pair, newSelection: NSRange(location: sel.location + 1, length: 0))
                }
            }
            return false
        }

        if ch == "{" || ch == "(" || ch == "[" {
            if context.state == .code, JavaEditorSupport.shouldAutoClose(nextChar: nextChar),
               let close = JavaEditorSupport.autoClosePairs[ch] {
                let pair = "\(ch)\(close)"
                return replace(range: sel, with: pair, newSelection: NSRange(location: sel.location + 1, length: 0))
            }
            return false
        }

        return false
    }

    private func handleSmartBackspace() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0, sel.location > 0 else { return false }
        let nsString = string as NSString

        if let prev = JavaEditorSupport.character(in: nsString, at: sel.location - 1),
           let next = JavaEditorSupport.character(in: nsString, at: sel.location),
           JavaEditorSupport.autoClosePairs[prev] == next {
            let pairRange = NSRange(location: sel.location - 1, length: 2)
            return replace(range: pairRange, with: "", newSelection: NSRange(location: sel.location - 1, length: 0))
        }

        let lineRange = nsString.lineRange(for: NSRange(location: sel.location, length: 0))
        let prefixLen = sel.location - lineRange.location
        if prefixLen > 1 {
            let lineBeforeCursor = nsString.substring(with: NSRange(location: lineRange.location, length: prefixLen))
            if lineBeforeCursor.allSatisfy({ $0 == " " }) {
                let remainder = prefixLen % 4
                let deleteCount = remainder == 0 ? 4 : remainder
                if deleteCount > 1 {
                    let deleteRange = NSRange(location: sel.location - deleteCount, length: deleteCount)
                    return replace(range: deleteRange, with: "", newSelection: NSRange(location: sel.location - deleteCount, length: 0))
                }
            }
        }

        return false
    }

    private func replace(range: NSRange, with replacement: String, newSelection: NSRange) -> Bool {
        guard shouldChangeText(in: range, replacementString: replacement) else { return false }
        replaceCharacters(in: range, with: replacement)
        setSelectedRange(newSelection)
        didChangeText()
        return true
    }

    func applyJavaSyntaxHighlighting() {
        guard let layoutManager, let textStorage else { return }
        let length = textStorage.length
        let fullRange = NSRange(location: 0, length: length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)
        guard length > 0 else { return }

        let tokens = JavaTokenizer.tokenize(textStorage.string)
        for token in tokens {
            guard token.range.location + token.range.length <= length else { continue }
            layoutManager.addTemporaryAttribute(.foregroundColor, value: JavaHighlighterTheme.color(for: token.kind), forCharacterRange: token.range)
        }
        highlightMatchingDelimiter()
    }

    func highlightMatchingDelimiter() {
        guard let layoutManager, let textStorage else { return }
        let length = textStorage.length
        let fullRange = NSRange(location: 0, length: length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)

        let sel = selectedRange()
        guard sel.length == 0, length > 0, length <= 50_000 else { return }
        guard let pair = JavaEditorSupport.matchingDelimiterPositions(in: textStorage.string, at: sel.location) else { return }

        let matchBG = NSColor(srgbRed: 0.941, green: 0.902, blue: 0.369, alpha: 0.42)
        for pos in [pair.open, pair.close] where pos >= 0 && pos < length {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: matchBG, forCharacterRange: NSRange(location: pos, length: 1))
        }
    }
}

private enum JavaHighlighterTheme {
    static let keywordColor = NSColor(srgbRed: 0.114, green: 0.306, blue: 0.847, alpha: 1.0)
    static let typeColor = NSColor(srgbRed: 0.486, green: 0.227, blue: 0.929, alpha: 1.0)
    static let stringColor = NSColor(srgbRed: 0.082, green: 0.502, blue: 0.239, alpha: 1.0)
    static let commentColor = NSColor(srgbRed: 0.420, green: 0.447, blue: 0.502, alpha: 1.0)
    static let numberColor = NSColor(srgbRed: 0.761, green: 0.255, blue: 0.047, alpha: 1.0)

    static func color(for kind: JavaTokenKind) -> NSColor {
        switch kind {
        case .keyword: return keywordColor
        case .type: return typeColor
        case .string: return stringColor
        case .comment: return commentColor
        case .number: return numberColor
        }
    }
}

final class LineNumberRulerView: NSRulerView {
    var gutterFontSize: CGFloat = 13
    private weak var textView: NSTextView?
    private var observers: [NSObjectProtocol] = []

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 38
        self.appearance = NSAppearance(named: .aqua)

        textView.postsFrameChangedNotifications = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSText.didChangeNotification, object: textView, queue: .main) { [weak self] _ in
            self?.refreshLayout()
        })
        observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            self?.needsDisplay = true
        })
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.needsDisplay = true
        })
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func refreshLayout() {
        guard let textView else { return }
        let lineCount = JavaSourceAnalysis.countLines(in: textView.string)
        let digits = max(2, String(lineCount).count)
        let desiredThickness = CGFloat(digits * 8 + 20)
        if abs(ruleThickness - desiredThickness) > 0.5 {
            ruleThickness = desiredThickness
        }
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor(srgbRed: 0.985, green: 0.980, blue: 0.965, alpha: 1.0).setFill()
        bounds.fill()

        NSColor(srgbRed: 0.90, green: 0.89, blue: 0.86, alpha: 1.0).setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let scrollView else { return }

        let nsString = textView.string as NSString
        let visibleRect = scrollView.documentVisibleRect
        let containerVisibleRect = visibleRect.offsetBy(
            dx: -textView.textContainerOrigin.x,
            dy: -textView.textContainerOrigin.y
        )

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NativeSourceEditor.gutterFont(size: gutterFontSize),
            .foregroundColor: NSColor(srgbRed: 0.50, green: 0.49, blue: 0.46, alpha: 1.0)
        ]

        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerVisibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        var lineNumber = 1
        let startLocation = nsString.length > 0
            ? nsString.lineRange(for: NSRange(location: min(charRange.location, nsString.length), length: 0)).location
            : 0

        if startLocation > 0 {
            var searchLoc = 0
            while searchLoc < startLocation {
                let found = nsString.range(of: "\n", options: [], range: NSRange(location: searchLoc, length: startLocation - searchLoc))
                if found.location == NSNotFound { break }
                lineNumber += 1
                searchLoc = found.upperBound
            }
        }

        var index = startLocation
        while index < nsString.length {
            let lineRange = nsString.lineRange(for: NSRange(location: index, length: 0))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
            var fragmentRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil, withoutAdditionalLayout: true)
            fragmentRect.origin.y += textView.textContainerOrigin.y

            let rulerRect = convert(fragmentRect, from: textView)
            drawLineNumber(lineNumber, in: rulerRect, attributes: attrs)

            lineNumber += 1
            let nextIndex = lineRange.upperBound
            if nextIndex <= index { break }
            index = nextIndex
            if rulerRect.minY > bounds.maxY { break }
        }

        let extraRect = layoutManager.extraLineFragmentRect
        if extraRect.height > 0 {
            var adjusted = extraRect
            adjusted.origin.y += textView.textContainerOrigin.y
            let rulerRect = convert(adjusted, from: textView)
            if rulerRect.maxY >= bounds.minY && rulerRect.minY <= bounds.maxY {
                drawLineNumber(lineNumber, in: rulerRect, attributes: attrs)
            }
        }
    }

    private func drawLineNumber(_ number: Int, in rulerRect: NSRect, attributes: [NSAttributedString.Key: Any]) {
        let label = "\(number)" as NSString
        let size = label.size(withAttributes: attributes)
        let x = bounds.width - 10 - size.width
        let y = rulerRect.origin.y + (rulerRect.height - size.height) / 2.0
        label.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
    }
}
