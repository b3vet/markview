import AppKit

/// Find bar shown above the preview (WKWebView has no NSTextFinder support).
/// Matching/highlighting happens in preview.js; this is only the UI.
final class PreviewFindBar: NSView, NSSearchFieldDelegate {
    /// (query, step) — step 0 = new search, 1 = next, -1 = previous.
    var onSearch: ((String, Int) -> Void)?
    var onClose: (() -> Void)?

    let field = NSSearchField()
    private let status = NSTextField(labelWithString: "")
    private let nav = NSSegmentedControl()
    private let done = NSButton(title: "Done", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        field.placeholderString = "Find in preview"
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.delegate = self
        field.target = self
        field.action = #selector(fieldChanged)
        field.controlSize = .regular

        status.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.alignment = .right
        status.setContentHuggingPriority(.required, for: .horizontal)

        nav.segmentCount = 2
        nav.trackingMode = .momentary
        nav.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous"), forSegment: 0)
        nav.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next"), forSegment: 1)
        nav.target = self
        nav.action = #selector(navClicked)

        done.bezelStyle = .rounded
        done.controlSize = .regular
        done.target = self
        done.action = #selector(closeClicked)

        let stack = NSStackView(views: [field, status, nav, done])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            status.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }

    func show(selecting: Bool = true) {
        isHidden = false
        window?.makeFirstResponder(field)
        if selecting { field.currentEditor()?.selectAll(nil) }
        if !field.stringValue.isEmpty { onSearch?(field.stringValue, 0) }
    }

    func setResult(count: Int, index: Int) {
        if field.stringValue.isEmpty {
            status.stringValue = ""
        } else if count == 0 {
            status.stringValue = "Not found"
        } else {
            status.stringValue = "\(index + 1) of \(count)"
        }
        nav.isEnabled = count > 0
    }

    @objc private func fieldChanged() { onSearch?(field.stringValue, 0) }
    @objc private func navClicked() { onSearch?(field.stringValue, nav.selectedSegment == 0 ? -1 : 1) }
    @objc private func closeClicked() { onClose?() }

    // Return = next, Shift+Return = previous, Esc = close.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let back = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            onSearch?(field.stringValue, back ? -1 : 1)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        default:
            return false
        }
    }
}
