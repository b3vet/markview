import Foundation

/// The preview shell: CSS + JS from the bundle inlined into one HTML file. Shared by the
/// app and the Quick Look extension; each reads resources from its own bundle.
enum PreviewPage {
    /// The assembled page, written once per launch to the caches folder.
    static let url: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.berke.markview", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("preview.html")
        try? html.write(to: file, atomically: true, encoding: .utf8)
        return file
    }()

    /// Folder with the large, lazily loaded libraries (KaTeX, Mermaid). The Quick Look
    /// extension doesn't carry its own copy; it uses the one in the containing app.
    static let vendorURL: URL = {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "appex" {
            let host = bundle.bundleURL
                .deletingLastPathComponent()  // PlugIns
                .deletingLastPathComponent()  // Contents
                .appendingPathComponent("Resources/web/vendor", isDirectory: true)
            if FileManager.default.fileExists(atPath: host.appendingPathComponent("mermaid.min.js").path) {
                return host
            }
        }
        return (bundle.resourceURL ?? bundle.bundleURL).appendingPathComponent("web/vendor", isDirectory: true)
    }()

    static let html: String = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("web") else { return "" }
        func read(_ name: String) -> String {
            (try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)) ?? ""
        }
        var page = read("preview.html")
        let parts: [(String, String)] = [
            ("{{VENDOR_URL}}", vendorURL.absoluteString),  // first: only in the shell
            ("{{HLJS_LIGHT}}", read("vendor/hljs-light.css")),
            ("{{HLJS_DARK}}", read("vendor/hljs-dark.css")),
            ("{{PREVIEW_CSS}}", read("preview.css")),
            ("{{MARKDOWN_IT}}", read("vendor/markdown-it.min.js")),
            ("{{TASK_LISTS}}", read("vendor/markdown-it-task-lists.min.js")),
            ("{{FOOTNOTE}}", read("vendor/markdown-it-footnote.min.js")),
            ("{{HLJS}}", read("vendor/highlight.min.js")),
            ("{{PREVIEW_JS}}", read("preview.js")),
        ]
        for (key, value) in parts {
            page = page.replacingOccurrences(of: key, with: value)
        }
        return page
    }()
}
