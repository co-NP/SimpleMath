import AppKit
import SwiftUI

enum InputMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case math, text
    var id: String { rawValue }
    var title: String { self == .math ? "Math" : "Text" }
}

enum Engine: String, CaseIterable, Identifiable, Codable, Sendable {
    case pdflatex, xelatex, lualatex
    var id: String { rawValue }
}

enum MathFont: String, CaseIterable, Identifiable, Codable, Sendable {
    case computerModern = "computer-modern"
    case latinModern = "latin-modern"
    case times
    case palatino
    case charter
    case libertinus
    case utopia
    case kpfonts = "kp"
    case euler
    case concrete
    case notoSerif = "noto"
    case firaSans = "fira-sans"
    case cmBright = "cm-bright"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .computerModern: "Computer Modern"
        case .latinModern: "Latin Modern"
        case .times: "Times (newtx)"
        case .palatino: "Palatino (newpx)"
        case .charter: "Charter"
        case .libertinus: "Libertinus"
        case .utopia: "Utopia (Fourier)"
        case .kpfonts: "Kp-Fonts"
        case .euler: "Euler"
        case .concrete: "Concrete"
        case .notoSerif: "Noto Serif"
        case .firaSans: "Fira Sans"
        case .cmBright: "CM Bright (sans)"
        }
    }

    /// Loaded right after amsmath and before the user's preamble.
    var packages: String {
        switch self {
        case .computerModern: ""
        case .latinModern: "\\usepackage{lmodern}"
        case .times: "\\usepackage{newtxtext}\\usepackage{newtxmath}"
        case .palatino: "\\usepackage{newpxtext}\\usepackage{newpxmath}"
        case .charter: "\\usepackage{XCharter}\\usepackage[xcharter]{newtxmath}"
        case .libertinus: "\\usepackage{libertinus}\\usepackage{libertinust1math}"
        case .utopia: "\\usepackage{fourier}"
        case .kpfonts: "\\usepackage{kpfonts}"
        case .euler: "\\usepackage{eulervm}"
        case .concrete: "\\usepackage{concmath}"
        case .notoSerif: "\\usepackage{notomath}"
        case .firaSans: "\\usepackage[sfdefault,lining]{FiraSans}\\usepackage[cmintegrals]{newtxsf}"
        case .cmBright: "\\usepackage{cmbright}"
        }
    }

    /// These fonts ship their own AMS symbols; loading amssymb afterwards would clash.
    var providesAMSSymbols: Bool {
        switch self {
        case .times, .palatino, .charter, .libertinus, .notoSerif, .firaSans: true
        default: false
        }
    }
}

enum TextFont: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto, serif, sans, mono
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "Same as math font"
        case .serif: "Serif (\\rmfamily)"
        case .sans: "Sans serif (\\sffamily)"
        case .mono: "Monospace (\\ttfamily)"
        }
    }
    var latex: String? {
        switch self {
        case .auto: nil
        case .serif: "\\renewcommand{\\familydefault}{\\rmdefault}"
        case .sans: "\\renewcommand{\\familydefault}{\\sfdefault}"
        case .mono: "\\renewcommand{\\familydefault}{\\ttdefault}"
        }
    }
}

/// Everything in settings.json. Every key is optional when decoding, and bad values fall back to defaults
/// with a warning, so a hand-edited file never stops the app from rendering.
struct StyleConfig: Codable, Hashable, Sendable {
    var engine: Engine = .pdflatex
    var mode: InputMode = .math
    var displayStyle = true
    var mathFont: MathFont = .computerModern
    var textFont: TextFont = .auto
    var fontSize = 12
    var rowSpacing = 3.0
    var padding = 2.0
    var boxed = false
    var boxPadding = 4.0
    var boxRule = 0.4
    var colors = Colors()
    var transparentBackground = false
    var pngScale = 4
    var texPath = ""

    struct Colors: Codable, Hashable, Sendable {
        var foreground = "#000000"
        var background = "#FFFFFF"
        /// Colour for \sin, \log, \lim, \operatorname… Empty = same as foreground.
        var functions = ""
        /// Frame colour for boxed formulas. Empty = same as foreground.
        var box = ""

        enum CodingKeys: String, CodingKey { case foreground, background, functions, box }
    }

    static let fontSizes = [10, 11, 12]
    static let pngScales = [1, 2, 3, 4, 6, 8]

    init() {}

    enum CodingKeys: String, CodingKey {
        case engine, mode, displayStyle, mathFont, textFont, fontSize, rowSpacing, padding
        case boxed, boxPadding, boxRule, colors, transparentBackground, pngScale, texPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let issues = decoder.userInfo[.configIssues] as? ConfigIssues
        let d = StyleConfig()

        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            do { return try c.decodeIfPresent(T.self, forKey: key) ?? fallback }
            catch { issues?.add("“\(key.stringValue)” has the wrong type; using the default."); return fallback }
        }
        func choice<E: RawRepresentable & CaseIterable>(_ key: CodingKeys, _ fallback: E) -> E where E.RawValue == String {
            guard let raw: String = value(key, nil as String?) else { return fallback }
            if let e = E(rawValue: raw) { return e }
            let allowed = E.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")
            issues?.add("“\(key.stringValue)”: \"\(raw)\" is not one of \(allowed).")
            return fallback
        }
        func number(_ key: CodingKeys, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            let v = value(key, fallback)
            if !range.contains(v) { issues?.add("“\(key.stringValue)” must be between \(range.lowerBound) and \(range.upperBound).") }
            return min(max(v, range.lowerBound), range.upperBound)
        }

        engine = choice(.engine, d.engine)
        mode = choice(.mode, d.mode)
        displayStyle = value(.displayStyle, d.displayStyle)
        mathFont = choice(.mathFont, d.mathFont)
        textFont = choice(.textFont, d.textFont)
        fontSize = value(.fontSize, d.fontSize)
        if !Self.fontSizes.contains(fontSize) {
            issues?.add("“fontSize” must be 10, 11 or 12.")
            fontSize = Self.fontSizes.min { abs($0 - fontSize) < abs($1 - fontSize) }!
        }
        rowSpacing = number(.rowSpacing, d.rowSpacing, 0...40)
        padding = number(.padding, d.padding, 0...100)
        boxed = value(.boxed, d.boxed)
        boxPadding = number(.boxPadding, d.boxPadding, 0...40)
        boxRule = number(.boxRule, d.boxRule, 0...10)
        transparentBackground = value(.transparentBackground, d.transparentBackground)
        pngScale = max(1, min(16, value(.pngScale, d.pngScale)))
        texPath = value(.texPath, d.texPath)

        var colors = Colors()
        if let cc = try? c.nestedContainer(keyedBy: Colors.CodingKeys.self, forKey: .colors) {
            func color(_ key: Colors.CodingKeys, _ fallback: String, allowEmpty: Bool) -> String {
                guard let s = (try? cc.decodeIfPresent(String.self, forKey: key)) ?? nil else { return fallback }
                if s.isEmpty && allowEmpty { return s }
                if ColorValue.isValid(s) { return s }
                issues?.add("colors.\(key.stringValue): \"\(s)\" is not a colour. Use \"#RRGGBB\" or an xcolor name such as \"blue\" or \"RoyalBlue\".")
                return fallback
            }
            colors.foreground = color(.foreground, colors.foreground, allowEmpty: false)
            colors.background = color(.background, colors.background, allowEmpty: false)
            colors.functions = color(.functions, colors.functions, allowEmpty: true)
            colors.box = color(.box, colors.box, allowEmpty: true)
        }
        self.colors = colors
    }
}

final class ConfigIssues: @unchecked Sendable {
    var list: [String] = []
    func add(_ s: String) { list.append(s) }
}

extension CodingUserInfoKey {
    static let configIssues = CodingUserInfoKey(rawValue: "configIssues")!
}


// MARK: - Colours

/// Colours are strings: "#RRGGBB" or any xcolor name / expression ("blue", "RoyalBlue", "red!60!black").
enum ColorValue {
    /// xcolor's base colour names, for showing named colours in the UI.
    static let baseNames: [String: String] = [
        "black": "000000", "white": "FFFFFF", "red": "FF0000", "green": "00FF00", "blue": "0000FF",
        "cyan": "00FFFF", "magenta": "FF00FF", "yellow": "FFFF00", "gray": "808080", "darkgray": "404040",
        "lightgray": "BFBFBF", "brown": "BF8040", "lime": "BFFF00", "olive": "808000", "orange": "FF8000",
        "pink": "FFBFBF", "purple": "BF0040", "teal": "008080", "violet": "800080",
    ]

    static func hex(_ s: String) -> String? {
        var h = s.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, h.allSatisfy(\.isHexDigit) else { return nil }
        return h.uppercased()
    }

    static func isValid(_ s: String) -> Bool {
        hex(s) != nil || s.range(of: #"^[A-Za-z][A-Za-z0-9]*(![0-9.]+(![A-Za-z][A-Za-z0-9]*)?)*$"#, options: .regularExpression) != nil
    }

    static func latexDefinition(_ name: String, _ value: String) -> String {
        if let h = hex(value) { return "\\definecolor{\(name)}{HTML}{\(h)}" }
        return "\\colorlet{\(name)}{\(value)}"
    }

    static func color(_ s: String) -> Color {
        if let h = hex(s) ?? baseNames[s.lowercased()] ?? baseNames[s.lowercased().components(separatedBy: "!").first ?? ""] {
            let v = UInt32(h, radix: 16) ?? 0
            return Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                         blue: Double(v & 0xFF) / 255)
        }
        return .gray
    }

    static func string(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "#000000" }
        func b(_ x: CGFloat) -> Int { max(0, min(255, Int((x * 255).rounded()))) }
        return String(format: "#%02X%02X%02X", b(n.redComponent), b(n.greenComponent), b(n.blueComponent))
    }
}

struct ColorTheme: Identifiable {
    let name: String
    let foreground: String
    let background: String
    let functions: String
    var id: String { name }

    static let all = [
        ColorTheme(name: "Paper", foreground: "#000000", background: "#FFFFFF", functions: ""),
        ColorTheme(name: "Night", foreground: "#F2F2F2", background: "#1C1C1E", functions: "#7FB2FF"),
        ColorTheme(name: "Sepia", foreground: "#3B2F25", background: "#F4ECD8", functions: "#8A4B1C"),
        ColorTheme(name: "Chalkboard", foreground: "#F5F5EE", background: "#2E3B32", functions: "#F2D16B"),
        ColorTheme(name: "Blueprint", foreground: "#FFFFFF", background: "#1D4E89", functions: "#A8D8FF"),
        ColorTheme(name: "Ink", foreground: "#1A3A8A", background: "#FFFFFF", functions: "#B0242C"),
    ]

    func matches(_ c: StyleConfig.Colors) -> Bool {
        ColorValue.hex(c.foreground) == ColorValue.hex(foreground)
            && ColorValue.hex(c.background) == ColorValue.hex(background)
            && (ColorValue.hex(c.functions) ?? "") == (ColorValue.hex(functions) ?? "")
    }
}
