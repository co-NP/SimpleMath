import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView(columnVisibility: $model.sidebarVisibility) {
            LibrarySidebar(library: model.library)
        } detail: {
            VSplitView {
                EditorPane()
                    .frame(minHeight: 110, idealHeight: 190)
                PreviewPane()
                    .frame(minHeight: 180, maxHeight: .infinity)
                    .layoutPriority(1)
            }
            .toolbar { toolbar }
        }
        .toolbar(removing: .title)
        .onAppear { SelfTest.openSettings = { openSettings() } }
        .sheet(isPresented: $model.showLog) { LogSheet(log: model.error?.log ?? "") }
        .alert("Export failed", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alert ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Input", selection: $model.style.mode) {
                ForEach(InputMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Math: typeset as display math (\\\\ for new lines, & to align). Text: a LaTeX document body.")
        }

        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.showStylePopover.toggle() } label: {
                Label("Style", systemImage: "textformat")
                    .labelStyle(.titleAndIcon)
            }
            .help("Font, layout and theme")
            .popover(isPresented: $model.showStylePopover, arrowEdge: .bottom) {
                StylePopover().environmentObject(model)
            }

            Button(action: model.copyToClipboard) {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .help("Copy the image as PDF and PNG (⇧⌘C)")
            .disabled(model.pdfData == nil)

            Menu {
                ForEach(AppModel.ExportFormat.allCases) { f in
                    Button("\(f.title)…") { model.export(f) }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .help("Export as PDF, PNG, SVG or EPS")
            .disabled(model.pdfData == nil)

            Button { openSettings() } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings (⌘,)")
        }
    }
}

/// The formula editor with its error strip underneath.
private struct EditorPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TeXEditor(text: $model.source, fontSize: 15,
                      errorLine: model.errorLine(in: .formula), errorToken: model.errorToken,
                      extraCompletions: CompletionCatalog.userItems(from: model.macros))
                .overlay(alignment: .topLeading) {
                    if model.source.isEmpty {
                        Text("Type LaTeX, e.g. \\int_0^1 x^2 \\, dx  —  type \\ for suggestions")
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 34 + 10)
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                    }
                }
            if let error = model.error {
                ErrorStrip(error: error)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !model.configIssues.isEmpty {
                ConfigStrip(issues: model.configIssues)
            }
        }
        .animation(.snappy(duration: 0.18), value: model.error)
    }
}

private struct ErrorStrip: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    let error: RenderError

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            if let location = error.location {
                Text(location).fontWeight(.semibold)
            }
            Text(error.message).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 8)
            if let region = error.region, region != .formula {
                Button("Open \(region.title)") {
                    SettingsTab.select(region)
                    openSettings()
                }
                .controlSize(.small)
            }
            if !error.log.isEmpty {
                Button("Log") { model.showLog = true }.controlSize(.small)
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08))
        .overlay(alignment: .top) { Divider() }
    }
}

private struct ConfigStrip: View {
    @EnvironmentObject var model: AppModel
    let issues: [String]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("settings.json").fontWeight(.semibold)
            Text(issues.joined(separator: "  ·  ")).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 8)
            Button("Edit") { model.editConfigFile(ConfigFiles.settings) }.controlSize(.small)
            Button { model.dismissConfigIssues() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Dismiss")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.yellow.opacity(0.10))
        .overlay(alignment: .top) { Divider() }
    }
}

private struct LogSheet: View {
    let log: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(log)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            Divider()
            HStack {
                Text("TeX log").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 680, height: 480)
    }
}
