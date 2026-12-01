import AppKit
import Quartz
import WebKit

/// Quick Look (Finder → Space) preview for Markdown files, rendered with the same
/// page/CSS/JS as the app. Built as MarkView.app/Contents/PlugIns/MarkViewQL.appex.
@objc(PreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController, WKNavigationDelegate {
    private var webView: WKWebView!
    private var pageLoaded: CheckedContinuation<Void, Never>?

    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        let config = WKWebViewConfiguration()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.autoresizingMask = [.width, .height]
        webView = web
        view = web
        preferredContentSize = NSSize(width: 900, height: 1000)
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let data = try Data(contentsOf: url)
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        _ = view

        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            pageLoaded = done
            webView.loadFileURL(PreviewPage.url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        }

        let defaults = UserDefaults(suiteName: "dev.berke.markview")
        let width = defaults?.object(forKey: "contentWidth") as? Double ?? 50
        let serif = defaults?.bool(forKey: "serifPreview") ?? false
        _ = try? await webView.callAsyncJavaScript(
            "MV.setStyle(16, serif); MV.setWidth(width); MV.setBase(base); MV.render(src); return true",
            arguments: [
                "serif": serif,
                "width": width,
                "base": url.deletingLastPathComponent().absoluteString,
                "src": text,
            ],
            in: nil, contentWorld: .page)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoading() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finishLoading() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finishLoading() }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .linkActivated ? .cancel : .allow)
    }

    private func finishLoading() {
        pageLoaded?.resume()
        pageLoaded = nil
    }
}
