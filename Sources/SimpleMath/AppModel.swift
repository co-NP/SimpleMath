import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    /// UI state that is not configuration (formula text, zoom). Self-tests use a separate domain.
    private let defaults: UserDefaults = ProcessInfo.processInfo.environment["SIMPLEMATH_SELFTEST"] != nil
        ? UserDefaults(suiteName: "SimpleMath.selftest")! : .standard

    // MARK: Document and configuration

    @Published var source: String {
        didSet {
            guard source != oldValue else { return }
            if !switchingFormula, let id = currentID { library.update(id, source: source) }
            scheduleRender(delay: switchingFormula ? 0 : 0.35)
        }
    }
    /// The formula library (sidebar). The current formula is saved into it as you type.
    let library: FormulaLibrary
    @Published private(set) var currentID: UUID? {
        didSet { defaults.set(currentID?.uuidString, forKey: "currentFormula") }
    }
    private var switchingFormula = false
    @Published var style: StyleConfig {
        didSet { guard style != oldValue else { return }; configChanged(ConfigFiles.settings); scheduleRender(delay: 0.12) }
    }
    @Published var macros: String {
        didSet { guard macros != oldValue else { return }; configChanged(ConfigFiles.macros); scheduleRender(delay: 0.6) }
    }
    @Published var preamble: String {
        didSet { guard preamble != oldValue else { return }; configChanged(ConfigFiles.preamble); scheduleRender(delay: 0.8) }
    }
    /// Problems found in settings.json (bad values are replaced by defaults).
    @Published private(set) var configIssues: [String] = []

    @Published var zoom: Double { didSet { defaults.set(zoom, forKey: "zoom") } }
    /// Fit the formula to the canvas (the default) until the user zooms by hand.
    @Published var fitMode: Bool { didSet { defaults.set(fitMode, forKey: "fitMode") } }
    /// Paint the whole canvas in the formula's background colour instead of showing a card.
    @Published var fillCanvas: Bool { didSet { defaults.set(fillCanvas, forKey: "fillCanvas") } }
    @Published var showStylePopover = false
    @Published private(set) var toast: String?
    @Published var hoveringPreview = false
    @Published var sidebarVisibility: NavigationSplitViewVisibility = .all

    // MARK: Render state

    @Published private(set) var pdfData: Data?
    @Published private(set) var page: CGPDFPage?
    @Published private(set) var error: RenderError?
    @Published private(set) var isRendering = false
    @Published private(set) var lastDuration: TimeInterval?
    /// Changes on every successful render (drives the crossfade).
    @Published private(set) var renderID = 0
    @Published var showLog = false
    @Published var alert: String?

    var pinchBase: Double?
    @Published private(set) var previewSize: CGSize = .zero
    private var toastTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var lastRendered: RenderSettings?
    private var applyingExternalChange = false
    private var pendingWrites: [URL: DispatchWorkItem] = [:]
    private var lastWritten: [URL: Data] = [:]
    private var watcher: FolderWatcher?

    static let zoomRange = 0.25...16.0

    init() {
        let d = defaults
        let library = FormulaLibrary()
        self.library = library
        if library.entries.isEmpty {
            library.add(d.string(forKey: "source") ?? """
            \\sum_{i=1}^{n} i = \\frac{n(n+1)}{2} \\\\
            e^{i\\pi} + 1 = 0
            """)
        }
        let saved = d.string(forKey: "currentFormula").flatMap(UUID.init(uuidString:))
        let current = library.entry(saved) ?? library.entries[0]
        currentID = current.id
        source = current.source
        zoom = d.object(forKey: "zoom") as? Double ?? 2.5
        fitMode = d.object(forKey: "fitMode") as? Bool ?? true
        fillCanvas = d.bool(forKey: "fillCanvas")
        style = StyleConfig()
        macros = TeXDocument.defaultMacros
        preamble = TeXDocument.defaultPreamble

        ConfigFiles.ensureFolder()
        loadConfig(initial: true)
        watcher = FolderWatcher(url: ConfigFiles.folder) { [weak self] in
            MainActor.assumeIsolated { self?.loadConfig(initial: false) }
        }
        scheduleRender(delay: 0)
    }

    // MARK: Config files

    /// Reads the three config files. Missing files are created with defaults.
    private func loadConfig(initial: Bool) {
        applyingExternalChange = true
        defer { applyingExternalChange = false }

        if let data = try? Data(contentsOf: ConfigFiles.settings) {
            if data != lastWritten[ConfigFiles.settings] {
                let (decoded, issues) = ConfigFiles.decode(data)
                configIssues = issues
                if let decoded { style = decoded }
                lastWritten[ConfigFiles.settings] = data
            }
        } else if initial {
            write(ConfigFiles.encode(style), to: ConfigFiles.settings)
        }

        for (url, keyPath, fallback) in [(ConfigFiles.macros, \AppModel.macros, TeXDocument.defaultMacros),
                                         (ConfigFiles.preamble, \AppModel.preamble, TeXDocument.defaultPreamble)] {
            if let data = try? Data(contentsOf: url) {
                if data != lastWritten[url], let text = String(data: data, encoding: .utf8) {
                    self[keyPath: keyPath] = text
                    lastWritten[url] = data
                }
            } else if initial {
                write(Data(fallback.utf8), to: url)
            }
        }
    }

    private func configChanged(_ url: URL) {
        guard !applyingExternalChange else { return }
        if url == ConfigFiles.settings { configIssues = [] }
        // Debounce writes so dragging a slider does not hammer the disk.
        pendingWrites[url]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let data: Data
                switch url {
                case ConfigFiles.settings: data = ConfigFiles.encode(self.style)
                case ConfigFiles.macros: data = Data(self.macros.utf8)
                default: data = Data(self.preamble.utf8)
                }
                self.write(data, to: url)
            }
        }
        pendingWrites[url] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func write(_ data: Data, to url: URL) {
        guard lastWritten[url] != data else { return }
        lastWritten[url] = data
        ConfigFiles.ensureFolder()
        try? data.write(to: url, options: .atomic)
    }

    func restoreDefaultSettings() { style = StyleConfig() }

    func dismissConfigIssues() { configIssues = [] }

    func openConfigFolder() { NSWorkspace.shared.open(ConfigFiles.folder) }

    func editConfigFile(_ url: URL) {
        // Prefer a text editor over whatever handles .json/.tex (often a browser or TeX app).
        let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
        if url.pathExtension == "json", let editor {
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    var detectedTeXFolder: String? {
        TeXLocator.binDirectory(override: style.texPath, engine: style.engine)?.path
    }

    // MARK: Rendering

    var settings: RenderSettings {
        var s = style
        s.pngScale = 0 // does not affect the PDF
        return RenderSettings(source: source, preamble: preamble, macros: macros, style: s)
    }

    func scheduleRender(delay: TimeInterval = 0.35) {
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.renderNow()
        }
    }

    func forceRender() {
        lastRendered = nil
        scheduleRender(delay: 0)
    }

    private func renderNow() async {
        let current = settings
        if current == lastRendered, error == nil { isRendering = false; return }
        guard !current.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            pdfData = nil; page = nil; error = nil; lastRendered = current; isRendering = false
            return
        }
        isRendering = true
        let start = Date()
        do {
            let data = try await LaTeXRenderer.render(current)
            guard !Task.isCancelled else { return }
            if let provider = CGDataProvider(data: data as CFData),
               let doc = CGPDFDocument(provider), let first = doc.page(at: 1) {
                pdfData = data
                page = first
                renderID += 1
                if let id = currentID, library.entry(id)?.source == current.source {
                    library.setThumbnail(id, pdf: data)
                }
                error = nil
                lastDuration = Date().timeIntervalSince(start)
                lastRendered = current
            } else {
                error = RenderError(message: "TeX produced an unreadable PDF.")
            }
        } catch is CancellationError {
            return
        } catch let e as RenderError {
            guard !Task.isCancelled else { return }
            error = e
        } catch {
            guard !Task.isCancelled else { return }
            self.error = RenderError(message: error.localizedDescription)
        }
        isRendering = false
    }

    func errorLine(in region: SourceRegion) -> Int? {
        guard let error, error.region == region else { return nil }
        return error.line
    }

    // MARK: Zoom

    /// The zoom actually used for drawing.
    var effectiveZoom: Double { fitMode ? fitZoom : zoom }

    /// Fills the canvas with a margin, but never blows a small formula up past 5×.
    var fitZoom: Double {
        let size = pageSize
        guard size.width > 0, size.height > 0, previewSize.width > 100, previewSize.height > 100 else { return zoom }
        let z = min((previewSize.width - 96) / size.width, (previewSize.height - 96) / size.height, 5)
        return min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, z))
    }

    func setPreviewSize(_ size: CGSize) {
        if abs(size.width - previewSize.width) > 0.5 || abs(size.height - previewSize.height) > 0.5 { previewSize = size }
    }

    /// Manual zoom: leaves fit mode.
    func setZoom(_ z: Double) {
        fitMode = false
        zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, z))
    }
    func zoomIn() { setZoom(effectiveZoom * 1.25) }
    func zoomOut() { setZoom(effectiveZoom / 1.25) }
    func actualSize() { setZoom(1) }
    func zoomToFit() { fitMode = true }

    // MARK: Feedback

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// The control sequence an error is about (for the squiggle in the editor).
    var errorToken: String? {
        guard let message = error?.message,
              let r = message.range(of: #"\\[A-Za-z@]+"#, options: .regularExpression) else { return nil }
        return String(message[r])
    }

    // MARK: Library

    func selectFormula(_ id: UUID) {
        guard id != currentID, let entry = library.entry(id) else { return }
        pruneEmptyCurrent()
        switchingFormula = true
        currentID = id
        source = entry.source
        switchingFormula = false
    }

    func newFormula() {
        if let current = library.entry(currentID), current.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        let entry = library.add("")
        switchingFormula = true
        currentID = entry.id
        source = ""
        switchingFormula = false
    }

    func duplicateFormula(_ id: UUID) {
        guard let entry = library.entry(id) else { return }
        let copy = library.add(entry.source)
        selectFormula(copy.id)
    }

    func deleteFormulas(_ ids: Set<UUID>) {
        library.delete(ids)
        if let id = currentID, ids.contains(id) {
            if let next = library.entries.first {
                switchingFormula = true
                currentID = next.id
                source = next.source
                switchingFormula = false
            } else {
                currentID = nil
                newFormula()
            }
        }
    }

    /// Leaving an untouched empty formula should not litter the library.
    private func pruneEmptyCurrent() {
        guard let current = library.entry(currentID),
              current.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        library.delete([current.id])
    }

    // MARK: Output

    var pageSize: CGSize {
        guard let page else { return .zero }
        return page.getBoxRect(.cropBox).size
    }

    func pngData(scale: CGFloat) -> Data? {
        guard let page else { return nil }
        return Self.pngData(page: page, scale: scale)
    }

    static func pngData(page: CGPDFPage, scale: CGFloat) -> Data? {
        let box = page.getBoxRect(.cropBox)
        let width = Int((box.width * scale).rounded(.up)), height = Int((box.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        rep.size = box.size // so the PNG carries 72·scale DPI and pastes at the right size
        return rep.representation(using: .png, properties: [:])
    }

    func copyToClipboard() {
        guard let pdfData else { NSSound.beep(); return }
        defer { showToast("Copied to Clipboard") }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.pdf, .png], owner: nil)
        pb.setData(pdfData, forType: .pdf)
        if let png = pngData(scale: CGFloat(style.pngScale)) { pb.setData(png, forType: .png) }
    }

    func copySource() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(source, forType: .string)
    }

    /// A temporary PDF file, used for drag and drop out of the preview.
    func temporaryPDF() -> URL? {
        guard let pdfData else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("formula.pdf")
        do { try pdfData.write(to: url); return url } catch { return nil }
    }

    enum ExportFormat: String, CaseIterable, Identifiable {
        case pdf, png, svg, eps
        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
        var type: UTType {
            switch self {
            case .pdf: .pdf
            case .png: .png
            case .svg: .svg
            case .eps: UTType(filenameExtension: "eps") ?? .data
            }
        }
    }

    func export(_ format: ExportFormat) {
        guard let pdfData else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = "formula.\(format.rawValue)"
        panel.canCreateDirectories = true
        panel.title = "Export \(format.title)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scale = CGFloat(style.pngScale), texPath = style.texPath
        Task {
            do {
                switch format {
                case .pdf:
                    try pdfData.write(to: url)
                case .png:
                    guard let png = pngData(scale: scale) else { throw RenderError(message: "Could not create PNG.") }
                    try png.write(to: url)
                case .svg, .eps:
                    try await LaTeXRenderer.convert(pdf: pdfData, to: format.rawValue, destination: url, texPathOverride: texPath)
                }
            } catch let e as RenderError {
                alert = e.message
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    // MARK: Source files

    func openSource() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let entry = library.add(text)
        selectFormula(entry.id)
    }

    func saveSource() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText]
        panel.nameFieldStringValue = "formula.tex"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try source.write(to: url, atomically: true, encoding: .utf8) } catch { alert = error.localizedDescription }
    }

    func saveFullDocument() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText]
        panel.nameFieldStringValue = "formula-standalone.tex"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try TeXDocument.build(settings).text.write(to: url, atomically: true, encoding: .utf8) }
        catch { alert = error.localizedDescription }
    }

    func apply(_ theme: ColorTheme) {
        style.colors.foreground = theme.foreground
        style.colors.background = theme.background
        style.colors.functions = theme.functions
        style.transparentBackground = false
    }
}
