import AppKit

/// Debug-only scripted run of the real app: SIMPLEMATH_SELFTEST=<output dir> .build/debug/SimpleMath
/// Drives the library, typing (completion, bracket pairing, environments), rendering, errors, the style popover,
/// zoom modes, every settings tab (creating and destroying text editors many times, which used to crash) and
/// external edits to settings.json, and writes window snapshots as PNGs.
/// Use SIMPLEMATH_CONFIG_DIR to keep it away from the real configuration.
@MainActor
enum SelfTest {
    static var openSettings: (() -> Void)?

    static func startIfRequested(_ model: AppModel) {
        #if DEBUG
        guard let dir = ProcessInfo.processInfo.environment["SIMPLEMATH_SELFTEST"], !started else { return }
        started = true
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { await run(model, out) }
        #endif
    }

    #if DEBUG
    private static var started = false
    private static var failures = 0

    private static func log(_ s: String) { FileHandle.standardError.write(Data("[selftest] \(s)\n".utf8)) }

    private static func expect(_ ok: Bool, _ what: String) {
        log((ok ? "PASS " : "FAIL ") + what)
        if !ok { failures += 1 }
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func settle(_ model: AppModel) async {
        await pause(1.0)
        for _ in 0..<100 where model.isRendering { await pause(0.1) }
        await pause(0.3)
    }

    private static var mainWindow: NSWindow? { NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.contains("main") == true } ?? NSApp.windows.first { $0.isVisible && $0.toolbar != nil && $0.title.contains("SimpleMath") } }
    private static var settingsWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0 !== mainWindow && $0.toolbar != nil && $0.frame.width > 300 }
    }
    private static var completionPanel: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0 is NSPanel && $0.parent != nil }
    }
    private static var popoverWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && String(describing: Swift.type(of: $0)).contains("Popover") }
    }

    private static func snapshot(_ window: NSWindow?, _ name: String, _ out: URL) {
        guard let window, let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { log("no window for \(name)"); return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
    }

    private static func findEditor(in view: NSView?, text: String) -> TeXTextView? {
        guard let view else { return nil }
        if let tv = view as? TeXTextView, tv.string == text { return tv }
        for sub in view.subviews { if let found = findEditor(in: sub, text: text) { return found } }
        return nil
    }

    private static func type(_ s: String, into tv: NSTextView) async {
        for ch in s {
            tv.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
            await pause(0.02)
        }
    }

    private static func run(_ model: AppModel, _ out: URL) async {
        await settle(model)
        mainWindow?.setContentSize(NSSize(width: 1100, height: 700))
        await settle(model)
        expect(model.page != nil && model.error == nil, "initial render")
        expect(model.library.entries.count == 1, "library starts with one formula")
        snapshot(mainWindow, "01-main", out)

        // Fit mode follows the window size.
        model.zoomToFit()
        let fitSmall = model.effectiveZoom
        mainWindow?.setContentSize(NSSize(width: 1300, height: 820))
        await pause(0.6)
        expect(model.fitMode && model.effectiveZoom > fitSmall, "fit zoom grows with the window (\(fitSmall) → \(model.effectiveZoom))")
        model.zoomIn()
        expect(!model.fitMode, "manual zoom leaves fit mode")
        model.zoomToFit()
        mainWindow?.setContentSize(NSSize(width: 1100, height: 700))
        await pause(0.4)

        // Library: new formula, switch back and forth.
        let firstID = model.currentID
        let firstSource = model.source
        model.newFormula()
        expect(model.library.entries.count == 2 && model.source.isEmpty, "new formula")
        await pause(0.5)

        // Typing behaviour in the formula editor.
        guard let tv = findEditor(in: mainWindow?.contentView, text: "") else {
            expect(false, "found the formula editor"); return finish()
        }
        mainWindow?.makeFirstResponder(tv)
        await type("\\al", into: tv)
        await pause(0.3)
        expect(completionPanel != nil, "completion popup appears for \\al")
        snapshot(mainWindow, "02-completion-main", out)
        snapshot(completionPanel, "02-completion-popup", out)
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        expect(tv.string == "\\alpha", "Return inserts \\alpha (got \(tv.string))")
        expect(completionPanel == nil, "popup closes after insert")

        await type(" + {x}", into: tv)
        expect(tv.string == "\\alpha + {x}", "braces auto-close and step over (got \(tv.string))")

        await type(" \\left(", into: tv)
        expect(tv.string.hasSuffix("\\left(  \\right)"), "\\left( adds \\right) (got \(tv.string))")
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))

        await type("(", into: tv)
        tv.deleteBackward(nil)
        expect(tv.string.hasSuffix("\\right)"), "backspace removes an empty pair")

        await type(" \\frac", into: tv)
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await type("1", into: tv)
        expect(tv.string.hasSuffix("\\frac{1}{}"), "\\frac snippet puts the caret in the first argument (got \(tv.string))")
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length - 1, length: 0))
        await type("2", into: tv)

        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        await type("\n\\begin{pmatrix}", into: tv)
        expect(tv.string.contains("\\begin{pmatrix}\n  \n\\end{pmatrix}"), "\\begin{pmatrix} adds \\end{pmatrix}")
        await type("a & b", into: tv)
        expect(model.source == tv.string, "editor text reaches the model")
        await settle(model)
        expect(model.error == nil && model.page != nil, "typed formula renders (\(model.error?.message ?? "ok"))")
        snapshot(mainWindow, "03-typed", out)

        let secondID = model.currentID
        model.selectFormula(firstID!)
        expect(model.source == firstSource, "switching back restores the first formula")
        model.selectFormula(secondID!)
        expect(model.source.contains("pmatrix"), "and the second one was saved")

        // Error strip and squiggle.
        model.source = "a + \\foo{b}\n+ c"
        await settle(model)
        expect(model.error?.line == 1 && model.errorToken == "\\foo", "error on line 1 at \\foo")
        snapshot(mainWindow, "04-error", out)

        // Styled, seamless canvas, toast.
        model.source = """
        \\begin{align*}
        f(x) &= \\sin^2 x + \\cos^2 x = 1 \\\\
        \\lim_{n\\to\\infty} \\Bigl(1 + \\frac{1}{n}\\Bigr)^n &= e \\quad \\text{for all } x \\in \\R
        \\end{align*}
        """
        model.style.mathFont = .palatino
        model.apply(ColorTheme.all[3])
        model.fillCanvas = true
        await settle(model)
        model.showToast("Copied to Clipboard")
        await pause(0.3)
        snapshot(mainWindow, "05-chalkboard-fill", out)
        model.fillCanvas = false
        model.library.toggleStar(model.currentID!)

        // Style popover.
        model.showStylePopover = true
        await pause(0.8)
        expect(popoverWindow != nil, "style popover opens")
        snapshot(popoverWindow, "06-style-popover", out)
        model.showStylePopover = false
        await pause(0.4)
        model.apply(ColorTheme.all[0])
        model.style.mathFont = .computerModern
        await settle(model)
        snapshot(mainWindow, "07-library", out)

        // Settings: every tab, then hammer the tabs that host text editors.
        openSettings?()
        await pause(0.8)
        expect(settingsWindow != nil, "settings window opened")
        for tab in ["general", "style", "colors", "macros", "preamble"] {
            UserDefaults.standard.set(tab, forKey: SettingsTab.key)
            await pause(0.5)
            snapshot(settingsWindow, "08-settings-\(tab)", out)
        }
        for i in 0..<60 {
            UserDefaults.standard.set(["macros", "preamble", "style", "macros", "colors"][i % 5], forKey: SettingsTab.key)
            model.macros += i % 2 == 0 ? "\n% \(i)" : ""
            await pause(0.04)
        }
        model.macros = TeXDocument.defaultMacros + "\n\\newcommand{\\R}{x}"
        UserDefaults.standard.set("macros", forKey: SettingsTab.key)
        await settle(model)
        expect(model.error?.region == .macros, "macro error mapped to macros")
        model.macros = TeXDocument.defaultMacros + "\n\\newcommand{\\Hilbert}{\\mathcal{H}}"
        for _ in 0..<5 {
            settingsWindow?.close()
            await pause(0.3)
            openSettings?()
            await pause(0.3)
        }
        settingsWindow?.close()
        await settle(model)

        // User macros show up in completion.
        model.newFormula()
        await pause(0.5)
        if let tv2 = findEditor(in: mainWindow?.contentView, text: "") {
            mainWindow?.makeFirstResponder(tv2)
            await type("\\Hil", into: tv2)
            await pause(0.3)
            tv2.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            expect(tv2.string == "\\Hilbert", "user macro completes (got \(tv2.string))")
        } else {
            expect(false, "found editor for macro completion")
        }

        // External edit of settings.json.
        try? Data(#"{ "mathFont": "comic", "fontSize": 14, "colors": { "functions": "RoyalBlue" } }"#.utf8)
            .write(to: ConfigFiles.settings, options: .atomic)
        await settle(model)
        expect(model.configIssues.count == 2, "settings.json issues reported (\(model.configIssues.count))")
        expect(model.style.colors.functions == "RoyalBlue" && model.error == nil, "settings.json values applied")
        snapshot(mainWindow, "09-config-issues", out)
        model.restoreDefaultSettings()

        // Library persistence and deletion.
        let count = model.library.entries.count
        model.deleteFormulas([model.currentID!])
        expect(model.library.entries.count == count - 1 && model.currentID != nil, "delete selects another formula")
        model.library.saveNow()
        let saved = (try? Data(contentsOf: ConfigFiles.folder.appendingPathComponent("Library/formulas.json"))) ?? Data()
        expect(String(decoding: saved, as: UTF8.self).components(separatedBy: "\"id\"").count - 1 == count - 1, "library saved to disk")
        await settle(model)

        // Quick entry.
        expect(HotKeyCenter.shared.isRegistered, "global shortcut \(HotKeyCenter.shared.shortcut.display) registered")
        let qe = QuickEntryController.shared
        let pb = NSPasteboard(name: NSPasteboard.Name("SimpleMath.selftest"))
        pb.clearContents()
        qe.pasteboard = pb
        qe.show()
        await pause(0.6)
        expect(qe.isVisible, "quick entry opens")
        guard let qtv = QuickEntryController.findTextView(in: qe.window?.contentView) else {
            expect(false, "found quick entry editor"); return finish()
        }
        expect(qe.window?.firstResponder === qtv, "quick entry editor has focus")
        await type("\\sq", into: qtv)
        await pause(0.3)
        qtv.doCommand(by: #selector(NSResponder.insertNewline(_:))) // goes to the completion popup
        await type("2", into: qtv)
        qtv.setSelectedRange(NSRange(location: (qtv.string as NSString).length, length: 0))
        await type(" + \\pi", into: qtv)
        expect(qe.model.source == "\\sqrt{2} + \\pi", "completion works in quick entry (got \(qe.model.source))")
        expect(qe.isVisible, "Return with the popup open does not submit")
        await pause(0.8)
        for _ in 0..<50 where qe.model.isRendering { await pause(0.1) }
        expect(qe.model.page != nil && qe.model.error == nil, "quick entry renders")
        snapshot(qe.window, "10-quick-entry", out)
        let before = model.library.entries.count
        qtv.doCommand(by: #selector(NSResponder.insertNewline(_:))) // submit
        await pause(0.2)
        snapshot(qe.window, "11-quick-entry-copied", out)
        await pause(0.8)
        expect(!qe.isVisible, "Return copies and closes")
        expect(pb.data(forType: .pdf) != nil && pb.data(forType: .png) != nil, "PDF and PNG on the pasteboard")
        expect(model.library.entries.count == before + 1 && model.library.entries.first?.source == "\\sqrt{2} + \\pi",
               "formula added to the library")

        qe.show()
        await pause(0.4)
        expect(qtv.selectedRange().length == (qtv.string as NSString).length, "reopening selects the last formula")
        await type("x + \\foo", into: qtv)
        await pause(0.9)
        for _ in 0..<50 where qe.model.isRendering { await pause(0.1) }
        qtv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await pause(0.6)
        expect(qe.isVisible && qe.model.error != nil, "an error keeps the panel open")
        snapshot(qe.window, "12-quick-entry-error", out)
        qtv.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await pause(0.3)
        expect(!qe.isVisible, "Esc closes")

        qe.show()
        await pause(0.4)
        await type("a^2 + b^2 = c^2", into: qtv)
        qtv.onCommandReturn?()
        await pause(1.5)
        expect(!qe.isVisible && model.source == "a^2 + b^2 = c^2", "⌘Return opens the formula in the main window")
        finish()
    }

    private static func finish() {
        log(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
    #endif
}
