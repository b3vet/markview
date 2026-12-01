import SwiftUI
import AppKit
import CoreServices

@main
struct MarkViewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Prefs.previewFontSize) private var previewFontSize = Prefs.defaultPreviewFontSize
    @AppStorage(Prefs.editorFontSize) private var editorFontSize = Prefs.defaultEditorFontSize
    @AppStorage(Prefs.serifPreview) private var serifPreview = false
    @AppStorage(Prefs.contentWidth) private var contentWidth = Prefs.defaultContentWidth
    @FocusedBinding(\.viewMode) private var viewMode

    init() {
        Self.handleCommandLineFlags()
    }

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            ContentView(document: file.$document, fileURL: file.fileURL)
        }
        .defaultSize(width: 1180, height: 820)
        .defaultLaunchBehavior(.suppressed)   // no empty "Untitled" doc on launch
        .restorationBehavior(.disabled)       // `mdv file.md` opens just that file
        .commands {
            CommandGroup(before: .sidebar) {
                ForEach(ViewMode.allCases) { mode in
                    Button(mode.title) { viewMode = mode }
                        .keyboardShortcut(mode.shortcut, modifiers: .command)
                        .disabled(viewMode == nil)
                }
                Divider()
                Button("Bigger Text") { adjustFont(by: 1) }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Smaller Text") { adjustFont(by: -1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Actual Size") {
                    previewFontSize = Prefs.defaultPreviewFontSize
                    editorFontSize = Prefs.defaultEditorFontSize
                }
                .keyboardShortcut("0", modifiers: .command)
                Toggle("Serif Preview Font", isOn: $serifPreview)
                Menu("Content Width") {
                    ForEach(ContentWidth.presets) { preset in
                        Toggle(preset.title, isOn: Binding(
                            get: { ContentWidth.matches(contentWidth, preset) },
                            set: { if $0 { contentWidth = preset.em } }))
                    }
                    Divider()
                    Button("Wider") { contentWidth = ContentWidth.step(contentWidth, by: 1) }
                        .keyboardShortcut("]", modifiers: [.command, .option])
                    Button("Narrower") { contentWidth = ContentWidth.step(contentWidth, by: -1) }
                        .keyboardShortcut("[", modifiers: [.command, .option])
                    Divider()
                    Text("Tip: drag the edge of the text in the preview")
                }
                Divider()
            }
            CommandGroup(after: .textEditing) {
                Menu("Find") {
                    Button("Find…") { TextFinderCommand.perform(.showFindInterface) }
                        .keyboardShortcut("f", modifiers: .command)
                    Button("Find and Replace…") { TextFinderCommand.perform(.showReplaceInterface) }
                        .keyboardShortcut("f", modifiers: [.command, .option])
                    Button("Find Next") { TextFinderCommand.perform(.nextMatch) }
                        .keyboardShortcut("g", modifiers: .command)
                    Button("Find Previous") { TextFinderCommand.perform(.previousMatch) }
                        .keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("Use Selection for Find") { TextFinderCommand.perform(.setSearchString) }
                        .keyboardShortcut("e", modifiers: .command)
                }
            }
            CommandGroup(after: .appInfo) {
                Divider()
                Button("Install “mdv” Command…") { CommandLineTool.install() }
                Button("Make MarkView the Default Markdown App") {
                    let ok = DefaultMarkdownApp.makeDefault()
                    let alert = NSAlert()
                    alert.messageText = ok ? "MarkView now opens .md files" : "Could not change the default app"
                    alert.informativeText = ok ? "Double-clicking a Markdown file in Finder opens it here." : "Use Finder → Get Info → Open with → Change All… instead."
                    alert.runModal()
                }
            }
        }
    }

    private func adjustFont(by delta: Double) {
        previewFontSize = min(30, max(11, previewFontSize + delta))
        editorFontSize = min(26, max(9, editorFontSize + delta))
    }

    /// `MarkView --register-default` makes MarkView the default app for .md files, then exits.
    private static func handleCommandLineFlags() {
        guard CommandLine.arguments.contains("--register-default") else { return }
        let bundleID = (Bundle.main.bundleIdentifier ?? "dev.berke.markview") as CFString
        let status = LSSetDefaultRoleHandlerForContentType(
            "net.daringfireball.markdown" as CFString, .all, bundleID)
        print(status == noErr ? "MarkView is now the default app for Markdown files."
                              : "Could not set default handler (OSStatus \(status)).")
        exit(status == noErr ? 0 : 1)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = true
        QuickLookExtension.ensureRegistered()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            CommandLineTool.offerOnFirstLaunch()
        }
        // Launched without a file (e.g. `mdv` or from the Dock): offer the open panel
        // instead of an empty untitled document.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if NSDocumentController.shared.documents.isEmpty && !NSApp.windows.contains(where: \.isVisible) {
                NSDocumentController.shared.openDocument(nil)
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NSDocumentController.shared.openDocument(nil) }
        return false
    }
}

enum Prefs {
    static let previewFontSize = "previewFontSize"
    static let editorFontSize = "editorFontSize"
    static let serifPreview = "serifPreview"
    static let lastViewMode = "lastViewMode"
    static let contentWidth = "contentWidth"
    static let defaultContentWidth: Double = 50
    static let defaultPreviewFontSize: Double = 17
    static let defaultEditorFontSize: Double = 13
}

enum ViewMode: String, CaseIterable, Identifiable {
    case editor, split, preview
    var id: String { rawValue }

    var title: String {
        switch self {
        case .editor: "Source Only"
        case .split: "Source + Preview"
        case .preview: "Preview Only"
        }
    }

    var symbol: String {
        switch self {
        case .editor: "chevron.left.forwardslash.chevron.right"
        case .split: "rectangle.split.2x1"
        case .preview: "doc.richtext"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .editor: "1"
        case .split: "2"
        case .preview: "3"
        }
    }
}

struct ViewModeFocusKey: FocusedValueKey {
    typealias Value = Binding<ViewMode>
}

extension FocusedValues {
    var viewMode: Binding<ViewMode>? {
        get { self[ViewModeFocusKey.self] }
        set { self[ViewModeFocusKey.self] = newValue }
    }
}

/// Preview text column width in `em` (0 = full window width).
enum ContentWidth {
    struct Preset: Identifiable {
        let title: String
        let em: Double
        var id: Double { em }
    }

    static let presets = [
        Preset(title: "Narrow", em: 38),
        Preset(title: "Medium", em: 50),
        Preset(title: "Wide", em: 66),
        Preset(title: "Full Width", em: 0),
    ]
    static let minEm: Double = 24
    static let maxEm: Double = 120

    static func matches(_ value: Double, _ preset: Preset) -> Bool {
        preset.em == 0 ? value == 0 : abs(value - preset.em) < 0.5
    }

    static func step(_ value: Double, by direction: Int) -> Double {
        if value == 0 { return direction > 0 ? 0 : 90 }
        let next = value + Double(direction) * 6
        return next > maxEm ? 0 : max(minEm, next)
    }

    static func label(_ value: Double) -> String {
        presets.first { matches(value, $0) }?.title ?? (value == 0 ? "Full Width" : "Custom (\(Int(value)) em)")
    }
}
