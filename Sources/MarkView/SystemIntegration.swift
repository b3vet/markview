import AppKit
import CoreServices

/// Installs the bundled `mdv` script (Contents/Resources/mdv) as /usr/local/bin/mdv,
/// the same way VS Code installs `code`. /usr/local/bin is on every macOS user's PATH.
@MainActor
enum CommandLineTool {
    static let linkPath = "/usr/local/bin/mdv"
    private static let offeredKey = "didOfferCommandLineTool"

    static var bundledScript: URL? {
        Bundle.main.url(forResource: "mdv", withExtension: nil)
    }

    /// True if an `mdv` is already reachable in a common PATH location.
    static var isInstalled: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [linkPath, "/opt/homebrew/bin/mdv", "\(home)/.local/bin/mdv", "\(home)/bin/mdv"]
            .contains { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Asks once, on first launch, if the command isn't installed yet.
    static func offerOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: offeredKey), !isInstalled, bundledScript != nil else { return }
        defaults.set(true, forKey: offeredKey)

        let alert = NSAlert()
        alert.messageText = "Install the “mdv” command?"
        alert.informativeText = "Open Markdown files from Terminal with:\n\n    mdv README.md\n\nThis adds a link at \(linkPath). You can do this later from the MarkView menu."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn { install() }
    }

    static func install() {
        guard let script = bundledScript else {
            report("The mdv script is missing from the app bundle.", success: false)
            return
        }
        let fm = FileManager.default
        let dir = (linkPath as NSString).deletingLastPathComponent

        // 1) Try without a password (e.g. /usr/local/bin owned by the user via Homebrew on Intel).
        if fm.isWritableFile(atPath: dir) {
            try? fm.removeItem(atPath: linkPath)
            if (try? fm.createSymbolicLink(atPath: linkPath, withDestinationPath: script.path)) != nil {
                report("You can now run “mdv file.md” in a new Terminal window.", success: true)
                return
            }
        }

        // 2) Otherwise ask for an administrator password.
        let cmd = "mkdir -p '\(dir)' && ln -sf '\(script.path.replacingOccurrences(of: "'", with: "'\\''"))' '\(linkPath)'"
        let source = "do shell script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -128 { return } // user cancelled
            report("Could not install: \(error[NSAppleScript.errorMessage] ?? "unknown error")", success: false)
        } else {
            report("You can now run “mdv file.md” in a new Terminal window.", success: true)
        }
    }

    private static func report(_ text: String, success: Bool) {
        let alert = NSAlert()
        alert.alertStyle = success ? .informational : .warning
        alert.messageText = success ? "“mdv” command installed" : "“mdv” was not installed"
        alert.informativeText = text
        alert.runModal()
    }
}

enum DefaultMarkdownApp {
    static let contentType = "net.daringfireball.markdown"

    static var isDefault: Bool {
        guard let handler = LSCopyDefaultRoleHandlerForContentType(contentType as CFString, .all)?
                .takeRetainedValue() as String? else { return false }
        return handler.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") == .orderedSame
    }

    @discardableResult
    static func makeDefault() -> Bool {
        let id = (Bundle.main.bundleIdentifier ?? "dev.berke.markview") as CFString
        return LSSetDefaultRoleHandlerForContentType(contentType as CFString, .all, id) == noErr
    }
}

@MainActor
enum TextFinderCommand {
    static func perform(_ action: NSTextFinder.Action) {
        if let controller = WorkspaceController.current {
            controller.performFind(action)
        } else {
            // Not a document window: let the responder chain try (e.g. a text field).
            let sender = NSMenuItem()
            sender.tag = action.rawValue
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: sender)
        }
    }
}

enum QuickLookExtension {
    /// Makes sure Finder's Space preview uses MarkView for .md files. Harmless if already
    /// registered; needed when the app bundle was copied in place (e.g. from a zip).
    static func ensureRegistered() {
        guard let appex = Bundle.main.builtInPlugInsURL?.appendingPathComponent("MarkViewQL.appex"),
              FileManager.default.fileExists(atPath: appex.path) else { return }
        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            task.arguments = ["-a", appex.path]
            try? task.run()
            task.waitUntilExit()
        }
    }
}
