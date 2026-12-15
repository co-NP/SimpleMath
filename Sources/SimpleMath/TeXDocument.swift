import Foundation

/// Everything that influences the compiled output.
struct RenderSettings: Hashable, Sendable {
    var source: String
    var preamble: String
    var macros: String
    var style: StyleConfig
}

/// Which text the user wrote a given line of the generated file in.
enum SourceRegion: String, Sendable {
    case formula, macros, preamble, settings

    var title: String {
        switch self {
        case .formula: "Formula"
        case .macros: "Macros"
        case .preamble: "Preamble"
        case .settings: "Settings"
        }
    }
}

/// The generated .tex file plus a map from its line numbers back to what the user typed.
struct TeXDocument {
    let text: String
    let preambleLines: Range<Int>
    let macroLines: Range<Int>
    let bodyLines: Range<Int>

    static let defaultPreamble = """
    % Loaded after the math font chosen in Settings. Any installed package works.
    \\usepackage{amssymb,amsfonts,mathtools}
    \\usepackage{bm}
    \\usepackage{mathrsfs}
    \\usepackage{esint}
    \\usepackage{cancel}
    \\usepackage{siunitx}
    """

    static let defaultMacros = """
    % Your macros, available in every formula.
    \\newcommand{\\R}{\\mathbb{R}}
    \\newcommand{\\N}{\\mathbb{N}}
    \\newcommand{\\Z}{\\mathbb{Z}}
    \\newcommand{\\C}{\\mathbb{C}}
    \\newcommand{\\dd}{\\mathop{}\\!\\mathrm{d}}
    \\DeclareMathOperator{\\tr}{tr}
    \\DeclarePairedDelimiter{\\abs}{\\lvert}{\\rvert}
    \\DeclarePairedDelimiter{\\norm}{\\lVert}{\\rVert}
    """

    static func build(_ s: RenderSettings) -> TeXDocument {
        let st = s.style
        var lines: [String] = []
        @discardableResult
        func add(_ chunk: String) -> Range<Int> {
            let start = lines.count + 1
            lines += chunk.components(separatedBy: "\n")
            return start..<(lines.count + 1)
        }
        func pt(_ v: Double) -> String { String(format: "%.2fpt", v) }

        let transparent = st.transparentBackground
        let functions = st.colors.functions.trimmingCharacters(in: .whitespaces)
        let box = st.colors.box.trimmingCharacters(in: .whitespaces)

        // Class, colours, fonts. Errors on these lines are reported as "Settings".
        var classOptions = "\(st.fontSize)pt,border=\(pt(st.padding))"
        if st.mode == .text { classOptions += ",varwidth=500mm" }
        add("\\documentclass[\(classOptions)]{standalone}")
        add("\\usepackage[dvipsnames,svgnames]{xcolor}")
        add("\\usepackage{amsmath}")
        if !st.mathFont.packages.isEmpty { add(st.mathFont.packages) }
        if st.mathFont.providesAMSSymbols {
            add("\\makeatletter\\@namedef{ver@amssymb.sty}{}\\@namedef{ver@amsfonts.sty}{}\\makeatother")
        }
        if let family = st.textFont.latex { add(family) }
        add(ColorValue.latexDefinition("smfg", st.colors.foreground))
        if !transparent { add(ColorValue.latexDefinition("smbg", st.colors.background)) }
        if !functions.isEmpty { add(ColorValue.latexDefinition("smop", functions)) }
        add(box.isEmpty ? "\\colorlet{smbox}{smfg}" : ColorValue.latexDefinition("smbox", box))

        let pre = add(s.preamble)

        if !functions.isEmpty {
            // Colour operator names (\sin, \lim, \operatorname, \DeclareMathOperator). The colour sits in a group
            // inside \mathop so the colour reset does not land between \mathop and \limits.
            add("\\makeatletter\\AtBeginDocument{\\DeclareRobustCommand{\\qopname}[3]{\\mathop{#1\\kern\\z@\\operator@font{\\color{smop}#3}}\\csname n#2limits@\\endcsname}}\\makeatother")
        }

        let mac = add(s.macros)

        add("\\begin{document}")
        add(transparent ? "%" : "\\pagecolor{smbg}%")
        add("\\color{smfg}\\setlength{\\jot}{\(pt(st.rowSpacing))}\\setlength{\\fboxsep}{\(pt(st.boxPadding))}\\setlength{\\fboxrule}{\(pt(st.boxRule))}%")

        let body: Range<Int>
        switch st.mode {
        case .math:
            // amsmath's gathered/aligned cells call \displaystyle by name, so rebinding it gives inline style.
            let mathStyle = st.displayStyle ? "\\displaystyle" : "\\textstyle\\let\\displaystyle\\textstyle"
            add("\\renewcommand{\\label}[1]{}\\def\\nonumber{}\\def\\notag{}%")
            add(st.boxed
                ? "${\\color{smbox}\\boxed{\\color{smfg}\(mathStyle)\\begin{gathered}%"
                : "$\(mathStyle)\\begin{gathered}%")
            body = add(MathBody.prepare(s.source))
            add(st.boxed ? "\\end{gathered}}}$%" : "\\end{gathered}$%")
        case .text:
            if st.boxed { add("{\\color{smbox}\\fbox{\\color{smfg}\\begin{varwidth}{500mm}%") }
            body = add(s.source)
            if st.boxed { add("\\end{varwidth}}}%") }
        }
        add("\\end{document}")

        return TeXDocument(text: lines.joined(separator: "\n") + "\n",
                           preambleLines: pre, macroLines: mac, bodyLines: body)
    }

    /// Maps a line of the generated file back to (region, line within that region).
    func locate(line: Int) -> (SourceRegion, Int?) {
        if bodyLines.contains(line) { return (.formula, line - bodyLines.lowerBound + 1) }
        if macroLines.contains(line) { return (.macros, line - macroLines.lowerBound + 1) }
        if preambleLines.contains(line) { return (.preamble, line - preambleLines.lowerBound + 1) }
        return (.settings, nil)
    }
}

/// Turns whatever the user typed into something that can live inside `$\displaystyle\begin{gathered} … \end{gathered}$`.
/// Line count is preserved so error line numbers stay meaningful.
enum MathBody {
    /// Display environments and the inner (box-producing) environment that replaces them.
    static let environmentMap: [String: String] = [
        "align": "aligned", "align*": "aligned",
        "flalign": "aligned", "flalign*": "aligned",
        "alignat": "alignedat", "alignat*": "alignedat",
        "gather": "gathered", "gather*": "gathered",
        "multline": "multlined", "multline*": "multlined",
        "equation": "", "equation*": "",
        "displaymath": "", "math": "",
    ]

    static func prepare(_ source: String) -> String {
        var text = source
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip \[ … \], $$ … $$ and $ … $ delimiters.
        for (open, close) in [("\\[", "\\]"), ("$$", "$$"), ("$", "$")] where trimmed.count > open.count + close.count
            && trimmed.hasPrefix(open) && trimmed.hasSuffix(close)
            && (open != "$" || trimmed.filter({ $0 == "$" }).count == 2) {
            text = replacingFirst(open, with: "", in: text)
            text = replacingLast(close, with: "", in: text)
            return removingBlankLines(text)
        }

        // Map display environments to their inner equivalents.
        if let match = trimmed.range(of: #"^\\begin\{([A-Za-z]+\*?)\}"#, options: .regularExpression) {
            let env = String(trimmed[match].dropFirst("\\begin{".count).dropLast())
            if let inner = environmentMap[env], trimmed.hasSuffix("\\end{\(env)}") {
                text = replacingFirst("\\begin{\(env)}", with: inner.isEmpty ? "" : "\\begin{\(inner)}", in: text)
                text = replacingLast("\\end{\(env)}", with: inner.isEmpty ? "" : "\\end{\(inner)}", in: text)
            }
        }
        return removingBlankLines(text)
    }

    /// Blank lines are paragraph breaks, which are illegal in math mode. A lone % keeps the line count.
    private static func removingBlankLines(_ s: String) -> String {
        s.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? "%" : $0 }
            .joined(separator: "\n")
    }

    private static func replacingFirst(_ target: String, with replacement: String, in s: String) -> String {
        guard let r = s.range(of: target) else { return s }
        return s.replacingCharacters(in: r, with: replacement)
    }

    private static func replacingLast(_ target: String, with replacement: String, in s: String) -> String {
        guard let r = s.range(of: target, options: .backwards) else { return s }
        return s.replacingCharacters(in: r, with: replacement)
    }
}
