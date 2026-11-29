// Media Cleanup — native macOS wrapper.
// Starts the bundled Python server (read-only, localhost only) and shows the page in its own window.
import Cocoa
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    var server: Process?
    var port: Int?
    var downloadDest: [ObjectIdentifier: URL] = [:]
    var quitting = false

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        buildWindow()
        startServer()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ note: Notification) {
        quitting = true
        server?.terminate()
    }

    // MARK: server
    func pythonPath() -> String? {
        let fm = FileManager.default
        // Homebrew's Python first, then Apple's (part of the Xcode Command Line Tools, which Homebrew requires).
        // MEDIA_CLEANUP_PYTHON overrides both. Only the standard library is used (Python 3.9+).
        var candidates = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        if let custom = ProcessInfo.processInfo.environment["MEDIA_CLEANUP_PYTHON"] { candidates.insert(custom, at: 0) }
        // /usr/bin/python3 is only a stub until the Command Line Tools are installed
        let cltReady = fm.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/python3")
            || fm.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/python3")
        return candidates.first { fm.isExecutableFile(atPath: $0) && ($0 != "/usr/bin/python3" || cltReady) }
    }

    func startServer() {
        guard let py = pythonPath(), let res = Bundle.main.resourcePath else {
            return fail("Python 3 was not found. Install the Command Line Tools (xcode-select --install) or run: brew install python")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Media Cleanup")
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = [res + "/server.py", "--port", "0"]
        p.currentDirectoryURL = URL(fileURLWithPath: res)
        var env = ProcessInfo.processInfo.environment
        env["MEDIA_CLEANUP_DATA"] = support.path
        env["MEDIA_CLEANUP_PARENT"] = String(ProcessInfo.processInfo.processIdentifier)
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PYTHONPATH"] = res
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        let logPath = support.appendingPathComponent("server.log").path
        FileManager.default.createFile(atPath: logPath, contents: nil)   // fresh log each launch
        p.standardError = FileHandle(forWritingAtPath: logPath) ?? FileHandle.nullDevice
        var buffer = ""
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let self = self, let s = String(data: h.availableData, encoding: .utf8), !s.isEmpty else { return }
            buffer += s
            if self.port == nil, let r = buffer.range(of: #"PORT=(\d+)"#, options: .regularExpression) {
                let n = Int(buffer[r].dropFirst(5)) ?? 0
                self.port = n
                DispatchQueue.main.async {
                    self.webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(n)/")!))
                }
            }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self = self, !self.quitting else { return }
                self.fail("The background server stopped (code \(proc.terminationStatus)). See ~/Library/Application Support/Media Cleanup/server.log")
            }
        }
        do { try p.run(); server = p } catch { fail("Could not start the server: \(error.localizedDescription)") }
    }

    func fail(_ msg: String) {
        let a = NSAlert()
        a.messageText = "Media Cleanup"
        a.informativeText = msg
        a.runModal()
        NSApp.terminate(nil)
    }

    // MARK: window
    func buildWindow() {
        let cfg = WKWebViewConfiguration()
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        cfg.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.loadHTMLString("<body style='font:15px -apple-system;color:#888;display:flex;height:100vh;margin:0;align-items:center;justify-content:center;background:transparent'>Starting…</body>", baseURL: nil)

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Media Cleanup"
        window.minSize = NSSize(width: 720, height: 480)
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("MediaCleanupMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Media Cleanup", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Media Cleanup", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Media Cleanup", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Reload", action: #selector(reload), keyEquivalent: "r")
        view.addItem(withTitle: "Open in Browser", action: #selector(openInBrowser), keyEquivalent: "b")
        viewItem.submenu = view

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        NSApp.windowsMenu = win

        let helpItem = NSMenuItem(); main.addItem(helpItem)
        let help = NSMenu(title: "Help")
        help.addItem(withTitle: "Email Support…", action: #selector(emailSupport), keyEquivalent: "")
        help.addItem(withTitle: "WhatsApp Support…", action: #selector(whatsappSupport), keyEquivalent: "")
        help.addItem(.separator())
        help.addItem(withTitle: "Media Cleanup on GitHub", action: #selector(openRepo), keyEquivalent: "")
        help.addItem(withTitle: "Tech Next Masters Website", action: #selector(openWebsite), keyEquivalent: "")
        helpItem.submenu = help
        NSApp.helpMenu = help
        NSApp.mainMenu = main
    }

    @objc func reload() { webView.reload() }

    // MARK: brand + support
    static let supportEmail = "technextmaster@gmail.com"
    static let whatsapp = "https://wa.me/8801920820604"
    static let repo = "https://github.com/mrkivan/media-cleanup"
    static let website = "https://tnm-landing.vercel.app"

    @objc func showAbout() {
        let credits = NSMutableAttributedString(string: "Free and open source (MIT) · by Tech Next Masters\n\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        for (label, url) in [("Email support", "mailto:\(Self.supportEmail)"), ("WhatsApp +880 1920-820604", Self.whatsapp),
                             ("GitHub", Self.repo), ("Website", Self.website)] {
            credits.append(NSAttributedString(string: label, attributes: [.link: URL(string: url)!, .font: NSFont.systemFont(ofSize: 11)]))
            credits.append(NSAttributedString(string: "   "))
        }
        let centered = NSMutableParagraphStyle(); centered.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func emailSupport() {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let subject = "Media Cleanup \(v) support".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        NSWorkspace.shared.open(URL(string: "mailto:\(Self.supportEmail)?subject=\(subject)")!)
    }
    @objc func whatsappSupport() { NSWorkspace.shared.open(URL(string: Self.whatsapp)!) }
    @objc func openRepo() { NSWorkspace.shared.open(URL(string: Self.repo)!) }
    @objc func openWebsite() { NSWorkspace.shared.open(URL(string: Self.website)!) }
    @objc func openInBrowser() {
        if let n = port { NSWorkspace.shared.open(URL(string: "http://127.0.0.1:\(n)/")!) }
    }

    // MARK: navigation — keep the app on localhost; open anything else in the default browser
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        if let url = action.request.url, let scheme = url.scheme, ["mailto", "tel", "whatsapp"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }
        if let url = action.request.url, let host = url.host, host != "127.0.0.1", host != "localhost",
           url.scheme == "http" || url.scheme == "https" {
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: downloads (exported scripts / lists) -> ~/Downloads, then reveal in Finder
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var dest = dir.appendingPathComponent(suggestedFilename)
        var i = 1
        let stem = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent("\(stem) (\(i)).\(ext)"); i += 1
        }
        downloadDest[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let dest = downloadDest.removeValue(forKey: ObjectIdentifier(download)) {
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDest.removeValue(forKey: ObjectIdentifier(download))
        let a = NSAlert(); a.messageText = "Download failed"; a.informativeText = error.localizedDescription; a.runModal()
    }

    // target="_blank" links: open in the default browser instead of a new web view
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { NSWorkspace.shared.open(url) }
        return nil
    }

    // MARK: JS dialogs and file picker
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.runModal(); completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { r in completionHandler(r == .OK ? panel.urls : nil) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
