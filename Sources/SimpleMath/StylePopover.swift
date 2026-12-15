import SwiftUI

/// Everyday style controls in one place, opened from the toolbar.
/// Colour wells live in Settings: a colour panel would dismiss this transient popover.
struct StylePopover: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings

    private static let functionColors: [(name: String, value: String)] = [
        ("Same as text", ""), ("Blue", "#1F5FD6"), ("Red", "#C62828"), ("Green", "#2E7D32"),
        ("Orange", "#E07A00"), ("Purple", "#7B3FB8"), ("Teal", "#00897B"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Typography") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        label("Math")
                        Picker("Math", selection: $model.style.mathFont) {
                            ForEach(MathFont.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        label("Text")
                        Picker("Text", selection: $model.style.textFont) {
                            ForEach(TextFont.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        label("Size")
                        Picker("Size", selection: $model.style.fontSize) {
                            ForEach(StyleConfig.fontSizes, id: \.self) { Text("\($0) pt").tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                    GridRow {
                        label("Style")
                        Picker("Style", selection: $model.style.displayStyle) {
                            Text("Display").tag(true)
                            Text("Inline").tag(false)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                }
                Toggle("Boxed formula", isOn: $model.style.boxed)
            }

            section("Theme") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(ColorTheme.all) { theme in
                        ThemeSwatch(theme: theme, selected: theme.matches(model.style.colors), compact: true) { model.apply(theme) }
                    }
                }
                LabeledContent("Functions") {
                    HStack(spacing: 6) {
                        ForEach(Self.functionColors, id: \.value) { option in
                            functionDot(option.name, option.value)
                        }
                    }
                }
                Toggle("Transparent background", isOn: $model.style.transparentBackground)
                Toggle("Fill canvas with background", isOn: $model.fillCanvas)
            }

            Divider()
            Button {
                model.showStylePopover = false
                UserDefaults.standard.set(SettingsTab.colors.rawValue, forKey: SettingsTab.key)
                openSettings()
            } label: {
                Label("Custom Colors and More…", systemImage: "gearshape")
            }
            .buttonStyle(.link)
        }
        .padding(16)
        .frame(width: 320)
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing).gridColumnAlignment(.trailing)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func functionDot(_ name: String, _ value: String) -> some View {
        let selected = (ColorValue.hex(model.style.colors.functions) ?? model.style.colors.functions) == (ColorValue.hex(value) ?? value)
        return Button {
            model.style.colors.functions = value
        } label: {
            ZStack {
                if value.isEmpty {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1)
                    Image(systemName: "slash.circle").font(.system(size: 9)).foregroundStyle(.secondary)
                } else {
                    Circle().fill(ColorValue.color(value))
                }
            }
            .frame(width: 16, height: 16)
            .padding(2)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(name)
    }
}
