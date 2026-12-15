import AppKit
import SwiftUI

/// State of the quick-entry panel: its own formula and render, using the app's style, macros and preamble.
@MainActor
final class QuickEntryModel: ObservableObject {
    @Published var source = "" { didSet { if source != oldValue { scheduleRender() } } }
    @Published private(set) var page: CGPDFPage?
    @Published private(set) var pdfData: Data?
    @Published private(set) var error: RenderError?
    @Published private(set) var isRendering = false
    @Published var copied = false

    private var renderedSource: String?
    private var renderTask: Task<Void, Never>?
    unowned let app: AppModel

    init(app: AppModel) { self.app = app }

    var isUpToDate: Bool { renderedSource == source && !isRendering }

    func scheduleRender(delay: TimeInterval = 0.25) {
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.renderNow()
        }
    }

    func renderNow() async {
        let text = source
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            page = nil; pdfData = nil; error = nil; renderedSource = text; isRendering = false
            return
        }
        isRendering = true
        var settings = app.settings
        settings.source = text
        do {
            let data = try await LaTeXRenderer.render(settings)
            guard !Task.isCancelled, text == source else { return }
            if let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider), let first = doc.page(at: 1) {
                page = first
                pdfData = data
                error = nil
            }
        } catch is CancellationError {
            return
        } catch let e as RenderError {
            guard text == source else { return }
            error = e
        } catch {
            self.error = RenderError(message: error.localizedDescription)
        }
        renderedSource = text
        isRendering = false
    }
}

/// A borderless panel that takes keyboard focus without activating the app, like Spotlight,
/// so the app you were in stays frontmost and you can paste straight away.
final class QuickEntryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickEntryController: NSObject, NSWindowDelegate {
    static let shared = QuickEntryController()

    private(set) lazy var model = QuickEntryModel(app: AppModel.shared)
    private var panel: QuickEntryPanel?
    /// Where the image goes. The self-test swaps in a private pasteboard.
    var pasteboard = NSPasteboard.general
    /// Opens (or re-creates) the main window. Set from a SwiftUI view that has `openWindow`.
    var openMainWindow: (() -> Void)?

    var isVisible: Bool { panel?.isVisible == true }
    var window: NSWindow? { panel }

    static let width: CGFloat = 640

    func toggle() { isVisible ? close() : show() }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.copied = false
        // Lay the SwiftUI content out first: the editor's text view only exists after that, and the
        // panel's size is needed to position it.
        if let content = panel.contentView {
            content.layoutSubtreeIfNeeded()
            let fitting = content.fittingSize
            if fitting.width > 0, fitting.height > 0 { panel.setContentSize(fitting) }
        }
        // Centre on the screen with the mouse, in the upper third.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + frame.height * 0.72 - size.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        focusEditor(selectAll: true)
        // SwiftUI may still be building the view on first show; try again on the next turn.
        DispatchQueue.main.async { [weak self] in self?.focusEditor(selectAll: false) }
        model.scheduleRender(delay: 0)
    }

    private func focusEditor(selectAll: Bool) {
        guard let panel, let tv = Self.findTextView(in: panel.contentView) else { return }
        let wasFocused = panel.firstResponder === tv
        if !wasFocused { panel.makeFirstResponder(tv) }
        // Typing replaces the last formula; an arrow key keeps it for editing.
        if selectAll || !wasFocused { tv.selectAll(nil) }
    }

    func close() {
        panel?.orderOut(nil)
    }

    /// Copies the image (PDF + PNG), files the formula in the library, and closes.
    func submit(openInApp: Bool) {
        Task {
            if !model.isUpToDate { await model.renderNow() }
            guard model.error == nil, let pdf = model.pdfData, let page = model.page else {
                NSSound.beep()
                return
            }
            let app = AppModel.shared
            pasteboard.clearContents()
            pasteboard.declareTypes([.pdf, .png], owner: nil)
            pasteboard.setData(pdf, forType: .pdf)
            if let png = AppModel.pngData(page: page, scale: CGFloat(app.style.pngScale)) {
                pasteboard.setData(png, forType: .png)
            }
            let entry = app.library.addOrTouch(model.source)
            app.library.setThumbnail(entry.id, pdf: pdf)

            if openInApp {
                close()
                app.selectFormula(entry.id)
                showMainWindow()
                return
            }
            model.copied = true
            try? await Task.sleep(nanoseconds: 450_000_000)
            close()
            model.copied = false
        }
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
    }

    // MARK: Panel

    private func makePanel() -> QuickEntryPanel {
        let panel = QuickEntryPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
                                    styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let host = NSHostingView(rootView: QuickEntryView(model: model, controller: self).environmentObject(AppModel.shared))
        // The panel always hugs the SwiftUI content (and grows with extra lines), so no invisible margin blocks clicks.
        host.sizingOptions = [.intrinsicContentSize, .minSize, .maxSize]
        panel.contentView = host
        return panel
    }

    /// Clicking anywhere else dismisses the panel.
    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Keep it open while its own completion popup or a sheet is involved.
            if let key = NSApp.keyWindow, key.parent === panel { return }
            close()
        }
    }

    static func findTextView(in view: NSView?) -> TeXTextView? {
        guard let view else { return nil }
        if let tv = view as? TeXTextView { return tv }
        for sub in view.subviews { if let tv = findTextView(in: sub) { return tv } }
        return nil
    }
}

private struct QuickEntryView: View {
    @ObservedObject var model: QuickEntryModel
    let controller: QuickEntryController
    @EnvironmentObject var app: AppModel

    private var editorHeight: CGFloat {
        let lines = max(1, min(5, model.source.components(separatedBy: "\n").count))
        return CGFloat(lines) * 25 + 22
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "function")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 13)
                TeXEditor(text: $model.source, fontSize: 18,
                          showsLineNumbers: false,
                          extraCompletions: CompletionCatalog.userItems(from: app.macros),
                          transparent: true,
                          onSubmit: { command in controller.submit(openInApp: command) },
                          onCancel: { controller.close() })
                    .frame(height: editorHeight)
                    .overlay(alignment: .topLeading) {
                        if model.source.isEmpty {
                            Text("Type a formula…")
                                .font(.system(size: 18, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 10).padding(.top, 10)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            Divider()

            preview
                .frame(height: 150)
                .frame(maxWidth: .infinity)

            Divider()

            footer
        }
        .frame(width: QuickEntryController.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.snappy(duration: 0.15), value: editorHeight)
    }

    @ViewBuilder
    private var preview: some View {
        GeometryReader { geo in
            ZStack {
                if let error = model.error {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error.location.map { "\($0): \(error.message)" } ?? error.message)
                            .font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).lineLimit(3)
                    }
                    .padding(.horizontal, 24)
                } else if let page = model.page {
                    let size = page.getBoxRect(.cropBox).size
                    let zoom = min((geo.size.width - 48) / max(size.width, 1), (geo.size.height - 32) / max(size.height, 1), 3)
                    PDFPageView(page: page)
                        .frame(width: size.width * zoom, height: size.height * zoom)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                        .opacity(model.isRendering ? 0.6 : 1)
                } else {
                    Text("The rendered formula appears here")
                        .font(.callout).foregroundStyle(.tertiary)
                }

                if model.copied {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(Color.green.gradient, in: Capsule())
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .animation(.snappy(duration: 0.2), value: model.copied)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("⏎", "Copy image")
            hint("⇧⏎", "New line")
            hint("⌘⏎", "Open in SimpleMath")
            hint("esc", "Close")
            Spacer()
            if model.isRendering { ProgressView().controlSize(.mini) }
            Text(app.style.mathFont.title).foregroundStyle(.tertiary)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 16)
        .frame(height: 30)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            Text(label).foregroundStyle(.secondary)
        }
    }
}
