import AppKit
import SwiftUI

struct CompletionItem: Identifiable, Hashable {
    let command: String      // "\alpha", "\left(", "\begin{pmatrix}"
    let preview: String      // "α"
    let category: String
    let snippet: String      // text to insert; "$0" marks where the cursor goes
    var id: String { command }

    /// Letters used for matching what was typed after the backslash.
    var key: Substring { command.dropFirst() }
}

/// Built-in LaTeX commands with Unicode previews. One line per item: command ¦ preview ¦ snippet ("#" starts a category).
enum CompletionCatalog {
    static let builtIn: [CompletionItem] = {
        var items: [CompletionItem] = []
        var category = ""
        for raw in table.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") { category = String(line.dropFirst()).trimmingCharacters(in: .whitespaces); continue }
            let parts = line.components(separatedBy: " ¦ ")
            let command = parts[0]
            let preview = parts.count > 1 ? parts[1] : ""
            let snippet = parts.count > 2 ? parts[2].replacingOccurrences(of: "⏎", with: "\n") : command
            items.append(CompletionItem(command: command, preview: preview, category: category, snippet: snippet))
        }
        return items
    }()

    /// Commands defined in the user's macros (\newcommand, \DeclareMathOperator, \DeclarePairedDelimiter, \def).
    static func userItems(from macros: String) -> [CompletionItem] {
        let pattern = #"\\(?:newcommand|renewcommand|providecommand|DeclareMathOperator|DeclarePairedDelimiter|NewDocumentCommand|def)\*?\s*\{?\\([A-Za-z]+)\}?(?:\[(\d)\])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = macros as NSString
        var seen = Set<String>()
        var items: [CompletionItem] = []
        for m in regex.matches(in: macros, range: NSRange(location: 0, length: ns.length)) {
            let name = "\\" + ns.substring(with: m.range(at: 1))
            guard seen.insert(name).inserted else { continue }
            let args = m.range(at: 2).location != NSNotFound ? Int(ns.substring(with: m.range(at: 2))) ?? 0 : 0
            let snippet = args > 0 ? name + "{$0}" + String(repeating: "{}", count: args - 1) : name
            items.append(CompletionItem(command: name, preview: "", category: "Your macro", snippet: snippet))
        }
        return items
    }

    static func matches(_ prefix: String, in items: [CompletionItem], limit: Int = 60) -> [CompletionItem] {
        guard !prefix.isEmpty else { return [] }
        let lower = prefix.lowercased()
        var exact: [CompletionItem] = [], prefixed: [CompletionItem] = [], loose: [CompletionItem] = []
        for item in items {
            let key = item.key
            if key == prefix[...] { exact.append(item) }
            else if key.hasPrefix(prefix) { prefixed.append(item) }
            else if key.lowercased().hasPrefix(lower) { loose.append(item) }
        }
        prefixed.sort { $0.key.count < $1.key.count }
        loose.sort { $0.key.count < $1.key.count }
        return Array((exact + prefixed + loose).prefix(limit))
    }

    private static let table = #"""
    # Greek
    \alpha ¦ α
    \beta ¦ β
    \gamma ¦ γ
    \delta ¦ δ
    \epsilon ¦ ϵ
    \varepsilon ¦ ε
    \zeta ¦ ζ
    \eta ¦ η
    \theta ¦ θ
    \vartheta ¦ ϑ
    \iota ¦ ι
    \kappa ¦ κ
    \lambda ¦ λ
    \mu ¦ μ
    \nu ¦ ν
    \xi ¦ ξ
    \pi ¦ π
    \varpi ¦ ϖ
    \rho ¦ ρ
    \varrho ¦ ϱ
    \sigma ¦ σ
    \varsigma ¦ ς
    \tau ¦ τ
    \upsilon ¦ υ
    \phi ¦ ϕ
    \varphi ¦ φ
    \chi ¦ χ
    \psi ¦ ψ
    \omega ¦ ω
    \Gamma ¦ Γ
    \Delta ¦ Δ
    \Theta ¦ Θ
    \Lambda ¦ Λ
    \Xi ¦ Ξ
    \Pi ¦ Π
    \Sigma ¦ Σ
    \Upsilon ¦ Υ
    \Phi ¦ Φ
    \Psi ¦ Ψ
    \Omega ¦ Ω
    # Structure
    \frac ¦ a⁄b ¦ \frac{$0}{}
    \dfrac ¦ a⁄b ¦ \dfrac{$0}{}
    \tfrac ¦ a⁄b ¦ \tfrac{$0}{}
    \sqrt ¦ √ ¦ \sqrt{$0}
    \sqrt[] ¦ ∛ ¦ \sqrt[$0]{}
    \binom ¦ (ⁿₖ) ¦ \binom{$0}{}
    \overline ¦ x̅ ¦ \overline{$0}
    \underline ¦ x̲ ¦ \underline{$0}
    \overbrace ¦ ⏞ ¦ \overbrace{$0}^{}
    \underbrace ¦ ⏟ ¦ \underbrace{$0}_{}
    \overset ¦ ˣ= ¦ \overset{$0}{}
    \underset ¦ =ₓ ¦ \underset{$0}{}
    \stackrel ¦ ˣ= ¦ \stackrel{$0}{}
    \boxed ¦ ▭ ¦ \boxed{$0}
    \cancel ¦ ⧸ ¦ \cancel{$0}
    \text ¦ Abc ¦ \text{$0}
    \operatorname ¦ op ¦ \operatorname{$0}
    \xrightarrow ¦ ⟶ ¦ \xrightarrow{$0}
    \substack ¦ ⋮ ¦ \substack{$0}
    # Accent
    \hat ¦ x̂ ¦ \hat{$0}
    \widehat ¦ x̂ ¦ \widehat{$0}
    \bar ¦ x̄ ¦ \bar{$0}
    \vec ¦ x⃗ ¦ \vec{$0}
    \dot ¦ ẋ ¦ \dot{$0}
    \ddot ¦ ẍ ¦ \ddot{$0}
    \tilde ¦ x̃ ¦ \tilde{$0}
    \widetilde ¦ x̃ ¦ \widetilde{$0}
    \check ¦ x̌ ¦ \check{$0}
    \acute ¦ x́ ¦ \acute{$0}
    \grave ¦ x̀ ¦ \grave{$0}
    \breve ¦ x̆ ¦ \breve{$0}
    # Font
    \mathbb ¦ ℝ ¦ \mathbb{$0}
    \mathcal ¦ 𝒜 ¦ \mathcal{$0}
    \mathscr ¦ 𝒜 ¦ \mathscr{$0}
    \mathfrak ¦ 𝔄 ¦ \mathfrak{$0}
    \mathrm ¦ A ¦ \mathrm{$0}
    \mathbf ¦ 𝐀 ¦ \mathbf{$0}
    \mathit ¦ 𝐴 ¦ \mathit{$0}
    \mathsf ¦ 𝖠 ¦ \mathsf{$0}
    \mathtt ¦ 𝙰 ¦ \mathtt{$0}
    \boldsymbol ¦ 𝜶 ¦ \boldsymbol{$0}
    \bm ¦ 𝜶 ¦ \bm{$0}
    \textbf ¦ 𝐀 ¦ \textbf{$0}
    \textit ¦ 𝐴 ¦ \textit{$0}
    # Big operator
    \sum ¦ ∑
    \prod ¦ ∏
    \coprod ¦ ∐
    \int ¦ ∫
    \iint ¦ ∬
    \iiint ¦ ∭
    \oint ¦ ∮
    \bigcup ¦ ⋃
    \bigcap ¦ ⋂
    \bigoplus ¦ ⨁
    \bigotimes ¦ ⨂
    \bigodot ¦ ⨀
    \bigvee ¦ ⋁
    \bigwedge ¦ ⋀
    \bigsqcup ¦ ⨆
    # Function
    \sin ¦ sin
    \cos ¦ cos
    \tan ¦ tan
    \cot ¦ cot
    \sec ¦ sec
    \csc ¦ csc
    \arcsin ¦ arcsin
    \arccos ¦ arccos
    \arctan ¦ arctan
    \sinh ¦ sinh
    \cosh ¦ cosh
    \tanh ¦ tanh
    \coth ¦ coth
    \log ¦ log
    \ln ¦ ln
    \lg ¦ lg
    \exp ¦ exp
    \lim ¦ lim
    \limsup ¦ lim sup
    \liminf ¦ lim inf
    \max ¦ max
    \min ¦ min
    \sup ¦ sup
    \inf ¦ inf
    \det ¦ det
    \dim ¦ dim
    \ker ¦ ker
    \deg ¦ deg
    \gcd ¦ gcd
    \arg ¦ arg
    \Pr ¦ Pr
    \hom ¦ hom
    \bmod ¦ mod
    \pmod ¦ (mod) ¦ \pmod{$0}
    # Binary operator
    \pm ¦ ±
    \mp ¦ ∓
    \times ¦ ×
    \div ¦ ÷
    \cdot ¦ ⋅
    \ast ¦ ∗
    \star ¦ ⋆
    \circ ¦ ∘
    \bullet ¦ ∙
    \oplus ¦ ⊕
    \ominus ¦ ⊖
    \otimes ¦ ⊗
    \oslash ¦ ⊘
    \odot ¦ ⊙
    \cup ¦ ∪
    \cap ¦ ∩
    \sqcup ¦ ⊔
    \sqcap ¦ ⊓
    \setminus ¦ ∖
    \wedge ¦ ∧
    \vee ¦ ∨
    \land ¦ ∧
    \lor ¦ ∨
    \dagger ¦ †
    \wr ¦ ≀
    # Relation
    \leq ¦ ≤
    \le ¦ ≤
    \geq ¦ ≥
    \ge ¦ ≥
    \neq ¦ ≠
    \ne ¦ ≠
    \approx ¦ ≈
    \equiv ¦ ≡
    \sim ¦ ∼
    \simeq ¦ ≃
    \cong ¦ ≅
    \propto ¦ ∝
    \ll ¦ ≪
    \gg ¦ ≫
    \leqslant ¦ ⩽
    \geqslant ¦ ⩾
    \prec ¦ ≺
    \succ ¦ ≻
    \preceq ¦ ⪯
    \succeq ¦ ⪰
    \subset ¦ ⊂
    \supset ¦ ⊃
    \subseteq ¦ ⊆
    \supseteq ¦ ⊇
    \subsetneq ¦ ⊊
    \in ¦ ∈
    \notin ¦ ∉
    \ni ¦ ∋
    \mid ¦ ∣
    \nmid ¦ ∤
    \parallel ¦ ∥
    \perp ¦ ⊥
    \vdash ¦ ⊢
    \models ¦ ⊨
    \coloneqq ¦ ≔
    \doteq ¦ ≐
    \asymp ¦ ≍
    # Arrow
    \to ¦ →
    \rightarrow ¦ →
    \leftarrow ¦ ←
    \gets ¦ ←
    \leftrightarrow ¦ ↔
    \Rightarrow ¦ ⇒
    \Leftarrow ¦ ⇐
    \Leftrightarrow ¦ ⇔
    \implies ¦ ⟹
    \impliedby ¦ ⟸
    \iff ¦ ⟺
    \mapsto ¦ ↦
    \longrightarrow ¦ ⟶
    \longleftarrow ¦ ⟵
    \longmapsto ¦ ⟼
    \Longrightarrow ¦ ⟹
    \uparrow ¦ ↑
    \downarrow ¦ ↓
    \updownarrow ¦ ↕
    \Uparrow ¦ ⇑
    \Downarrow ¦ ⇓
    \nearrow ¦ ↗
    \searrow ¦ ↘
    \swarrow ¦ ↙
    \nwarrow ¦ ↖
    \hookrightarrow ¦ ↪
    \hookleftarrow ¦ ↩
    \rightharpoonup ¦ ⇀
    \rightleftharpoons ¦ ⇌
    \leadsto ¦ ⇝
    # Symbol
    \infty ¦ ∞
    \partial ¦ ∂
    \nabla ¦ ∇
    \forall ¦ ∀
    \exists ¦ ∃
    \nexists ¦ ∄
    \emptyset ¦ ∅
    \varnothing ¦ ∅
    \neg ¦ ¬
    \aleph ¦ ℵ
    \hbar ¦ ℏ
    \ell ¦ ℓ
    \Re ¦ ℜ
    \Im ¦ ℑ
    \wp ¦ ℘
    \angle ¦ ∠
    \triangle ¦ △
    \square ¦ □
    \prime ¦ ′
    \degree ¦ °
    \ldots ¦ …
    \cdots ¦ ⋯
    \vdots ¦ ⋮
    \ddots ¦ ⋱
    \dots ¦ …
    \therefore ¦ ∴
    \because ¦ ∵
    \top ¦ ⊤
    \bot ¦ ⊥
    \checkmark ¦ ✓
    \clubsuit ¦ ♣
    \diamond ¦ ⋄
    # Delimiter
    \left( ¦ ( ) ¦ \left( $0 \right)
    \left[ ¦ [ ] ¦ \left[ $0 \right]
    \left\{ ¦ { } ¦ \left\{ $0 \right\}
    \left| ¦ | | ¦ \left| $0 \right|
    \left\lVert ¦ ‖ ‖ ¦ \left\lVert $0 \right\rVert
    \left\langle ¦ ⟨ ⟩ ¦ \left\langle $0 \right\rangle
    \left\lfloor ¦ ⌊ ⌋ ¦ \left\lfloor $0 \right\rfloor
    \left\lceil ¦ ⌈ ⌉ ¦ \left\lceil $0 \right\rceil
    \left. ¦ . | ¦ \left. $0 \right|
    \right ¦ ) ¦ \right
    \langle ¦ ⟨
    \rangle ¦ ⟩
    \lfloor ¦ ⌊
    \rfloor ¦ ⌋
    \lceil ¦ ⌈
    \rceil ¦ ⌉
    \lvert ¦ |
    \rvert ¦ |
    \lVert ¦ ‖
    \rVert ¦ ‖
    \bigl ¦ ( ¦ \bigl
    \bigr ¦ ) ¦ \bigr
    \Bigl ¦ ( ¦ \Bigl
    \Bigr ¦ ) ¦ \Bigr
    \biggl ¦ ( ¦ \biggl
    \biggr ¦ ) ¦ \biggr
    # Environment
    \begin{pmatrix} ¦ (⋯) ¦ \begin{pmatrix}⏎  $0⏎\end{pmatrix}
    \begin{bmatrix} ¦ [⋯] ¦ \begin{bmatrix}⏎  $0⏎\end{bmatrix}
    \begin{vmatrix} ¦ |⋯| ¦ \begin{vmatrix}⏎  $0⏎\end{vmatrix}
    \begin{Bmatrix} ¦ {⋯} ¦ \begin{Bmatrix}⏎  $0⏎\end{Bmatrix}
    \begin{matrix} ¦ ⋯ ¦ \begin{matrix}⏎  $0⏎\end{matrix}
    \begin{smallmatrix} ¦ ⋯ ¦ \begin{smallmatrix}⏎  $0⏎\end{smallmatrix}
    \begin{cases} ¦ { ¦ \begin{cases}⏎  $0 & \text{if } \\⏎  & \text{otherwise}⏎\end{cases}
    \begin{aligned} ¦ = ¦ \begin{aligned}⏎  $0 &= \\⏎  &=⏎\end{aligned}
    \begin{align*} ¦ = ¦ \begin{align*}⏎  $0 &= \\⏎  &=⏎\end{align*}
    \begin{gathered} ¦ ≡ ¦ \begin{gathered}⏎  $0⏎\end{gathered}
    \begin{array} ¦ ⊞ ¦ \begin{array}{$0}⏎  ⏎\end{array}
    \begin{split} ¦ = ¦ \begin{split}⏎  $0⏎\end{split}
    \begin{tikzpicture} ¦ ✎ ¦ \begin{tikzpicture}⏎  $0⏎\end{tikzpicture}
    # Spacing
    \quad ¦ ␣␣
    \qquad ¦ ␣␣␣␣
    \, ¦ ␣ ¦ \,
    \; ¦ ␣ ¦ \;
    \! ¦ ⌫ ¦ \!
    \hspace ¦ ↔ ¦ \hspace{$0}
    # Units (siunitx)
    \qty ¦ 3 m ¦ \qty{$0}{}
    \num ¦ 1.5 ¦ \num{$0}
    \unit ¦ m/s ¦ \unit{$0}
    # Preamble
    \usepackage ¦ 📦 ¦ \usepackage{$0}
    \newcommand ¦ ⌘ ¦ \newcommand{\$0}{}
    \renewcommand ¦ ⌘ ¦ \renewcommand{\$0}{}
    \DeclareMathOperator ¦ op ¦ \DeclareMathOperator{\$0}{}
    \DeclarePairedDelimiter ¦ ( ) ¦ \DeclarePairedDelimiter{\$0}{}{}
    """#
}

/// State shown by the completion popup.
@MainActor
final class CompletionState: ObservableObject {
    @Published var items: [CompletionItem] = []
    @Published var selected = 0
    var onAccept: ((CompletionItem) -> Void)?
}

/// A borderless, non-activating panel below the caret. It never takes focus from the text view.
@MainActor
final class CompletionPanel {
    let state = CompletionState()
    private var panel: NSPanel?
    static let rowHeight: CGFloat = 26
    static let width: CGFloat = 340

    var isVisible: Bool { panel?.isVisible == true }

    func show(items: [CompletionItem], below caret: NSRect, in parent: NSWindow) {
        let keepSelection = state.items.first?.id == items.first?.id ? state.selected : 0
        state.items = items
        state.selected = min(keepSelection, items.count - 1)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let height = CGFloat(min(items.count, 8)) * Self.rowHeight + 8 + 26
        var origin = NSPoint(x: caret.minX - 34, y: caret.minY - height - 4)
        if let screen = parent.screen?.visibleFrame, origin.y < screen.minY {
            origin.y = caret.maxY + 4 // not enough room below: show above the line
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: Self.width, height: height)), display: true)
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        state.items = []
    }

    func move(_ delta: Int) {
        guard !state.items.isEmpty else { return }
        state.selected = (state.selected + delta + state.items.count) % state.items.count
    }

    var current: CompletionItem? {
        state.items.indices.contains(state.selected) ? state.items[state.selected] : nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = true
        panel.contentView = NSHostingView(rootView: CompletionList(state: state))
        return panel
    }
}

private struct CompletionList: View {
    @ObservedObject var state: CompletionState

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                            row(item, selected: index == state.selected)
                                .id(index)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    state.selected = index
                                    state.onAccept?(item)
                                }
                        }
                    }
                    .padding(4)
                }
                .onChange(of: state.selected) { _, i in proxy.scrollTo(i) }
            }
            Divider()
            HStack(spacing: 10) {
                Text("↑↓ choose").foregroundStyle(.secondary)
                Text("⏎ insert").foregroundStyle(.secondary)
                Text("esc dismiss").foregroundStyle(.secondary)
                Spacer()
                if let item = state.items.indices.contains(state.selected) ? state.items[state.selected] : nil {
                    Text(item.category).foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 10)
            .frame(height: 25)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.separator))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func row(_ item: CompletionItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Text(item.preview.isEmpty ? "ƒ" : item.preview)
                .font(.system(size: 15, design: .serif))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: 44)
                .foregroundStyle(selected ? .white : .primary)
            Text(item.command)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(selected ? .white : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if item.category == "Your macro" {
                Image(systemName: "person.fill").font(.system(size: 9))
                    .foregroundStyle(selected ? .white.opacity(0.8) : .secondary)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: CompletionPanel.rowHeight)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
