// Music Library Live: a small Mac app that shows the page (page/index.html) in a
// web view and gives it a native bridge (files, commands, Finder, clipboard)
// in place of Claude's desktop API, so the page can read the Music app.
//
// The page updates itself: the app downloads page.json from the repo's latest
// GitHub Release, checks its Ed25519 signature against the public key built
// into this app, and loads it in place of the bundled page. Only pages signed
// with the private key on Brian's Mac are accepted.
import Cocoa
import CryptoKit
import WebKit

// MARK: - Settings filled in by scripts/build-app.sh

let shellVersion = __SHELL_VERSION__   // from app/SHELL_VERSION; bump it when the bridge changes
let signingPublicKey = "__PUBLIC_KEY__"  // from app/public-key.txt
let releasesAPI = URL(string: "https://api.github.com/repos/bmonzing/music-library-live/releases?per_page=20")!
let fallbackFeed = URL(string: "https://github.com/bmonzing/music-library-live/releases/latest/download/page.json")!

// MARK: - Helpers

struct BridgeError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

/// Appends a line to ~/Library/Logs/Music Library Live.log (kept under 1 MB).
func logLine(_ s: String) {
    let path = expand("~/Library/Logs/Music Library Live.log")
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = f.string(from: Date()) + "  " + s + "\n"
    if let a = try? FileManager.default.attributesOfItem(atPath: path), ((a[.size] as? NSNumber)?.intValue ?? 0) > 1_000_000 {
        try? FileManager.default.removeItem(atPath: path)
    }
    if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
    else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
}

// MARK: - Page updates

enum Page {
    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music Library Live", isDirectory: true)
    }
    static var bundledVersion: Int { Int(Bundle.main.infoDictionary?["MLLPageVersion"] as? String ?? "") ?? 0 }
    static var installedVersion: Int {
        guard let s = try? String(contentsOf: supportDir.appendingPathComponent("page.version"), encoding: .utf8) else { return 0 }
        return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// The page to show: a downloaded one when it is newer than the bundled one.
    static func current() -> (file: URL, dir: URL, version: Int) {
        let dl = supportDir.appendingPathComponent("index.html")
        if installedVersion > bundledVersion, FileManager.default.fileExists(atPath: dl.path) {
            return (dl, supportDir, installedVersion)
        }
        let res = Bundle.main.resourceURL!
        return (res.appendingPathComponent("index.html"), res, bundledVersion)
    }

    /// What the signature covers: a header naming the version and the minimum shell, then the page.
    static func signedMessage(version: Int, minShell: Int, html: String) -> Data {
        Data("music-library-live page v\(version) shell \(minShell)\n".utf8) + Data(html.utf8)
    }

    static func verify(version: Int, minShell: Int, html: String, signature: String) -> Bool {
        guard let kd = Data(base64Encoded: signingPublicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: kd),
              let sd = Data(base64Encoded: signature) else { return false }
        return key.isValidSignature(sd, for: signedMessage(version: version, minShell: minShell, html: html))
    }

    /// Fetches the feed; installs a newer, correctly signed page. Calls back on the main queue
    /// with the new version, or nil (up to date, offline, rejected). `quiet` = no "up to date" note.
    /// Finds the page.json of the newest page release through GitHub's API (fresh), or the
    /// /latest/download link (can lag a few minutes behind a new release) when the API fails.
    static func feed(_ got: @escaping (URL) -> Void) {
        var req = URLRequest(url: releasesAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            var best: (Int, URL)? = nil
            if (resp as? HTTPURLResponse)?.statusCode == 200, let data = data,
               let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for r in list where (r["draft"] as? Bool) != true && (r["prerelease"] as? Bool) != true {
                    guard let tag = r["tag_name"] as? String, tag.hasPrefix("page-v"), let n = Int(tag.dropFirst(6)),
                          let assets = r["assets"] as? [[String: Any]],
                          let a = assets.first(where: { ($0["name"] as? String) == "page.json" }),
                          let s = a["browser_download_url"] as? String, let u = URL(string: s) else { continue }
                    if best == nil || n > best!.0 { best = (n, u) }
                }
            }
            got(best?.1 ?? fallbackFeed)
        }.resume()
    }

    static func check(_ done: @escaping (_ installed: Int?, _ note: String) -> Void) {
        let have = current().version
        feed { url in
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        URLSession.shared.dataTask(with: req) { data, resp, error in
            func finish(_ v: Int?, _ note: String) { logLine("update check: " + note); DispatchQueue.main.async { done(v, note) } }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard let data = data, code == 200 else {
                return finish(nil, "couldn't reach GitHub (" + (error?.localizedDescription ?? "HTTP \(code)") + ")")
            }
            guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let v = (j["version"] as? NSNumber)?.intValue, let html = j["html"] as? String,
                  let sig = j["signature"] as? String else { return finish(nil, "the update file was unreadable") }
            let minShell = (j["minShell"] as? NSNumber)?.intValue ?? 0
            if v <= have { return finish(nil, "up to date (page version \(have))") }
            if minShell > shellVersion { return finish(nil, "page version \(v) needs a newer app (shell \(minShell)); install the latest app from the repo's Releases") }
            guard verify(version: v, minShell: minShell, html: html, signature: sig) else {
                return finish(nil, "page version \(v) REJECTED: signature doesn't match")
            }
            do {
                try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
                try html.write(to: supportDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
                try String(v).write(to: supportDir.appendingPathComponent("page.version"), atomically: true, encoding: .utf8)
                finish(v, "installed page version \(v)")
            } catch {
                finish(nil, "couldn't save page version \(v): \(error.localizedDescription)")
            }
        }.resume()
        }
    }
}

// MARK: - Bridge for the page

extension Notification.Name { static let mllReloadPage = Notification.Name("MLLReloadPage") }

final class Bridge: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else {
            replyHandler(nil, "EINVAL: bad message"); return
        }
        let args = body["args"] as? [Any] ?? []
        if ["reveal", "copy", "reloadPage"].contains(cmd) {
            do { replyHandler(try Bridge.onMain(cmd, args), nil) } catch { replyHandler(nil, "\(error)") }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var result: Any? = nil
            var failure: String? = nil
            do { result = try Bridge.run(cmd, args) } catch { failure = "\(error)" }
            DispatchQueue.main.async { replyHandler(result, failure) }
        }
    }

    static func str(_ a: [Any], _ i: Int) throws -> String {
        guard i < a.count, let s = a[i] as? String else { throw BridgeError("EINVAL: argument \(i)") }
        return s
    }

    static func onMain(_ cmd: String, _ a: [Any]) throws -> Any? {
        switch cmd {
        case "reveal":
            let p = expand(try str(a, 0))
            guard FileManager.default.fileExists(atPath: p) else { throw BridgeError("ENOENT: \(p)") }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
            return true
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(try str(a, 0), forType: .string)
            return true
        case "reloadPage":
            DispatchQueue.main.async { NotificationCenter.default.post(name: .mllReloadPage, object: nil) }
            return true
        default:
            throw BridgeError("EINVAL: \(cmd)")
        }
    }

    static func run(_ cmd: String, _ a: [Any]) throws -> Any? {
        let fm = FileManager.default
        switch cmd {
        case "log":
            logLine("page: " + (try str(a, 0)))
            return true
        case "homedir":
            return NSHomeDirectory()
        case "mkdir":
            try fm.createDirectory(atPath: expand(try str(a, 0)), withIntermediateDirectories: true)
            return true
        case "writeFile":
            try (try str(a, 1)).write(toFile: expand(try str(a, 0)), atomically: true, encoding: .utf8)
            return true
        case "readFile":
            let p = expand(try str(a, 0))
            guard fm.fileExists(atPath: p) else { throw BridgeError("ENOENT: \(p)") }
            return try String(contentsOfFile: p, encoding: .utf8)
        case "stat":
            let p = expand(try str(a, 0))
            guard let at = try? fm.attributesOfItem(atPath: p) else { throw BridgeError("ENOENT: \(p)") }
            let m = (at[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return ["mtimeMs": m * 1000, "size": (at[.size] as? NSNumber)?.doubleValue ?? 0]
        case "rename":
            let from = expand(try str(a, 0)), to = expand(try str(a, 1))
            if fm.fileExists(atPath: to) {
                _ = try fm.replaceItemAt(URL(fileURLWithPath: to), withItemAt: URL(fileURLWithPath: from))
            } else {
                try fm.moveItem(atPath: from, toPath: to)
            }
            return true
        case "exec":
            let timeoutMs = (a.count > 1 ? (a[1] as? NSNumber)?.doubleValue : nil) ?? 60000
            return try exec(try str(a, 0), timeoutMs / 1000)
        default:
            throw BridgeError("EINVAL: unknown command \(cmd)")
        }
    }

    static func exec(_ command: String, _ timeout: Double) throws -> [String: Any] {
        let started = Date()
        let short = command.components(separatedBy: "/").last ?? command
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        try p.run()
        var od = Data(), ed = Data()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { od = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); DispatchQueue.global().async { ed = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let pid = p.processIdentifier
        let killer = DispatchWorkItem {
            guard p.isRunning else { return }
            // End the shell's children (osascript) too, so their pipes close.
            let k = Process()
            k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            k.arguments = ["-KILL", "-P", String(pid)]
            try? k.run(); k.waitUntilExit()
            p.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        p.waitUntilExit()
        killer.cancel()
        _ = g.wait(timeout: .now() + 3)  // never hang on a pipe a stray child keeps open
        let errText = String(decoding: ed, as: UTF8.self)
        if p.terminationStatus != 0 || !short.hasPrefix("nowplaying") {
            logLine(String(format: "exec (%.1fs, code %d): ", Date().timeIntervalSince(started), p.terminationStatus)
                    + short + (errText.isEmpty ? "" : "  stderr: " + errText.prefix(300)))
        }
        return ["stdout": String(decoding: od, as: UTF8.self), "stderr": errText, "code": Int(p.terminationStatus)]
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView!
    let bridge = Bridge()
    var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        logLine("launch: app shell \(shellVersion), bundled page \(Page.bundledVersion), installed page \(Page.installedVersion), macOS "
                + ProcessInfo.processInfo.operatingSystemVersionString)
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Music Library Live"
        window.minSize = NSSize(width: 900, height: 600)
        window.center()
        window.setFrameAutosaveName("MusicLibraryLiveMain")
        loadPage()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NotificationCenter.default.addObserver(forName: .mllReloadPage, object: nil, queue: .main) { [weak self] _ in self?.loadPage() }
        // Check for a newer page now and every 6 hours.
        checkForUpdate(manual: false)
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkForUpdate(manual: false) }
    }

    /// Builds a fresh web view for the current page (bundled or downloaded).
    func loadPage() {
        let page = Page.current()
        let ucc = WKUserContentController()
        ucc.addScriptMessageHandler(bridge, contentWorld: .page, name: "bridge")
        ucc.addUserScript(WKUserScript(
            source: "window.__mllPageVersion=\(page.version);"
                + "window.__native=function(cmd){var a=Array.prototype.slice.call(arguments,1);return window.webkit.messageHandlers.bridge.postMessage({cmd:cmd,args:a})};"
                + "window.addEventListener('error',function(e){window.__native('log','JS error: '+e.message+' @'+e.lineno)});"
                + "window.addEventListener('unhandledrejection',function(e){window.__native('log','Unhandled: '+(e.reason&&e.reason.message||e.reason))});",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = ucc
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = self
        if #available(macOS 13.3, *) { w.isInspectable = true }
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web = w
        window.contentView = w
        logLine("loading page version \(page.version) from " + (page.dir == Page.supportDir ? "update" : "app"))
        w.loadFileURL(page.file, allowingReadAccessTo: page.dir)
    }

    func checkForUpdate(manual: Bool) {
        Page.check { [weak self] installed, note in
            guard let self = self else { return }
            if let v = installed {
                if manual { self.loadPage() }
                else { self.web.evaluateJavaScript("window.__mllUpdateReady && window.__mllUpdateReady(\(v))") }
            } else if manual {
                let a = NSAlert()
                a.messageText = note.hasPrefix("up to date") ? "Music Library Live is up to date" : "Couldn't update"
                a.informativeText = note.prefix(1).uppercased() + note.dropFirst() + "."
                a.runModal()
            }
        }
    }

    @objc func checkMenu(_ sender: Any?) { checkForUpdate(manual: true) }
    @objc func reload(_ sender: Any?) { loadPage() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { logLine("page failed: \(error)") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { logLine("page failed to load: \(error)") }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let u = action.request.url,
           u.scheme == "https" || u.scheme == "http" {
            NSWorkspace.shared.open(u)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String) -> NSMenu {
            let item = NSMenuItem(); main.addItem(item)
            let m = NSMenu(title: title); item.submenu = m; return m
        }
        let app = sub("Music Library Live")
        app.addItem(withTitle: "About Music Library Live", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let check = app.addItem(withTitle: "Check for Updates…", action: #selector(checkMenu(_:)), keyEquivalent: "")
        check.target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Music Library Live", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Music Library Live", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = sub("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let view = sub("View")
        let r = view.addItem(withTitle: "Reload", action: #selector(reload(_:)), keyEquivalent: "r")
        r.target = self
        let win = sub("Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
