import SwiftUI

enum SettingsTab: String {
    case general, style, colors, macros, preamble

    static let key = "settingsTab"

    static func select(_ region: SourceRegion) {
        let tab: SettingsTab = switch region {
        case .macros: .macros
        case .preamble: .preamble
        default: .style
        }
        UserDefaults.standard.set(tab.rawValue, forKey: key)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.style

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            StyleSettings()
                .tabItem { Label("Style", systemImage: "textformat") }
                .tag(SettingsTab.style)
            ColorSettings()
                .tabItem { Label("Colors", systemImage: "paintpalette") }
                .tag(SettingsTab.colors)
            CodeSettings(region: .macros)
                .tabItem { Label("Macros", systemImage: "curlybraces") }
                .tag(SettingsTab.macros)
            CodeSettings(region: .preamble)
                .tabItem { Label("Preamble", systemImage: "shippingbox") }
                .tag(SettingsTab.preamble)
        }
        .frame(width: 580)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Typesetting") {
                Picker("Engine", selection: $model.style.engine) {
                    ForEach(Engine.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Input", selection: $model.style.mode) {
                    ForEach(InputMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("TeX folder", text: $model.style.texPath, prompt: Text("Automatic"))
                LabeledContent("Found") {
                    if let found = model.detectedTeXFolder {
                        Label(found, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Label("\(model.style.engine.rawValue) not found", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                }
                .font(.callout)
            }

            QuickEntrySettings()

            Section("Export") {
                Picker("PNG resolution", selection: $model.style.pngScale) {
                    ForEach(StyleConfig.pngScales, id: \.self) { Text("\($0)×  ·  \($0 * 72) dpi").tag($0) }
                }
            }

            Section {
                LabeledContent("Folder") {
                    Text(ConfigFiles.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .foregroundStyle(.secondary).textSelection(.enabled).truncationMode(.middle).lineLimit(1)
                }
                HStack {
                    Button("Edit settings.json") { model.editConfigFile(ConfigFiles.settings) }
                    Button("Show in Finder") { model.openConfigFolder() }
                    Spacer()
                    Button("Restore Defaults", role: .destructive) { model.restoreDefaultSettings() }
                }
            } header: {
                Text("Configuration Files")
            } footer: {
                Text("settings.json, macros.tex and preamble.tex. Edits made in another editor apply immediately.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 760)
    }
}

// MARK: - Style

private struct StyleSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Fonts") {
                Picker("Math font", selection: $model.style.mathFont) {
                    ForEach(MathFont.allCases) { Text($0.title).tag($0) }
                }
                Picker("Text within math", selection: $model.style.textFont) {
                    ForEach(TextFont.allCases) { Text($0.title).tag($0) }
                }
                Picker("Size", selection: $model.style.fontSize) {
                    ForEach(StyleConfig.fontSizes, id: \.self) { Text("\($0) pt").tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section("Layout") {
                Toggle("Display style", isOn: $model.style.displayStyle)
                    .help("Off: inline (text) style with smaller fractions and limits beside operators")
                PointSlider(title: "Line spacing", value: $model.style.rowSpacing, range: 0...20)
                PointSlider(title: "Margin", value: $model.style.padding, range: 0...30)
            }

            Section("Frame") {
                Toggle("Boxed formula", isOn: $model.style.boxed)
                PointSlider(title: "Inner padding", value: $model.style.boxPadding, range: 0...20)
                    .disabled(!model.style.boxed)
                PointSlider(title: "Line width", value: $model.style.boxRule, range: 0.1...3, step: 0.1)
                    .disabled(!model.style.boxed)
            }
        }
        .formStyle(.grouped)
        .frame(height: 610)
    }
}

private struct PointSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 0.5

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range, step: step).frame(maxWidth: 220)
                Text(String(format: step < 0.5 ? "%.1f pt" : "%.1f pt", value))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            }
        }
    }
}

// MARK: - Colors

private struct ColorSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Themes") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(ColorTheme.all) { theme in
                        ThemeSwatch(theme: theme, selected: theme.matches(model.style.colors)) { model.apply(theme) }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Colors") {
                ColorPicker("Foreground", selection: color(\.foreground), supportsOpacity: false)
                ColorPicker("Background", selection: color(\.background), supportsOpacity: false)
                    .disabled(model.style.transparentBackground)
                Toggle("Transparent background", isOn: $model.style.transparentBackground)
                OptionalColor(title: "Function names", detail: "\\sin, \\log, \\lim, \\operatorname…",
                              value: $model.style.colors.functions, suggested: "#1F5FD6")
                OptionalColor(title: "Frame", detail: "Used when the formula is boxed",
                              value: $model.style.colors.box, suggested: "#B0242C")
            }
        }
        .formStyle(.grouped)
        .frame(height: 640)
    }

    private func color(_ key: WritableKeyPath<StyleConfig.Colors, String>) -> Binding<Color> {
        Binding(get: { ColorValue.color(model.style.colors[keyPath: key]) },
                set: { model.style.colors[keyPath: key] = ColorValue.string($0) })
    }
}

/// A colour that can be "same as foreground" (empty string).
private struct OptionalColor: View {
    let title: String
    let detail: String
    @Binding var value: String
    let suggested: String

    var body: some View {
        LabeledContent {
            HStack {
                if !value.isEmpty {
                    ColorPicker("", selection: Binding(get: { ColorValue.color(value) },
                                                       set: { value = ColorValue.string($0) }),
                                supportsOpacity: false)
                    .labelsHidden()
                }
                Toggle("", isOn: Binding(get: { !value.isEmpty }, set: { value = $0 ? suggested : "" }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        } label: {
            Text(title)
            Text(value.isEmpty ? "Same as foreground" : detail)
        }
    }
}

struct ThemeSwatch: View {
    let theme: ColorTheme
    let selected: Bool
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: compact ? 3 : 6) {
                HStack(spacing: 0) {
                    Text("sin").foregroundStyle(ColorValue.color(theme.functions.isEmpty ? theme.foreground : theme.functions))
                    Text(" x² + ∑").foregroundStyle(ColorValue.color(theme.foreground))
                }
                .font(.system(size: compact ? 12 : 15, design: .serif).italic())
                .frame(maxWidth: .infinity, minHeight: compact ? 30 : 44)
                .background(ColorValue.color(theme.background), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2.5 : 1))
                Text(theme.name).font(compact ? .caption2 : .caption).foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Macros / Preamble

private struct CodeSettings: View {
    @EnvironmentObject var model: AppModel
    let region: SourceRegion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(intro).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            TeXEditor(text: binding, fontSize: 12.5, errorLine: model.errorLine(in: region))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.separator))

            if let error = model.error, error.region == region {
                Label("Line \(error.line.map(String.init) ?? "?"): \(error.message)", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red).lineLimit(2)
            }

            HStack {
                Button("Open \(fileURL.lastPathComponent)") { model.editConfigFile(fileURL) }
                Spacer()
                Button("Restore Defaults") { binding.wrappedValue = defaultText }
            }
        }
        .padding(20)
        .frame(height: 520)
    }

    private var binding: Binding<String> { region == .macros ? $model.macros : $model.preamble }
    private var fileURL: URL { region == .macros ? ConfigFiles.macros : ConfigFiles.preamble }
    private var defaultText: String { region == .macros ? TeXDocument.defaultMacros : TeXDocument.defaultPreamble }
    private var intro: String {
        region == .macros
            ? "Definitions available in every formula: \\newcommand, \\DeclareMathOperator, \\DeclarePairedDelimiter, …"
            : "Packages loaded for every formula. Any package installed in your TeX distribution can be used. xcolor and amsmath are always loaded; the math font is set in Style."
    }
}

private struct QuickEntrySettings: View {
    @ObservedObject var hotKey = HotKeyCenter.shared
    @AppStorage(MenuBarSettings.key) private var showMenuBarIcon = true

    var body: some View {
        Section {
            LabeledContent("Shortcut") {
                HStack(spacing: 8) {
                    if !hotKey.isRegistered && !hotKey.isRecording {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .help("Another app is using this shortcut. Choose a different one.")
                    }
                    Button {
                        hotKey.isRecording ? hotKey.stopRecording() : hotKey.startRecording()
                    } label: {
                        Text(hotKey.isRecording ? "Press keys…" : hotKey.shortcut.display)
                            .font(.system(.body, design: .rounded).weight(.medium))
                            .frame(minWidth: 90)
                    }
                    .help("Click, then press the new shortcut (Esc cancels)")
                    if hotKey.shortcut != .default {
                        Button("Reset") { hotKey.resetToDefault() }.controlSize(.small)
                    }
                }
            }
            Toggle("Show in menu bar", isOn: $showMenuBarIcon)
            Button("Open Quick Entry") { QuickEntryController.shared.show() }
        } header: {
            Text("Quick Entry")
        } footer: {
            Text("Press the shortcut anywhere to type a formula; ⏎ copies the image and you can paste it straight into Keynote, Mail or Pages. With the menu-bar icon on, SimpleMath keeps running after you close its window.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
