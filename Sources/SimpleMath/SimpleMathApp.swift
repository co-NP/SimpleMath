import AppKit
import SwiftUI

@main
struct SimpleMathApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @AppStorage(MenuBarSettings.key) private var showMenuBarIcon = true

    var body: some Scene {
        Window("SimpleMath", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 780, minHeight: 480)
                .onAppear { SelfTest.startIfRequested(model) }
        }
        .defaultSize(width: 1100, height: 700)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands { AppCommands(model: model) }

        Settings {
            SettingsView()
                .environmentObject(model)
        }

        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarMenu(library: model.library).environmentObject(model)
        } label: {
            MenuBarLabel()
        }
    }
}

enum MenuBarSettings {
    static let key = "showMenuBarIcon"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With the menu-bar icon on, the app keeps running (and the quick-entry shortcut keeps working)
    /// after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !MenuBarSettings.isOn }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated {
            HotKeyCenter.shared.action = { QuickEntryController.shared.toggle() }
            HotKeyCenter.shared.start()
        }
    }

    /// Clicking the Dock icon with no window open brings the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { QuickEntryController.shared.showMainWindow() } }
        return true
    }
}

/// The menu-bar icon. Its label stays alive for the app's lifetime, so it is a reliable place to
/// capture `openWindow` for re-opening the main window from the quick-entry panel.
private struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "function")
            .onAppear { QuickEntryController.shared.openMainWindow = { openWindow(id: "main") } }
    }
}

private struct MenuBarMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var library: FormulaLibrary
    @ObservedObject var hotKey = HotKeyCenter.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Quick Entry…  \(hotKey.shortcut.display)") { QuickEntryController.shared.show() }
        Button("Open SimpleMath") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
        Divider()
        Text("Recent — click to copy image")
        ForEach(library.entries.prefix(6)) { entry in
            Button(String(entry.title.prefix(48))) { copy(entry) }
        }
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit SimpleMath") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func copy(_ entry: FormulaEntry) {
        guard let page = library.thumbnail(entry.id),
              let pdf = try? Data(contentsOf: ConfigFiles.folder.appendingPathComponent("Library/thumbnails/\(entry.id.uuidString).pdf"))
        else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.pdf, .png], owner: nil)
        pb.setData(pdf, forType: .pdf)
        if let png = AppModel.pngData(page: page, scale: CGFloat(model.style.pngScale)) { pb.setData(png, forType: .png) }
    }
}

struct AppCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Formula") { model.newFormula() }.keyboardShortcut("n")
            Button("Quick Entry…") { QuickEntryController.shared.show() }
            Button("Duplicate Formula") { if let id = model.currentID { model.duplicateFormula(id) } }
                .keyboardShortcut("d")
            Button("Star Formula") { if let id = model.currentID { model.library.toggleStar(id) } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Button("Open LaTeX…") { model.openSource() }.keyboardShortcut("o")
            Divider()
            Button("Save LaTeX Source…") { model.saveSource() }.keyboardShortcut("s")
            Button("Save Standalone Document…") { model.saveFullDocument() }.keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandGroup(after: .saveItem) {
            Divider()
            Menu("Export") {
                Button("PDF…") { model.export(.pdf) }.keyboardShortcut("e")
                Button("PNG…") { model.export(.png) }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("SVG…") { model.export(.svg) }
                Button("EPS…") { model.export(.eps) }
            }
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Rendered Image") { model.copyToClipboard() }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Copy LaTeX Source") { model.copySource() }.keyboardShortcut("c", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            Button("Zoom In") { model.zoomIn() }.keyboardShortcut("+")
            Button("Zoom In") { model.zoomIn() }.keyboardShortcut("=") // ⌘= without shift
            Button("Zoom Out") { model.zoomOut() }.keyboardShortcut("-")
            Button("Actual Size") { model.actualSize() }.keyboardShortcut("0")
            Button("Zoom to Fit") { model.zoomToFit() }.keyboardShortcut("9")
            Divider()
            Button("Style…") { model.showStylePopover.toggle() }.keyboardShortcut("t", modifiers: [.command, .option])
            Toggle("Fill Canvas with Background", isOn: $model.fillCanvas)
            Divider()
        }
        CommandMenu("Formula") {
            Button("Render Now") { model.forceRender() }.keyboardShortcut("r")
            Divider()
            Picker("Input", selection: $model.style.mode) {
                ForEach(InputMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Math Font", selection: $model.style.mathFont) {
                ForEach(MathFont.allCases) { Text($0.title).tag($0) }
            }
            Menu("Theme") {
                ForEach(ColorTheme.all) { t in Button(t.name) { model.apply(t) } }
            }
            Divider()
            Toggle("Display Style", isOn: $model.style.displayStyle).keyboardShortcut("d", modifiers: [.command, .option])
            Toggle("Boxed", isOn: $model.style.boxed).keyboardShortcut("b", modifiers: [.command, .option])
            Toggle("Transparent Background", isOn: $model.style.transparentBackground)
        }
    }
}
