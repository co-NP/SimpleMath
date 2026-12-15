import Foundation

struct RenderError: Error, Equatable, Sendable {
    var message: String
    var region: SourceRegion? = nil
    var line: Int? = nil
    var log: String = ""

    var location: String? {
        guard let region else { return nil }
        if let line { return "\(region.title), line \(line)" }
        return region.title
    }
}

/// Finds the TeX binaries. GUI apps do not inherit the shell PATH, so look in the usual places.
enum TeXLocator {
    static let candidates = [
        "/Library/TeX/texbin",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/opt/local/bin",
    ]

    static func binDirectory(override: String, engine: Engine) -> URL? {
        let custom = (override as NSString).expandingTildeInPath
        let dirs = (custom.isEmpty ? [] : [custom]) + candidates
        return dirs.lazy
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .first { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent(engine.rawValue).path) }
    }
}

enum LaTeXRenderer {
    /// Compiles the settings into a cropped single page PDF.
    static func render(_ settings: RenderSettings) async throws -> Data {
        let engine = settings.style.engine
        guard let bin = TeXLocator.binDirectory(override: settings.style.texPath, engine: engine) else {
            throw RenderError(message: "Could not find \(engine.rawValue). Set the TeX folder in Settings › General (for MacTeX: /Library/TeX/texbin).")
        }
        let document = TeXDocument.build(settings)
        let dir = try makeWorkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try document.text.write(to: dir.appendingPathComponent("formula.tex"), atomically: true, encoding: .utf8)
        let status = try await run(
            bin.appendingPathComponent(engine.rawValue),
            ["-interaction=nonstopmode", "-halt-on-error", "-file-line-error", "-no-shell-escape", "formula.tex"],
            in: dir, binDirectory: bin)

        if status == 0, let pdf = try? Data(contentsOf: dir.appendingPathComponent("formula.pdf")) {
            return pdf
        }
        let log = (try? String(contentsOf: dir.appendingPathComponent("formula.log"), encoding: .utf8))
            ?? (try? String(contentsOf: dir.appendingPathComponent("formula.log"), encoding: .isoLatin1))
            ?? ""
        throw parseError(log: log, document: document)
    }

    /// Converts a PDF to SVG or EPS with poppler's pdftocairo (ships with TeX Live and Homebrew poppler).
    static func convert(pdf: Data, to format: String, destination: URL, texPathOverride: String) async throws {
        let custom = (texPathOverride as NSString).expandingTildeInPath
        let dirs = (custom.isEmpty ? [] : [custom]) + TeXLocator.candidates
        guard let tool = dirs.map({ URL(fileURLWithPath: $0).appendingPathComponent("pdftocairo") })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw RenderError(message: "pdftocairo was not found (install poppler: brew install poppler).")
        }
        let dir = try makeWorkDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("in.pdf")
        let output = dir.appendingPathComponent("out.\(format)")
        try pdf.write(to: input)
        let status = try await run(tool, ["-\(format)", input.path, output.path], in: dir,
                                   binDirectory: tool.deletingLastPathComponent())
        guard status == 0, FileManager.default.fileExists(atPath: output.path) else {
            throw RenderError(message: "pdftocairo failed to write \(format.uppercased()).")
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: output, to: destination)
    }

    // MARK: - Internals

    private static func makeWorkDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimpleMath-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func run(_ executable: URL, _ arguments: [String], in directory: URL,
                            binDirectory: URL, timeout: TimeInterval = 20) async throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(binDirectory.path):/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: RenderError(message: "Could not launch \(executable.lastPathComponent): \(error.localizedDescription)"))
                    return
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { process.terminate() }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        return status
    }

    static func parseError(log: String, document: TeXDocument) -> RenderError {
        let lines = log.components(separatedBy: .newlines)
        let fileLine = try! NSRegularExpression(pattern: #"^(?:\./)?formula\.tex:(\d+): (.*)$"#)
        let contextLine = try! NSRegularExpression(pattern: #"^l\.(\d+) ?(.*)$"#)

        for (index, line) in lines.enumerated() {
            var message: String?
            var lineNumber: Int?
            let ns = line as NSString
            if let m = fileLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                lineNumber = Int(ns.substring(with: m.range(at: 1)))
                message = ns.substring(with: m.range(at: 2))
            } else if line.hasPrefix("! ") {
                message = String(line.dropFirst(2))
            }
            guard var msg = message else { continue }

            // TeX wraps long messages; glue the continuation on, then find the "l.N …" context.
            var detail: String?
            for next in lines.dropFirst(index + 1).prefix(12) {
                let nn = next as NSString
                if let m = contextLine.firstMatch(in: next, range: NSRange(location: 0, length: nn.length)) {
                    lineNumber = lineNumber ?? Int(nn.substring(with: m.range(at: 1)))
                    let ctx = nn.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                    if !ctx.isEmpty { detail = String(ctx.suffix(40)) }
                    break
                }
            }
            if !msg.hasSuffix("."), index + 1 < lines.count, !lines[index + 1].isEmpty,
               !lines[index + 1].hasPrefix("l."), !lines[index + 1].hasPrefix("See ") {
                msg += lines[index + 1]
            }
            if msg.hasPrefix("LaTeX Error: ") { msg.removeFirst("LaTeX Error: ".count) }
            if msg == "Undefined control sequence.", let d = detail,
               let cs = d.range(of: #"\\[A-Za-z@]+$|\\.$"#, options: .regularExpression) {
                msg = "Undefined control sequence \(d[cs])"
            } else if let d = detail, msg.count < 60 {
                msg += "  —  near “\(d)”"
            }
            let (region, regionLine) = lineNumber.map { document.locate(line: $0) } ?? (nil, nil)
            return RenderError(message: msg, region: region, line: regionLine, log: log)
        }
        return RenderError(message: log.isEmpty ? "TeX failed without writing a log." : "TeX failed. See the log for details.", log: log)
    }
}
