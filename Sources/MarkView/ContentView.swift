import SwiftUI

struct ContentView: View {
    @Binding var document: MarkdownDocument
    let fileURL: URL?

    @StateObject private var controller = WorkspaceController()
    @State private var mode: ViewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: Prefs.lastViewMode) ?? "") ?? .preview
    @State private var columns: NavigationSplitViewVisibility = .all

    @AppStorage(Prefs.previewFontSize) private var previewFontSize = Prefs.defaultPreviewFontSize
    @AppStorage(Prefs.editorFontSize) private var editorFontSize = Prefs.defaultEditorFontSize
    @AppStorage(Prefs.serifPreview) private var serifPreview = false
    @AppStorage(Prefs.contentWidth) private var contentWidth = Prefs.defaultContentWidth

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            OutlineView(headings: controller.headings,
                        activeLine: controller.activeHeadingLine) { heading in
                controller.reveal(line: heading.line)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 420)
        } detail: {
            WorkspaceView(controller: controller,
                          text: $document.text,
                          fileURL: fileURL,
                          mode: mode,
                          editorFontSize: editorFontSize,
                          previewFontSize: previewFontSize,
                          serif: serifPreview,
                          contentWidth: $contentWidth)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Content Width", selection: $contentWidth) {
                        ForEach(ContentWidth.presets) { Text($0.title).tag($0.em) }
                        if !ContentWidth.presets.contains(where: { ContentWidth.matches(contentWidth, $0) }) {
                            Text(ContentWidth.label(contentWidth)).tag(contentWidth)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Text("Tip: drag the edge of the text in the preview,")
                    Text("or use ⌥⌘[ and ⌥⌘]")
                } label: {
                    Label("Content Width", systemImage: "arrow.left.and.right")
                }
                .help("Preview content width: \(ContentWidth.label(contentWidth))")
                .disabled(mode == .editor)
            }
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $mode) {
                    ForEach(ViewMode.allCases) { m in
                        Label(m.title, systemImage: m.symbol).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .help("Source only ⌘1 · Split ⌘2 · Preview only ⌘3")
            }
        }
        .focusedSceneValue(\.viewMode, $mode)
        .onChange(of: mode) { _, newValue in
            UserDefaults.standard.set(newValue.rawValue, forKey: Prefs.lastViewMode)
        }
    }

    private var subtitle: String {
        let s = controller.stats
        guard s.words > 0 else { return "" }
        return "\(s.words.formatted()) words · \(s.minutes) min read"
    }
}

struct WorkspaceView: NSViewRepresentable {
    let controller: WorkspaceController
    @Binding var text: String
    let fileURL: URL?
    let mode: ViewMode
    let editorFontSize: Double
    let previewFontSize: Double
    let serif: Bool
    @Binding var contentWidth: Double

    func makeNSView(context: Context) -> NSSplitView {
        controller.onTextChange = { newText in
            if text != newText { text = newText }
        }
        controller.onContentWidthDragged = { contentWidth = $0 }
        controller.setAppearance(editorFont: editorFontSize, previewFont: previewFontSize, serif: serif, width: contentWidth)
        controller.load(text: text, fileURL: fileURL)
        controller.setMode(mode)
        return controller.splitView
    }

    func updateNSView(_ view: NSSplitView, context: Context) {
        controller.onTextChange = { newText in
            if text != newText { text = newText }
        }
        controller.setText(text)        // no-op unless changed externally (e.g. file reverted)
        controller.setFileURL(fileURL)
        controller.setMode(mode)
        controller.onContentWidthDragged = { contentWidth = $0 }
        controller.setAppearance(editorFont: editorFontSize, previewFont: previewFontSize, serif: serif, width: contentWidth)
    }
}

struct OutlineView: View {
    let headings: [Heading]
    let activeLine: Int?
    let onSelect: (Heading) -> Void

    private var minLevel: Int { headings.map(\.level).min() ?? 1 }

    var body: some View {
        Group {
            if headings.isEmpty {
                ContentUnavailableView("No Sections", systemImage: "list.bullet.indent",
                                       description: Text("Headings (#, ##, …) appear here."))
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(headings) { heading in
                            OutlineRow(heading: heading,
                                       depth: heading.level - minLevel,
                                       isActive: heading.line == activeLine)
                                .id(heading.line)
                                .contentShape(Rectangle())
                                .onTapGesture { onSelect(heading) }
                                .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
                        }
                    }
                    .listStyle(.sidebar)
                    .onChange(of: activeLine) { _, line in
                        guard let line else { return }
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(line) }
                    }
                }
            }
        }
        .navigationTitle("Contents")
    }
}

private struct OutlineRow: View {
    let heading: Heading
    let depth: Int
    let isActive: Bool

    var body: some View {
        Text(heading.title)
            .font(font)
            .foregroundStyle(isActive ? Color.accentColor : (depth >= 2 ? .secondary : .primary))
            .lineLimit(2)
            .truncationMode(.tail)
            .padding(.leading, CGFloat(min(depth, 5)) * 14)
            .padding(.vertical, depth == 0 ? 4 : 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                if isActive {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentColor)
                        .frame(width: 3)
                        .offset(x: -6)
                }
            }
            .help(heading.title)
    }

    private var font: Font {
        switch depth {
        case 0: .system(size: 13, weight: .semibold)
        case 1: .system(size: 13, weight: isActive ? .medium : .regular)
        default: .system(size: 12, weight: isActive ? .medium : .regular)
        }
    }
}
