import AppKit
import SwiftUI

struct ConsoleTextView: NSViewRepresentable {
    static let consoleBG = NSColor(srgbRed: 0.016, green: 0.098, blue: 0.114, alpha: 1.0)
    static let consoleFG = NSColor(srgbRed: 0.91, green: 0.94, blue: 0.93, alpha: 1.0)
    static let selectionBG = NSColor(srgbRed: 0.494, green: 0.878, blue: 0.765, alpha: 0.28)

    let text: String
    let generation: Int
    let isRunning: Bool
    let fontSize: CGFloat

    static func textAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: consoleFG
        ]
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Self.consoleBG
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = true
        textView.backgroundColor = Self.consoleBG
        textView.textColor = Self.consoleFG
        textView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.selectedTextAttributes = [
            .backgroundColor: Self.selectionBG,
            .foregroundColor: NSColor.white
        ]
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 340, height: CGFloat.greatestFiniteMagnitude)
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.setAccessibilityLabel("Program output console")
        textView.setAccessibilityRole(.textArea)

        scrollView.documentView = textView

        applyFullReplace(text, to: textView, coordinator: context.coordinator, scrollToEnd: isRunning)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        let fontChanged = abs(coordinator.renderedFontSize - fontSize) > 0.1
        if !fontChanged, coordinator.renderedGeneration == generation, coordinator.lastText == text {
            return
        }

        if fontChanged {
            textView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            applyFullReplace(text, to: textView, coordinator: coordinator, scrollToEnd: isRunning)
            return
        }

        let targetUTF16Length = (text as NSString).length

        if coordinator.renderedGeneration != generation || targetUTF16Length < coordinator.renderedUTF16Length {
            applyFullReplace(text, to: textView, coordinator: coordinator, scrollToEnd: isRunning)
            return
        }

        if targetUTF16Length > coordinator.renderedUTF16Length, let textStorage = textView.textStorage {
            let docHeight = textView.bounds.height
            let visibleMaxY = scrollView.documentVisibleRect.maxY
            let wasNearBottom = docHeight <= scrollView.contentSize.height + 12 || visibleMaxY >= docHeight - 40

            let delta = (text as NSString).substring(from: coordinator.renderedUTF16Length)
            textStorage.beginEditing()
            textStorage.append(NSAttributedString(string: delta, attributes: Self.textAttributes(fontSize: fontSize)))
            textStorage.endEditing()
            coordinator.renderedUTF16Length = textStorage.length
            coordinator.lastText = text

            if wasNearBottom {
                textView.scrollRangeToVisible(NSRange(location: textStorage.length, length: 0))
            }
        }
    }

    private func applyFullReplace(
        _ value: String,
        to textView: NSTextView,
        coordinator: Coordinator,
        scrollToEnd: Bool
    ) {
        guard let textStorage = textView.textStorage else { return }
        textStorage.beginEditing()
        textStorage.setAttributedString(NSAttributedString(string: value, attributes: Self.textAttributes(fontSize: fontSize)))
        textStorage.endEditing()
        coordinator.renderedGeneration = generation
        coordinator.renderedUTF16Length = textStorage.length
        coordinator.renderedFontSize = fontSize
        coordinator.lastText = value
        if scrollToEnd {
            textView.scrollRangeToVisible(NSRange(location: textStorage.length, length: 0))
        } else {
            textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    final class Coordinator {
        var renderedGeneration = -1
        var renderedUTF16Length = 0
        var renderedFontSize: CGFloat = 12
        var lastText = ""
    }
}

struct StdinTextView: NSViewRepresentable {
    static let inputFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    static let inputBG = NSColor(srgbRed: 0.055, green: 0.145, blue: 0.165, alpha: 1.0)
    static let inputFG = NSColor(srgbRed: 0.93, green: 0.96, blue: 0.95, alpha: 1.0)
    static let placeholderFG = NSColor(srgbRed: 0.56, green: 0.65, blue: 0.64, alpha: 1.0)

    @Binding var text: String
    let placeholder: String
    let accessibilityLabel: String
    let submitOnReturn: Bool
    var onSubmit: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Self.inputBG
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = StdinInputNSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = true
        textView.backgroundColor = Self.inputBG
        textView.textColor = Self.inputFG
        textView.insertionPointColor = Self.inputFG
        textView.font = Self.inputFont
        textView.typingAttributes = [
            .font: Self.inputFont,
            .foregroundColor: Self.inputFG
        ]
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.placeholderText = placeholder
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.setAccessibilityRole(.textArea)
        textView.onReturnSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.handleReturnSubmit()
        }
        textView.shouldSubmitOnReturn = submitOnReturn

        textView.string = text
        context.coordinator.lastSyncedText = text
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? StdinInputNSTextView else { return }
        textView.shouldSubmitOnReturn = submitOnReturn
        textView.placeholderText = placeholder
        textView.setAccessibilityLabel(accessibilityLabel)

        if !context.coordinator.isUpdatingFromTextView,
           !textView.hasMarkedText(),
           context.coordinator.lastSyncedText != text {
            context.coordinator.lastSyncedText = text
            textView.string = text
            textView.typingAttributes = [
                .font: Self.inputFont,
                .foregroundColor: Self.inputFG
            ]
            textView.needsDisplay = true
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: StdinTextView
        var isUpdatingFromTextView = false
        var lastSyncedText = ""

        init(_ parent: StdinTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let updated = textView.string
            lastSyncedText = updated
            isUpdatingFromTextView = true
            parent.text = updated
            isUpdatingFromTextView = false
            textView.needsDisplay = true
        }

        func handleReturnSubmit() {
            parent.onSubmit?()
        }
    }
}

private final class StdinInputNSTextView: NSTextView {
    var placeholderText = ""
    var shouldSubmitOnReturn = false
    var onReturnSubmit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn && !hasMarkedText() {
            let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
            if flags == .command {
                onReturnSubmit?()
                return
            }
            if shouldSubmitOnReturn && flags.isEmpty {
                onReturnSubmit?()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: StdinTextView.inputFont,
                .foregroundColor: StdinTextView.placeholderFG
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + padding,
                y: inset.height,
                width: max(0, bounds.width - (inset.width + padding) * 2),
                height: max(0, bounds.height - inset.height * 2)
            )
            (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
        }
    }
}
