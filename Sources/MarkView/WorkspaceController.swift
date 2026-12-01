import AppKit
import WebKit
import Combine

/// Owns one window's source editor (NSTextView) and preview (WKWebView),
/// keeps them in sync and publishes the outline for the sidebar.
@MainActor
final class WorkspaceController: NSObject, ObservableObject {
    @Published private(set) var headings: [Heading] = []
    @Published private(set) var activeHeadingLine: Int?
    @Published private(set) var stats = DocumentStats()

    /// Called when the user edits the source; writes back to the document.
    var onTextChange: ((String) -> Void)?

    private(set) var text = ""
    private(set) var mode: ViewMode = .preview
    private var fileURL: URL?
    private var watcher: FileWatcher?

    // Views
    private(set) lazy var splitView: NSSplitView = makeSplitView()
    private var textView: NSTextView!
    private var editorScroll: NSScrollView!
    private var webView: WKWebView!
    private var previewPane: NSStackView!
    private var findBar: PreviewFindBar!

    // Editor helpers
    private let highlighter = MarkdownHighlighter()
    private var lineStarts: [Int] = [0]

    // Preview state
    private var previewReady = false
    private var renderWork: DispatchWorkItem?
    private var lastRendered: String?
    private var previewFontSize: Double = Prefs.defaultPreviewFontSize
    private var serif = false
    private var contentWidth: Double = Prefs.defaultContentWidth
    /// The user resized the text column by dragging in the preview.
    var onContentWidthDragged: ((Double) -> Void)?

    // Scroll sync
    private var isProgrammaticEditorScroll = false
    private var lastTopLine: Double = 0
    private var lastAtBottom = false

    // MARK: - Public API

    func load(text: String, fileURL: URL?) {
        _ = splitView
        setFileURL(fileURL)
        setText(text, force: true)
        reloadPreviewPage()
    }

    func setText(_ newText: String, force: Bool = false) {
        guard force || newText != text else { return }
        text = newText
        if textView.string != newText {
            let selection = textView.selectedRanges
            textView.string = newText
            let length = (newText as NSString).length
            textView.selectedRanges = selection.compactMap {
                let r = $0.rangeValue
                return r.location <= length ? NSValue(range: NSRange(location: r.location, length: min(r.length, length - r.location))) : nil
            }
            if textView.selectedRanges.isEmpty { textView.setSelectedRange(NSRange(location: 0, length: 0)) }
        }
        textDidChangeInternally(immediate: true)
    }

    func setFileURL(_ url: URL?) {
        guard url != fileURL else { return }
        fileURL = url
        watcher = url.map { FileWatcher(url: $0) { [weak self] in self?.fileChangedOnDisk() } }
        sendBaseURL()
    }

    private func sendBaseURL() {
        let dir = fileURL?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        guard previewReady else { return }
        webView.callAsyncJavaScript("MV.setBase(href)", arguments: ["href": dir.absoluteString],
                                    in: nil, in: .page, completionHandler: nil)
    }

    /// Live reload: if the file changes on disk (git, an agent, another editor) and the
    /// window has no unsaved edits, revert to the disk version through NSDocument.
    private func fileChangedOnDisk() {
        guard let window = splitView.window,
              let doc = NSDocumentController.shared.document(for: window),
              let url = doc.fileURL, let type = doc.fileType,
              !doc.isDocumentEdited else { return }
        guard let disk = try? String(contentsOf: url, encoding: .utf8), disk != text else { return }
        try? doc.revert(toContentsOf: url, ofType: type)
    }

    func setMode(_ newMode: ViewMode) {
        guard newMode != mode else { return }
        let old = mode
        mode = newMode
        editorScroll.isHidden = newMode == .preview
        previewPane.isHidden = newMode == .editor
        splitView.adjustSubviews()
        if newMode == .split {
            let half = splitView.bounds.width / 2
            if editorScroll.frame.width < 80 || previewPane.frame.width < 80 {
                splitView.setPosition(half, ofDividerAt: 0)
            }
        }
        // Keep the reading position when switching.
        if old == .preview && newMode != .preview {
            scrollEditor(toLine: lastTopLine, atBottom: lastAtBottom)
        } else if old == .editor && newMode != .editor {
            syncPreviewToEditor()
        }
        if newMode != .preview {
            textView.window?.makeFirstResponder(textView)
        } else {
            webView.window?.makeFirstResponder(webView)
        }
    }

    func setAppearance(editorFont editor: Double, previewFont preview: Double, serif: Bool, width: Double) {
        _ = splitView
        if contentWidth != width {
            contentWidth = width
            js("MV.setWidth(\(width))")
        }
        if highlighter.fontSize != CGFloat(editor) {
            highlighter.fontSize = CGFloat(editor)
            textView.typingAttributes = highlighter.baseAttributes
            if let storage = textView.textStorage { highlighter.highlight(storage) }
        }
        if previewFontSize != preview || self.serif != serif {
            previewFontSize = preview
            self.serif = serif
            js("MV.setStyle(\(preview), \(serif))")
        }
    }

    /// Jump to a heading from the outline.
    func reveal(line: Int) {
        activeHeadingLine = line
        if mode != .preview {
            scrollEditor(toLine: Double(line), atBottom: false, margin: 12)
            let range = rangeOfLine(line)
            textView.setSelectedRange(NSRange(location: range.location, length: 0))
        }
        if mode != .editor {
            js("MV.revealLine(\(line))")
        }
    }

    /// Give keyboard focus to the visible content so ⌘F, arrows, ⌘A work right away.
    private func focusVisiblePane() {
        guard let window = splitView.window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window.makeFirstResponder(self.mode == .preview ? self.webView : self.textView)
        }
    }

    // MARK: - Find (⌘F)

    private static let all = NSHashTable<WorkspaceController>.weakObjects()

    /// The controller of the key window, used by menu commands.
    static var current: WorkspaceController? {
        let key = NSApp.keyWindow
        return all.allObjects.first { $0.splitView.window === key }
    }

    func performFind(_ action: NSTextFinder.Action) {
        if usePreviewForFind {
            switch action {
            case .showFindInterface, .showReplaceInterface:
                findBar.show()
            case .nextMatch:
                findBar.isHidden ? findBar.show() : findInPreview(findBar.field.stringValue, step: 1)
            case .previousMatch:
                findBar.isHidden ? findBar.show() : findInPreview(findBar.field.stringValue, step: -1)
            case .setSearchString:
                webView.evaluateJavaScript("MV.selectionText()") { [weak self] result, _ in
                    guard let self, let text = result as? String, !text.isEmpty else { return }
                    self.findBar.field.stringValue = text
                    self.findBar.show(selecting: false)
                }
            case .hideFindInterface:
                closePreviewFind()
            default:
                break
            }
        } else {
            textView.window?.makeFirstResponder(textView)
            let sender = NSMenuItem()
            sender.tag = action.rawValue
            textView.performTextFinderAction(sender)
        }
    }

    /// Preview handles find in preview mode, or in split mode when the preview has focus.
    private var usePreviewForFind: Bool {
        switch mode {
        case .preview: return true
        case .editor: return false
        case .split:
            guard let responder = splitView.window?.firstResponder as? NSView else { return false }
            return responder === webView || responder.isDescendant(of: previewPane)
        }
    }

    private func findInPreview(_ query: String, step: Int) {
        guard previewReady else { return }
        if query.isEmpty {
            js("MV.clearFind()")
            findBar.setResult(count: 0, index: -1)
            return
        }
        webView.callAsyncJavaScript("return MV.find(q, step)", arguments: ["q": query, "step": step],
                                    in: nil, in: .page) { [weak self] result in
            guard let dict = try? result.get() as? [String: Any] else { return }
            let count = (dict["count"] as? NSNumber)?.intValue ?? 0
            let index = (dict["index"] as? NSNumber)?.intValue ?? -1
            self?.findBar.setResult(count: count, index: index)
        }
    }

    private func closePreviewFind() {
        findBar.isHidden = true
        js("MV.clearFind()")
        webView.window?.makeFirstResponder(webView)
    }

    // MARK: - View construction

    private func makeSplitView() -> NSSplitView {
        Self.all.add(self)
        let split = WorkspaceSplitView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        split.onAttachToWindow = { [weak self] in self?.focusVisiblePane() }
        split.isVertical = true
        split.dividerStyle = .thin
        split.autoresizingMask = [.width, .height]

        // Source editor — TextKit 1 for straightforward line geometry.
        let tv = NSTextView(usingTextLayoutManager: false)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.allowsDocumentBackgroundColorChange = false
        tv.backgroundColor = .textBackgroundColor
        tv.drawsBackground = true
        tv.textContainerInset = NSSize(width: 28, height: 24)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        tv.typingAttributes = highlighter.baseAttributes
        tv.font = highlighter.baseFont
        tv.delegate = self
        tv.layoutManager?.allowsNonContiguousLayout = false

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 700))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        tv.frame = NSRect(x: 0, y: 0, width: 500, height: 700)
        scroll.documentView = tv
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(editorDidScroll(_:)),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)

        // Preview
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(self), name: "mv")
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let web = WKWebView(frame: NSRect(x: 500, y: 0, width: 500, height: 700), configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.allowsMagnification = true

        textView = tv
        editorScroll = scroll
        webView = web

        let bar = PreviewFindBar(frame: NSRect(x: 0, y: 0, width: 500, height: 40))
        bar.isHidden = true
        bar.onSearch = { [weak self] query, step in self?.findInPreview(query, step: step) }
        bar.onClose = { [weak self] in self?.closePreviewFind() }
        findBar = bar

        let pane = NSStackView(views: [bar, web])
        pane.orientation = .vertical
        pane.spacing = 0
        pane.alignment = .width
        pane.distribution = .fill
        pane.frame = NSRect(x: 500, y: 0, width: 500, height: 700)
        web.setContentHuggingPriority(.defaultLow, for: .vertical)
        previewPane = pane

        split.addArrangedSubview(scroll)
        split.addArrangedSubview(pane)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        editorScroll.isHidden = mode == .preview
        previewPane.isHidden = mode == .editor
        return split
    }

    private func reloadPreviewPage() {
        previewReady = false
        lastRendered = nil
        // Loaded as a file with read access to the whole disk so relative
        // images (`![](img/x.png)`) next to the document can be displayed.
        webView.loadFileURL(PreviewPage.url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    }

    // MARK: - Text changes

    private func textDidChangeInternally(immediate: Bool) {
        rebuildLineStarts()
        if let storage = textView.textStorage { highlighter.highlight(storage) }
        textView.typingAttributes = highlighter.baseAttributes
        scheduleRender(delay: immediate ? 0 : 0.12)
    }

    private func scheduleRender(delay: TimeInterval) {
        renderWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.renderNow() }
        renderWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func renderNow() {
        let current = text
        headings = Outline.parse(current)
        stats = Outline.stats(current)
        updateActiveHeading()
        guard previewReady, current != lastRendered else { return }
        lastRendered = current
        webView.callAsyncJavaScript("MV.render(src)", arguments: ["src": current], in: nil, in: .page) { [weak self] _ in
            guard let self else { return }
            if self.mode == .split { self.syncPreviewToEditor() }
        }
    }

    private func rebuildLineStarts() {
        var starts = [0]
        let utf16 = Array(text.utf16)
        starts.reserveCapacity(utf16.count / 30)
        for (i, c) in utf16.enumerated() where c == 10 { starts.append(i + 1) }
        lineStarts = starts
    }

    private func line(forCharacter index: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= index { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private func rangeOfLine(_ line: Int) -> NSRange {
        let total = (text as NSString).length
        guard line >= 0, line < lineStarts.count else { return NSRange(location: total, length: 0) }
        let start = lineStarts[line]
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] : total
        return NSRange(location: start, length: max(0, end - start))
    }

    // MARK: - Scroll sync

    /// Editor geometry of a source line (in text view coordinates).
    private func rectOfLine(_ line: Int) -> NSRect? {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return nil }
        let range = rangeOfLine(line)
        let origin = textView.textContainerOrigin
        if range.location >= (text as NSString).length {
            let r = lm.extraLineFragmentRect
            return r.isEmpty ? nil : r.offsetBy(dx: origin.x, dy: origin.y)
        }
        let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func editorTopLine() -> (line: Double, atBottom: Bool) {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return (0, false) }
        let visible = editorScroll.contentView.bounds
        let atBottom = visible.maxY >= textView.frame.height - 4 && visible.minY > 4
        let origin = textView.textContainerOrigin
        let y = visible.minY - origin.y
        if y <= 0 { return (0, atBottom) }
        let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: y), in: tc)
        let char = lm.characterIndexForGlyph(at: glyph)
        let line = line(forCharacter: char)
        guard let rect = rectOfLine(line), rect.height > 0 else { return (Double(line), atBottom) }
        let fraction = min(1, max(0, (visible.minY - rect.minY) / rect.height))
        return (Double(line) + fraction, atBottom)
    }

    private func scrollEditor(toLine value: Double, atBottom: Bool, margin: CGFloat = 0) {
        let line = Int(value.rounded(.down))
        var y: CGFloat
        if atBottom {
            y = textView.frame.height - editorScroll.contentView.bounds.height
        } else if let rect = rectOfLine(min(line, lineStarts.count - 1)) {
            y = rect.minY + rect.height * CGFloat(value - Double(line)) - margin
        } else { return }
        y = max(0, min(y, textView.frame.height - editorScroll.contentView.bounds.height))
        isProgrammaticEditorScroll = true
        editorScroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        editorScroll.reflectScrolledClipView(editorScroll.contentView)
        isProgrammaticEditorScroll = false
    }

    @objc private func editorDidScroll(_ note: Notification) {
        guard !isProgrammaticEditorScroll, mode != .preview else { return }
        let top = editorTopLine()
        lastTopLine = top.line
        lastAtBottom = top.atBottom
        updateActiveHeading()
        if mode == .split { syncPreviewToEditor(top) }
    }

    private func syncPreviewToEditor(_ top: (line: Double, atBottom: Bool)? = nil) {
        guard previewReady else { return }
        let t = top ?? editorTopLine()
        js("MV.scrollToLine(\(t.line), \(t.atBottom))")
    }

    private func updateActiveHeading() {
        let probe = Int((lastTopLine + 2).rounded(.down)) // a heading just below the top edge counts as current
        let current = headings.last(where: { $0.line <= probe })?.line ?? headings.first?.line
        if current != activeHeadingLine { activeHeadingLine = current }
    }

    private func js(_ script: String) {
        guard previewReady else { return }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: - Preview messages

    fileprivate func handleMessage(_ body: Any) {
        guard let msg = body as? [String: Any], let type = msg["type"] as? String else { return }
        switch type {
        case "ready":
            previewReady = true
            js("MV.setStyle(\(previewFontSize), \(serif))")
            js("MV.setWidth(\(contentWidth))")
            sendBaseURL()
            if mode != .editor && !UserDefaults.standard.bool(forKey: "didShowWidthHint") {
                UserDefaults.standard.set(true, forKey: "didShowWidthHint")
                js("MV.showResizeHint()")
            }
            lastRendered = nil
            renderNow()
            runSelfTestIfRequested()
        case "scroll":
            guard mode != .editor else { return }
            let line = (msg["line"] as? Double) ?? 0
            let atBottom = (msg["atBottom"] as? Bool) ?? false
            let user = (msg["user"] as? Bool) ?? false
            if mode == .preview || user {
                lastTopLine = line
                lastAtBottom = atBottom
                updateActiveHeading()
            }
            if user && mode == .split {
                scrollEditor(toLine: line, atBottom: atBottom)
            }
        case "link":
            if let href = msg["href"] as? String, let url = URL(string: href) { open(url) }
        case "width":
            if let em = (msg["em"] as? NSNumber)?.doubleValue {
                contentWidth = em
                onContentWidthDragged?(em)
            }
        case "toggleTask":
            if let line = msg["line"] as? Int { toggleTask(atLine: line) }
        default:
            break
        }
    }

    /// Dev-only: `MV_SELFTEST=1` drives a few interactions so they can be checked
    /// with screenshots without UI scripting. Steps are spaced 2s apart.
    private func runSelfTestIfRequested() {
        let scenario = ProcessInfo.processInfo.environment["MV_SELFTEST"]
        if scenario == "typing" {
            let queries = ["i", "it", "ite", "item"]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.performFind(.showFindInterface) }
            for (i, q) in queries.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 0.4) { [weak self] in
                    self?.findBar.field.stringValue = q
                    self?.findInPreview(q, step: 0)
                }
            }
            return
        }
        if scenario == "find" {
            let steps: [@MainActor () -> Void] = [
                { [weak self] in
                    self?.performFind(.showFindInterface)
                    self?.findBar.field.stringValue = "item"
                    self?.findInPreview("item", step: 0)
                },
                { [weak self] in self?.findInPreview("item", step: 1) },
                { [weak self] in
                    self?.closePreviewFind()
                    self?.setMode(.editor)
                    self?.performFind(.showFindInterface)
                },
                { [weak self] in self?.setMode(.preview); self?.js("MV.setWidth(0)") },
            ]
            for (i, step) in steps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 2.5) { step() }
            }
            return
        }
        guard scenario == "1" else { return }
        let steps: [@MainActor () -> Void] = [
            { [weak self] in if let h = self?.headings.first(where: { $0.title == "Tables" }) { self?.reveal(line: h.line) } },
            { [weak self] in
                guard let self else { return }
                self.scrollEditor(toLine: 70, atBottom: false)
                self.editorDidScroll(Notification(name: NSView.boundsDidChangeNotification))
            },
            { [weak self] in if let l = self?.text.components(separatedBy: "\n").firstIndex(where: { $0.contains("Click this box") }) { self?.toggleTask(atLine: l) } },
        ]
        for (i, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 2.5) { step() }
        }
    }

    private func open(_ url: URL) {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ["md", "markdown", "mdown", "mkd", "mdx", "txt"].contains(ext) {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error { NSAlert(error: error).runModal() }
                }
                return
            }
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.open(url)
            } else {
                NSSound.beep()
            }
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func toggleTask(atLine line: Int) {
        let range = rangeOfLine(line)
        guard range.length > 0 else { return }
        let ns = text as NSString
        let lineText = ns.substring(with: range) as NSString
        let box = lineText.range(of: #"\[[ xX]\]"#, options: .regularExpression)
        guard box.location != NSNotFound else { return }
        let current = lineText.substring(with: box)
        let replacement = current == "[ ]" ? "[x]" : "[ ]"
        let target = NSRange(location: range.location + box.location, length: box.length)
        // Go through the text view so the change is undoable.
        if textView.shouldChangeText(in: target, replacementString: replacement) {
            textView.textStorage?.replaceCharacters(in: target, with: replacement)
            textView.didChangeText()
        }
    }
}

// MARK: - NSTextViewDelegate

extension WorkspaceController: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        text = textView.string
        textDidChangeInternally(immediate: false)
        onTextChange?(text)
    }
}

// MARK: - WKNavigationDelegate

extension WorkspaceController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url {
            decisionHandler(.cancel)
            open(url)
            return
        }
        decisionHandler(.allow)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reloadPreviewPage()
    }
}

/// Breaks the WKUserContentController -> handler retain cycle.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WorkspaceController?
    init(_ target: WorkspaceController) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { target?.handleMessage(body) }
    }
}

final class WorkspaceSplitView: NSSplitView {
    var onAttachToWindow: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAttachToWindow?() }
    }
}

/// Watches a file for writes, including atomic saves that replace the inode.
final class FileWatcher {
    private let url: URL
    private let onChange: @MainActor () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        self.url = url
        self.onChange = onChange
        arm()
    }

    deinit { source?.cancel() }

    private func arm() {
        source?.cancel()
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            // File temporarily missing (mid atomic save) — try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.arm() }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            let replaced = !src.data.intersection([.delete, .rename]).isEmpty
            if replaced { self.arm() }
            self.fire()
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
    }

    private func fire() {
        pending?.cancel()
        let work = DispatchWorkItem { [onChange] in MainActor.assumeIsolated { onChange() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}
