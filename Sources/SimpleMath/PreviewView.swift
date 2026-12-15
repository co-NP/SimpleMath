import AppKit
import SwiftUI

/// Draws a PDF page as vectors, so it stays sharp at every zoom level.
struct PDFPageView: NSViewRepresentable {
    let page: CGPDFPage

    func makeNSView(context: Context) -> PageNSView { PageNSView() }

    func updateNSView(_ view: PageNSView, context: Context) {
        view.page = page
        view.needsDisplay = true
    }

    final class PageNSView: NSView {
        var page: CGPDFPage?
        override var isOpaque: Bool { false }

        override func draw(_ dirtyRect: NSRect) {
            guard let page, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let box = page.getBoxRect(.cropBox)
            guard box.width > 0, box.height > 0 else { return }
            ctx.saveGState()
            ctx.interpolationQuality = .high
            ctx.scaleBy(x: bounds.width / box.width, y: bounds.height / box.height)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(page)
            ctx.restoreGState()
        }
    }
}

struct PreviewPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                canvas

                ScrollView([.horizontal, .vertical]) {
                    content
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .scrollIndicators(model.fitMode ? .never : .automatic)
                .gesture(magnify)

                if let toast = model.toast {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.separator))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.22), value: model.toast)
            .onAppear { model.setPreviewSize(geo.size) }
            .onChange(of: geo.size) { _, size in model.setPreviewSize(size) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { StatusBar() }
    }

    /// Either the formula's own background, or a neutral canvas with a faint dot grid.
    @ViewBuilder
    private var canvas: some View {
        if model.fillCanvas && !model.style.transparentBackground {
            ColorValue.color(model.style.colors.background)
        } else {
            Canvas { ctx, size in
                let spacing: CGFloat = 18
                var path = Path()
                var y = spacing / 2
                while y < size.height {
                    var x = spacing / 2
                    while x < size.width {
                        path.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                        x += spacing
                    }
                    y += spacing
                }
                ctx.fill(path, with: .color(.primary.opacity(0.10)))
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = model.pinchBase ?? model.effectiveZoom
                model.pinchBase = base
                model.setZoom(base * value.magnification)
            }
            .onEnded { _ in model.pinchBase = nil }
    }

    @ViewBuilder
    private var content: some View {
        if let page = model.page {
            let size = model.pageSize
            let zoom = model.effectiveZoom
            let seamless = model.fillCanvas && !model.style.transparentBackground
            ZStack {
                PDFPageView(page: page)
                    .id(model.renderID)
                    .transition(.opacity)
            }
            .frame(width: size.width * zoom, height: size.height * zoom)
            .background {
                if model.style.transparentBackground { Checkerboard() }
            }
            .clipShape(RoundedRectangle(cornerRadius: seamless ? 0 : 4, style: .continuous))
            .shadow(color: .black.opacity(seamless ? 0 : 0.16), radius: 12, y: 4)
            .opacity(model.error == nil ? 1 : 0.4)
            .animation(.easeInOut(duration: 0.18), value: model.renderID)
            .padding(48)
            .contentShape(Rectangle())
            .onTapGesture { model.copyToClipboard() }
            .onDrag {
                model.temporaryPDF().flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
            }
            .onHover { model.hoveringPreview = $0 }
            .contextMenu {
                Button("Copy Image") { model.copyToClipboard() }
                Button("Copy LaTeX Source") { model.copySource() }
                Divider()
                ForEach(AppModel.ExportFormat.allCases) { f in
                    Button("Export \(f.title)…") { model.export(f) }
                }
            }
        } else if model.error == nil && !model.isRendering {
            VStack(spacing: 8) {
                Image(systemName: "function").font(.system(size: 34, weight: .light))
                Text("Your formula appears here").font(.title3)
            }
            .foregroundStyle(.tertiary)
        }
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let s: CGFloat = 8
            for row in 0..<Int(size.height / s) + 1 {
                for col in 0..<Int(size.width / s) + 1 where (row + col) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(col) * s, y: CGFloat(row) * s, width: s, height: s)),
                             with: .color(Color(white: 0.88)))
                }
            }
        }
    }
}

private struct StatusBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if model.hoveringPreview && model.page != nil {
                    Image(systemName: "hand.tap")
                    Text("Click to copy · drag into another app · right-click for more")
                } else if model.isRendering {
                    ProgressView().controlSize(.mini)
                    Text("Rendering…")
                } else if model.error != nil {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text("Error")
                } else if let t = model.lastDuration, model.page != nil {
                    Circle().fill(.green).frame(width: 7, height: 7)
                    Text("\(model.style.mathFont.title) · \(Int(t * 1000)) ms · \(sizeText)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Spacer()

            Button { model.fitMode ? model.actualSize() : model.zoomToFit() } label: {
                Text("Fit")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(model.fitMode ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(model.fitMode ? Color.accentColor : .secondary)
            }
            .help(model.fitMode ? "Fitting to the window. Click for actual size." : "Zoom to Fit (⌘9)")
            Button(action: model.zoomOut) { Image(systemName: "minus") }
                .help("Zoom Out (⌘−)")
            Slider(value: zoomLog, in: log2(AppModel.zoomRange.lowerBound)...log2(AppModel.zoomRange.upperBound))
                .frame(width: 100)
                .controlSize(.mini)
            Button(action: model.zoomIn) { Image(systemName: "plus") }
                .help("Zoom In (⌘+)")
            Text("\(Int((model.effectiveZoom * 100).rounded()))%")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 38, alignment: .trailing)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var zoomLog: Binding<Double> {
        Binding(get: { log2(model.effectiveZoom) }, set: { model.setZoom(pow(2, $0)) })
    }

    private var sizeText: String {
        let s = model.pageSize
        return String(format: "%.0f × %.0f pt", s.width, s.height)
    }
}
