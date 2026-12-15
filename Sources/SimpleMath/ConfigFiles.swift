import Foundation

/// The user's configuration lives in plain files so it can be edited outside the app:
///
///     ~/Library/Application Support/SimpleMath/
///         settings.json   colours, fonts, layout, engine …
///         macros.tex      \newcommand definitions
///         preamble.tex    \usepackage lines
///
/// Set SIMPLEMATH_CONFIG_DIR to use another folder.
enum ConfigFiles {
    static let folder: URL = {
        if let custom = ProcessInfo.processInfo.environment["SIMPLEMATH_CONFIG_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SimpleMath", isDirectory: true)
    }()

    static var settings: URL { folder.appendingPathComponent("settings.json") }
    static var macros: URL { folder.appendingPathComponent("macros.tex") }
    static var preamble: URL { folder.appendingPathComponent("preamble.tex") }

    static func ensureFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static func encode(_ style: StyleConfig) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(style)) ?? Data()
    }

    /// Decodes settings.json. Returns the style plus human-readable problems (never throws for bad values).
    static func decode(_ data: Data) -> (StyleConfig?, [String]) {
        let issues = ConfigIssues()
        let decoder = JSONDecoder()
        decoder.userInfo[.configIssues] = issues
        do {
            return (try decoder.decode(StyleConfig.self, from: data), issues.list)
        } catch {
            return (nil, ["settings.json is not valid JSON: \(describe(error))"])
        }
    }

    private static func describe(_ error: Error) -> String {
        if case DecodingError.dataCorrupted(let ctx) = error,
           let underlying = ctx.underlyingError as NSError?,
           let detail = underlying.userInfo[NSDebugDescriptionErrorKey] as? String {
            return detail
        }
        return error.localizedDescription
    }
}

/// Calls back (on the main queue) when anything in a folder is written, created, renamed or deleted.
/// Editors usually save by replacing the file, so watching the folder is more reliable than watching files.
final class FolderWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init?(url: URL, onChange: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend],
                                                            queue: .main)
        src.setEventHandler { [weak self] in
            // Coalesce the burst of events an atomic save produces.
            self?.pending?.cancel()
            let work = DispatchWorkItem(block: onChange)
            self?.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    deinit { source?.cancel() }
}
