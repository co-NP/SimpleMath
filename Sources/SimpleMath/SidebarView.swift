import SwiftUI

/// The formula library: starred and recent formulas, searchable, each with a thumbnail of its last render.
struct LibrarySidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var library: FormulaLibrary

    var body: some View {
        let items = library.filtered
        let starred = items.filter(\.starred)
        let recent = items.filter { !$0.starred }

        List(selection: selection) {
            if !starred.isEmpty {
                Section("Starred") { ForEach(starred) { row($0) } }
            }
            Section(library.search.isEmpty ? "Recent" : "Results") {
                ForEach(recent) { row($0) }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $library.search, placement: .sidebar, prompt: "Search formulas")
        .onDeleteCommand { if let id = model.currentID { model.deleteFormulas([id]) } }
        .overlay {
            if items.isEmpty && !library.search.isEmpty {
                ContentUnavailableView.search(text: library.search)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button(action: model.newFormula) {
                    Label("New Formula", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("New Formula (⌘N)")
                Spacer()
                Text("\(library.entries.count) formula\(library.entries.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
    }

    private var selection: Binding<UUID?> {
        Binding(get: { model.currentID }, set: { if let id = $0 { model.selectFormula(id) } })
    }

    private func row(_ entry: FormulaEntry) -> some View {
        FormulaRow(entry: entry, thumbnail: library.thumbnail(entry.id), version: library.thumbnailVersion)
            .tag(entry.id)
            .contextMenu {
                Button(entry.starred ? "Remove Star" : "Star") { library.toggleStar(entry.id) }
                Button("Duplicate") { model.duplicateFormula(entry.id) }
                Button("Copy LaTeX") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.source, forType: .string)
                }
                Divider()
                Button("Delete", role: .destructive) { model.deleteFormulas([entry.id]) }
            }
    }
}

private struct FormulaRow: View {
    let entry: FormulaEntry
    let thumbnail: CGPDFPage?
    let version: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                if let thumbnail {
                    let box = thumbnail.getBoxRect(.cropBox).size
                    let scale = min(168 / max(box.width, 1), 38 / max(box.height, 1), 1.6)
                    PDFPageView(page: thumbnail)
                        .frame(width: box.width * scale, height: box.height * scale)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.separator.opacity(0.6)))
                        .id(version)
                } else {
                    Image(systemName: "function").foregroundStyle(.tertiary).frame(height: 22)
                }
                Spacer(minLength: 0)
                if entry.starred {
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                }
            }
            HStack(spacing: 6) {
                Text(entry.title)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(entry.modified, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}
