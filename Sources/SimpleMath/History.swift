import AppKit
import CoreGraphics

struct FormulaEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var source: String
    var created = Date()
    var modified = Date()
    var starred = false

    var title: String {
        source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("%") } ?? "Empty formula"
    }
}

/// Every formula the user has written, saved automatically, with a thumbnail of its last successful render.
///
///     <config folder>/Library/formulas.json
///     <config folder>/Library/thumbnails/<id>.pdf
@MainActor
final class FormulaLibrary: ObservableObject {
    @Published private(set) var entries: [FormulaEntry] = []
    @Published var search = ""

    private let folder = ConfigFiles.folder.appendingPathComponent("Library", isDirectory: true)
    private var fileURL: URL { folder.appendingPathComponent("formulas.json") }
    private var thumbnailFolder: URL { folder.appendingPathComponent("thumbnails", isDirectory: true) }
    private var thumbnails: [UUID: CGPDFPage] = [:]
    @Published private(set) var thumbnailVersion = 0
    private var pendingSave: DispatchWorkItem?

    init() {
        try? FileManager.default.createDirectory(at: thumbnailFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder.library.decode([FormulaEntry].self, from: data) {
            entries = decoded.sorted { $0.modified > $1.modified }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    // MARK: Queries

    func entry(_ id: UUID?) -> FormulaEntry? { entries.first { $0.id == id } }

    var filtered: [FormulaEntry] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.source.localizedCaseInsensitiveContains(q) }
    }

    // MARK: Changes

    @discardableResult
    func add(_ source: String) -> FormulaEntry {
        let entry = FormulaEntry(source: source)
        entries.insert(entry, at: 0)
        scheduleSave()
        return entry
    }

    /// Adds a formula, or moves an identical recent one back to the top.
    func addOrTouch(_ source: String) -> FormulaEntry {
        if let i = entries.firstIndex(where: { $0.source == source }) {
            var e = entries.remove(at: i)
            e.modified = Date()
            entries.insert(e, at: 0)
            scheduleSave()
            return e
        }
        return add(source)
    }

    func update(_ id: UUID, source: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].source != source else { return }
        var e = entries.remove(at: i)
        e.source = source
        e.modified = Date()
        entries.insert(e, at: 0)
        scheduleSave()
    }

    func toggleStar(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].starred.toggle()
        scheduleSave()
    }

    func delete(_ ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        for id in ids {
            thumbnails[id] = nil
            try? FileManager.default.removeItem(at: thumbnailURL(id))
        }
        scheduleSave()
    }

    // MARK: Thumbnails

    private func thumbnailURL(_ id: UUID) -> URL { thumbnailFolder.appendingPathComponent("\(id.uuidString).pdf") }

    func setThumbnail(_ id: UUID, pdf: Data) {
        try? pdf.write(to: thumbnailURL(id), options: .atomic)
        thumbnails[id] = Self.page(from: pdf)
        thumbnailVersion += 1
    }

    func thumbnail(_ id: UUID) -> CGPDFPage? {
        if let page = thumbnails[id] { return page }
        guard let data = try? Data(contentsOf: thumbnailURL(id)), let page = Self.page(from: data) else { return nil }
        thumbnails[id] = page
        return page
    }

    private static func page(from data: Data) -> CGPDFPage? {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider) else { return nil }
        return doc.page(at: 1)
    }

    // MARK: Persistence

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let data = try? JSONEncoder.library.encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

private extension JSONEncoder {
    static var library: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted]
        return e
    }
}

private extension JSONDecoder {
    static var library: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
