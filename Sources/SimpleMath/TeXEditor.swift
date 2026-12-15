import AppKit
import SwiftUI

/// A plain-text TeX editor: syntax colouring, line numbers, error highlight, bracket pairing and matching,
/// and command completion.
///
/// It deliberately uses TextKit 1. On macOS 27 a TextKit 2 NSTextView that SwiftUI tears down (switching tabs,
/// closing a window) can crash while its viewport element views are deallocated (EXC_BAD_ACCESS in
/// -[_NSTextViewportElementView dealloc]). TextKit 1 has no viewport views and is plenty fast for formulas.
struct TeXEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 15
    var errorLine: Int? = nil
    /// A token (usually a control sequence) to underline on the error line.
    var errorToken: String? = nil
    var showsLineNumbers = true
    /// Extra completions, e.g. the user's own macros.
    var extraCompletions: [CompletionItem] = []
    /// Draw no background (for use on a material).
    var transparent = false
    /// When set, Return calls this instead of inserting a newline (⇧Return still inserts one).
    /// The flag is true for ⌘Return.
    var onSubmit: ((Bool) -> Void)? = nil
    /// When set, Esc calls this.
    var onCancel: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = !transparent
        scroll.backgroundColor = .textBackgroundColor
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true

        let tv = TeXTextView(usingTextLayoutManager: false)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 4

        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 6, height: 10)
        tv.insertionPointColor = .controlAccentColor
        tv.typingAttributes = Coordinator.baseAttributes(fontSize)
        tv.string = text
        tv.delegate = context.coordinator
        tv.onResignFirstResponder = { [weak coordinator = context.coordinator] in coordinator?.hideCompletion() }
        tv.onCommandReturn = { [weak coordinator = context.coordinator] in coordinator?.parent.onSubmit?(true) }

        scroll.documentView = tv
        if showsLineNumbers {
            let ruler = LineNumberRuler(textView: tv)
            scroll.verticalRulerView = ruler
            scroll.hasVerticalRuler = true
            scroll.rulersVisible = true
            context.coordinator.ruler = ruler
        }
        context.coordinator.textView = tv
        context.coordinator.highlight()
        context.coordinator.observeScrolling(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let tv = c.textView else { return }
        if tv.string != text {
            let selection = tv.selectedRanges
            tv.string = text
            let length = (text as NSString).length
            tv.selectedRanges = selection.map { NSValue(range: NSIntersectionRange($0.rangeValue, NSRange(location: 0, length: length))) }
            c.highlight()
        } else if c.shownError != ErrorMark(line: errorLine, token: errorToken) {
            c.refreshMarks()
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.hideCompletion()
        coordinator.textView?.delegate = nil
        NotificationCenter.default.removeObserver(coordinator)
    }

    struct ErrorMark: Equatable { var line: Int?; var token: String? }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TeXEditor
        weak var textView: TeXTextView?
        weak var ruler: LineNumberRuler?
        var shownError = ErrorMark()
        private let completion = CompletionPanel()
        private var completionRange: NSRange?

        init(_ parent: TeXEditor) {
            self.parent = parent
            super.init()
            completion.state.onAccept = { [weak self] item in self?.accept(item) }
        }

        static func baseAttributes(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            return [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular),
                    .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        }

        private static let rules: [(NSRegularExpression, NSColor)] = [
            (try! NSRegularExpression(pattern: #"\\[A-Za-z@]+\*?|\\[^A-Za-z\s]"#), .systemBlue),
            (try! NSRegularExpression(pattern: #"\\(begin|end)\{[^}]*\}"#), .systemPurple),
            (try! NSRegularExpression(pattern: #"[{}\[\]]"#), .systemOrange),
            (try! NSRegularExpression(pattern: #"[&^_$]|\\\\"#), .systemPink),
            (try! NSRegularExpression(pattern: #"(?<![\\A-Za-z])[0-9]+(\.[0-9]+)?"#), .systemTeal),
            (try! NSRegularExpression(pattern: #"(?<!\\)%.*$"#, options: .anchorsMatchLines), .secondaryLabelColor),
        ]

        func observeScrolling(_ scroll: NSScrollView) {
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        }

        @objc private func boundsChanged() {
            ruler?.needsDisplay = true
            hideCompletion()
        }

        // MARK: Text changes

        func textDidChange(_ note: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
            highlight()
            updateCompletion()
        }

        func textViewDidChangeSelection(_ note: Notification) {
            refreshMarks()
            if completion.isVisible { updateCompletion() }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard completion.isVisible else {
                if selector == #selector(NSResponder.insertNewline(_:)), let submit = parent.onSubmit,
                   NSApp.currentEvent?.modifierFlags.contains(.shift) != true {
                    submit(NSApp.currentEvent?.modifierFlags.contains(.command) == true)
                    return true
                }
                if selector == #selector(NSResponder.cancelOperation(_:)), let cancel = parent.onCancel {
                    cancel()
                    return true
                }
                return false
            }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): completion.move(-1); return true
            case #selector(NSResponder.moveDown(_:)): completion.move(1); return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                if let item = completion.current { accept(item) }
                return true
            case #selector(NSResponder.cancelOperation(_:)): hideCompletion(); return true
            case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)): hideCompletion(); return false
            default: return false
            }
        }

        func highlight() {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes(Self.baseAttributes(parent.fontSize), range: full)
            for (regex, color) in Self.rules {
                regex.enumerateMatches(in: storage.string, range: full) { match, _, _ in
                    if let r = match?.range { storage.addAttribute(.foregroundColor, value: color, range: r) }
                }
            }
            storage.endEditing()
            refreshMarks()
        }

        // MARK: Temporary marks: error line, error squiggle, matching bracket

        func refreshMarks() {
            shownError = ErrorMark(line: parent.errorLine, token: parent.errorToken)
            ruler?.errorLine = parent.errorLine
            ruler?.needsDisplay = true
            guard let tv = textView, let lm = tv.layoutManager else { return }
            let text = tv.string as NSString
            let full = NSRange(location: 0, length: text.length)
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
            lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
            lm.removeTemporaryAttribute(.underlineColor, forCharacterRange: full)

            if let line = parent.errorLine, let range = Self.range(ofLine: line, in: text) {
                lm.addTemporaryAttribute(.backgroundColor, value: NSColor.systemRed.withAlphaComponent(0.10), forCharacterRange: range)
                var squiggle = range
                if let token = parent.errorToken {
                    let r = text.range(of: token, options: .backwards, range: range)
                    if r.location != NSNotFound { squiggle = r }
                } else {
                    // Underline the line's text, not its trailing newline.
                    let trimmed = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                    let r = text.range(of: trimmed, options: [], range: range)
                    if r.location != NSNotFound, r.length > 0 { squiggle = r }
                }
                lm.addTemporaryAttributes([
                    .underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue,
                    .underlineColor: NSColor.systemRed,
                ], forCharacterRange: squiggle)
            }

            if let (a, b) = matchingBrackets(in: text, at: tv.selectedRange()) {
                let color = NSColor.systemYellow.withAlphaComponent(0.45)
                lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: NSRange(location: a, length: 1))
                lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: NSRange(location: b, length: 1))
            }
        }

        /// The bracket next to the caret and its partner (ignores escaped \{ \}).
        private func matchingBrackets(in text: NSString, at selection: NSRange) -> (Int, Int)? {
            guard selection.length == 0 else { return nil }
            let pairs: [unichar: unichar] = [0x7B: 0x7D, 0x28: 0x29, 0x5B: 0x5D] // { ( [
            let closers = Dictionary(uniqueKeysWithValues: pairs.map { ($1, $0) })
            func escaped(_ i: Int) -> Bool { i > 0 && text.character(at: i - 1) == 0x5C }

            for i in [selection.location - 1, selection.location] where i >= 0 && i < text.length {
                let c = text.character(at: i)
                if escaped(i) { continue }
                if let close = pairs[c] {
                    var depth = 0
                    var j = i
                    while j < min(text.length, i + 20_000) {
                        let d = text.character(at: j)
                        if !escaped(j) { if d == c { depth += 1 } else if d == close { depth -= 1; if depth == 0 { return (i, j) } } }
                        j += 1
                    }
                } else if let open = closers[c] {
                    var depth = 0
                    var j = i
                    while j >= max(0, i - 20_000) {
                        let d = text.character(at: j)
                        if !escaped(j) { if d == c { depth += 1 } else if d == open { depth -= 1; if depth == 0 { return (j, i) } } }
                        j -= 1
                    }
                }
            }
            return nil
        }

        static func range(ofLine line: Int, in text: NSString) -> NSRange? {
            var current = 1, index = 0
            while current < line {
                let r = text.range(of: "\n", options: [], range: NSRange(location: index, length: text.length - index))
                guard r.location != NSNotFound else { return nil }
                index = r.location + 1
                current += 1
            }
            return text.lineRange(for: NSRange(location: index, length: 0))
        }

        // MARK: Completion

        /// The "\command" being typed at the caret, if any.
        private func commandRange(in tv: NSTextView) -> NSRange? {
            let sel = tv.selectedRange()
            guard sel.length == 0 else { return nil }
            let text = tv.string as NSString
            var start = sel.location
            while start > 0, let scalar = UnicodeScalar(text.character(at: start - 1)),
                  CharacterSet.letters.contains(scalar), scalar.isASCII {
                start -= 1
            }
            guard start > 0, text.character(at: start - 1) == 0x5C else { return nil } // backslash
            // An escaped backslash (\\) is a line break, not a command.
            if start > 1, text.character(at: start - 2) == 0x5C { return nil }
            var end = sel.location
            while end < text.length, let scalar = UnicodeScalar(text.character(at: end)),
                  CharacterSet.letters.contains(scalar), scalar.isASCII {
                end += 1
            }
            return NSRange(location: start - 1, length: end - start + 1)
        }

        func updateCompletion() {
            guard let tv = textView, let window = tv.window, tv.window?.firstResponder === tv,
                  let range = commandRange(in: tv) else { hideCompletion(); return }
            let typed = (tv.string as NSString).substring(with: NSRange(location: range.location + 1,
                                                                        length: tv.selectedRange().location - range.location - 1))
            guard !typed.isEmpty else { hideCompletion(); return }
            let items = CompletionCatalog.matches(typed, in: parent.extraCompletions + CompletionCatalog.builtIn)
            // Nothing to offer, or the word is already a complete command (so Return keeps its normal meaning;
            // typing more letters brings the list back).
            guard !items.isEmpty, !(items[0].command == "\\" + typed && items[0].snippet == items[0].command) else {
                hideCompletion(); return
            }
            completionRange = range
            let caret = tv.firstRect(forCharacterRange: NSRange(location: range.location, length: 0), actualRange: nil)
            completion.show(items: items, below: caret, in: window)
        }

        func hideCompletion() {
            completionRange = nil
            completion.hide()
        }

        private func accept(_ item: CompletionItem) {
            guard let tv = textView, let range = completionRange ?? commandRange(in: tv) else { hideCompletion(); return }
            hideCompletion()
            var snippet = item.snippet
            let cursor = (snippet as NSString).range(of: "$0")
            if cursor.location != NSNotFound { snippet = (snippet as NSString).replacingCharacters(in: cursor, with: "") }
            tv.insertText(snippet, replacementRange: range)
            let offset = cursor.location != NSNotFound ? cursor.location : (snippet as NSString).length
            tv.setSelectedRange(NSRange(location: range.location + offset, length: 0))
        }
    }
}

/// NSTextView with LaTeX-aware typing: auto-closed brackets, \left…\right and \begin…\end pairs.
final class TeXTextView: NSTextView {
    var onResignFirstResponder: (() -> Void)?
    var onCommandReturn: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 36, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           window?.firstResponder === self, let action = onCommandReturn {
            action()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    private static let pairs: [Character: Character] = ["{": "}", "(": ")", "[": "]"]

    override func resignFirstResponder() -> Bool {
        onResignFirstResponder?()
        return super.resignFirstResponder()
    }

    override func insertText(_ insert: Any, replacementRange: NSRange) {
        let typed = (insert as? String) ?? (insert as? NSAttributedString)?.string ?? ""
        // Only single typed characters (not pastes, completions or programmatic replacements).
        guard typed.count == 1, replacementRange.location == NSNotFound, let ch = typed.first else {
            super.insertText(insert, replacementRange: replacementRange)
            return
        }
        let text = string as NSString
        let sel = selectedRange()
        let before = text.substring(to: sel.location)
        let next: Character? = NSMaxRange(sel) < text.length ? UnicodeScalar(text.character(at: NSMaxRange(sel))).map(Character.init) : nil

        // Typing a closer in front of the same closer just steps over it.
        if Self.pairs.values.contains(ch), sel.length == 0, next == ch {
            setSelectedRange(NSRange(location: sel.location + 1, length: 0))
            if ch == "}" { expandEnvironment() }
            return
        }

        if let close = Self.pairs[ch] {
            let escaped = before.hasSuffix("\\") && !before.hasSuffix("\\\\")
            // \left( → \left( | \right)   and   \left\{ → \left\{ | \right\}
            if before.hasSuffix("\\left") || (escaped && before.hasSuffix("\\left\\")) {
                let right = escaped ? "\\right\\\(close)" : "\\right\(close)"
                insertPair(open: "\(ch) ", close: " \(right)", selection: sel)
                return
            }
            if escaped {
                // \{ → \{|\}
                insertPair(open: String(ch), close: "\\\(close)", selection: sel)
                return
            }
            if sel.length > 0 {
                // Wrap the selection.
                let inner = text.substring(with: sel)
                super.insertText("\(ch)\(inner)\(close)", replacementRange: sel)
                setSelectedRange(NSRange(location: sel.location + 1, length: (inner as NSString).length))
                return
            }
            if let next, next.isLetter || next.isNumber || next == "\\" {
                super.insertText(insert, replacementRange: replacementRange)
                return
            }
            insertPair(open: String(ch), close: String(close), selection: sel)
            return
        }

        super.insertText(insert, replacementRange: replacementRange)
        if ch == "}" { expandEnvironment() }
    }

    private func insertPair(open: String, close: String, selection: NSRange) {
        super.insertText(open + close, replacementRange: selection)
        setSelectedRange(NSRange(location: selection.location + (open as NSString).length, length: 0))
    }

    /// After typing the closing brace of \begin{name}, add a matching \end{name} unless one follows already.
    private func expandEnvironment() {
        let text = string as NSString
        let caret = selectedRange().location
        let before = text.substring(to: caret)
        guard let r = before.range(of: #"\\begin\{([A-Za-z]+\*?)\}$"#, options: .regularExpression) else { return }
        let name = String(before[r].dropFirst("\\begin{".count).dropLast())
        let after = text.substring(from: caret)
        if after.contains("\\end{\(name)}") { return }
        let lineStart = text.lineRange(for: NSRange(location: caret, length: 0)).location
        let indent = String(text.substring(with: NSRange(location: lineStart, length: caret - lineStart)).prefix { $0 == " " || $0 == "\t" })
        super.insertText("\n\(indent)  \n\(indent)\\end{\(name)}", replacementRange: NSRange(location: caret, length: 0))
        setSelectedRange(NSRange(location: caret + 1 + (indent as NSString).length + 2, length: 0))
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        let text = string as NSString
        if sel.length == 0, sel.location > 0, sel.location < text.length,
           let open = UnicodeScalar(text.character(at: sel.location - 1)).map(Character.init),
           let close = Self.pairs[open],
           UnicodeScalar(text.character(at: sel.location)).map(Character.init) == close {
            // Deleting the opener of an empty pair deletes both.
            super.insertText("", replacementRange: NSRange(location: sel.location - 1, length: 2))
            return
        }
        super.deleteBackward(sender)
    }
}

/// Line-number gutter for a TextKit 1 NSTextView.
final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?
    var errorLine: Int?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 34
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }

        let text = tv.string as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]
        let error: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold),
                                                    .foregroundColor: NSColor.systemRed]
        let originY = convert(NSPoint.zero, from: tv).y + tv.textContainerInset.height

        func draw(_ number: Int, lineRect: NSRect) {
            let label = "\(number)" as NSString
            let attrs = number == errorLine ? error : normal
            let size = label.size(withAttributes: attrs)
            let baselineOffset = (lineRect.height - size.height) / 2 - 1
            label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: originY + lineRect.minY + max(0, baselineOffset)),
                       withAttributes: attrs)
        }

        let visible = tv.visibleRect
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        var number = 1
        if chars.location > 0 {
            let prefix = text.substring(to: chars.location)
            number += prefix.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        }

        var index = chars.location
        while index < NSMaxRange(chars) {
            let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
            let glyph = lm.glyphIndexForCharacter(at: lineRange.location)
            let rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
            draw(number, lineRect: rect)
            number += 1
            index = NSMaxRange(lineRange)
        }
        if text.length == 0 || text.hasSuffix("\n") {
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 { draw(number, lineRect: extra) }
            else if text.length == 0 { draw(1, lineRect: NSRect(x: 0, y: 0, width: 0, height: 18)) }
        }
    }
}
