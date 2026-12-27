import AppKit
import WebKit

extension NSScreen {
    var displayID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

@MainActor
final class Dashboard: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!
    private var pendingScreen: NSScreen?
    private let defaults = UserDefaults.standard
    private let cache = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".t3/caches", isDirectory: true)
    private lazy var monitor = CacheMonitor(local: cache) { [weak self] value in
        DispatchQueue.main.async { self?.display(value) }
    }
    private lazy var threads = ThreadMonitor { [weak self] data,links in
        DispatchQueue.main.async {
            self?.threadLinks = links
            self?.web.callAsyncJavaScript("window.receiveThreads(data)", arguments:["data":data],
                                          in:nil, in:.page, completionHandler:nil)
        }
    }
    private let flight = FlightBridge()
    private var threadLinks = [String:URL]()
    private var reviewLinks = [String:URL]()
    private var personalMac: UUID? {
        UUID(uuidString: defaults.string(forKey: "personalMac") ?? "")
    }
    private var fullscreen: Bool { window.styleMask.contains(.fullScreen) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        threads.receiveReviews = { [weak self] json,links in
            DispatchQueue.main.async {
                self?.reviewLinks = links
                let saved = self?.defaults.string(forKey:"reviewAssignments") ?? "[]"
                self?.web.callAsyncJavaScript("window.receiveReviews(data, saved)", arguments:["data":json,"saved":saved],
                                              in:nil, in:.page, completionHandler:nil)
            }
        }
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--personal-mac"), flag + 1 < args.count,
           let id = UUID(uuidString: args[flag + 1]) {
            defaults.set(id.uuidString, forKey: "personalMac")
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let menu = NSMenu()
        let appMenu = NSMenu()
        menu.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "Hide Usage Dashboard", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Usage Dashboard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let viewMenu = NSMenu(title: "View")
        menu.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = viewMenu
        viewMenu.addItem(withTitle: "Personal Source…", action: #selector(configureSource), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Reload T3 Data", action: #selector(refresh), keyEquivalent: "r")
        viewMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "dashboard")
        config.userContentController.addScriptMessageHandler(flight, contentWorld:.page, name:"flight")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.underPageBackgroundColor = NSColor(white: 0.07, alpha: 1)
        let saved = NSScreen.screens.first { $0.displayID == defaults.string(forKey: "display") }
        guard let screen = saved ?? NSScreen.main else { NSApp.terminate(nil); return }
        window = NSWindow(contentRect: centered(on: screen),
                          styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.minSize = NSSize(width: 520, height: 440)
        window.title = "Usage Dashboard"
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = web
        window.delegate = self
        window.isReleasedWhenClosed = false
        let page = Bundle.main.url(forResource: "index", withExtension: "html")!
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // AppKit can relocate the first window during activation.
        DispatchQueue.main.async { self.show(on: screen) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake(_:)),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func centered(on screen: NSScreen) -> NSRect {
        let frame = screen.visibleFrame
        let width = min(frame.width * 0.94, 1280), height = min(frame.height * 0.90, 820)
        return NSRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }

    private func show(on screen: NSScreen) {
        if fullscreen {
            if window.screen != screen {
                pendingScreen = screen
                window.toggleFullScreen(nil)
            }
        } else {
            window.setFrame(centered(on: screen), display: true)
            window.toggleFullScreen(nil)
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        defaults.set(window.screen?.displayID, forKey: "display")
        refresh()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        let screen = pendingScreen ?? window.screen ?? NSScreen.main
        pendingScreen = nil
        if let screen { DispatchQueue.main.async { self.show(on: screen) } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if CommandLine.arguments.contains("--in-flight") {
            webView.evaluateJavaScript("document.getElementById('flightTab').click()")
        }
        refresh()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    @objc private func configureSource() {
        let alert = NSAlert()
        alert.messageText = "Personal source"
        alert.informativeText = "Enter a linked T3 environment ID to use its locally cached limits and thread usage. Clear the field for local accounts only."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.stringValue = personalMac?.uuidString.lowercased() ?? ""
        field.placeholderString = "T3 environment ID"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        while alert.runModal() == .alertFirstButtonReturn {
            let input = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !input.isEmpty && UUID(uuidString: input) == nil {
                alert.informativeText = "Use a valid environment UUID or clear the field."
                continue
            }
            defaults.set(UUID(uuidString: input)?.uuidString, forKey: "personalMac")
            refresh()
            break
        }
    }

    @objc private func wake(_ notification: Notification) { refresh() }

    @objc func refresh() {
        web.callAsyncJavaScript("""
            if (document.getElementById("flight")?.hidden !== false) return 0;
            await window.refreshFlight();
            await new Promise(requestAnimationFrame);
            return [...document.querySelectorAll("#flight .flightCard")].filter(card =>
                card.clientHeight > 0 && card.scrollHeight <= card.clientHeight + 1 &&
                card.scrollWidth <= card.clientWidth + 1 && card.getBoundingClientRect().bottom <= innerHeight).length;
            """,arguments:[:],in:nil,in:.page) { [weak self] result in
                guard CommandLine.arguments.contains("--in-flight"), let self else { return }
                // Only report the layout, never project data or script errors.
                let count = (try? result.get()) as? Int ?? 0
                fputs("In Flight rendered \(count) visible cards, fullscreen=\(self.fullscreen).\n",stderr)
            }
        monitor.refresh(environment: personalMac)
    }

    private func display(_ value: CacheMonitor.Snapshot) {
        guard value.environment == personalMac else { return }
        threads.refresh(windows:value.windows, personal:value.personalTurns)
        let screens = NSScreen.screens.map {
            ["id": $0.displayID, "name": $0.localizedName, "size": "\(Int($0.frame.width)) × \(Int($0.frame.height))"]
        }
        let payload: [String: Any] = [
            "data": value.data, "failed": !value.localAvailable,
            "personalMac": personalMac?.uuidString ?? "", "snapshot": value.remoteAvailable,
            "settings": defaults.string(forKey: "settings") ?? "{}",
            "screens": screens, "screen": window.screen?.displayID ?? ""
        ]
        web.callAsyncJavaScript("window.receive(payload)", arguments: ["payload": payload],
                                in: nil, in: .page, completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: String] else { return }
        switch body["action"] {
        case "save":
            if let value = body["value"] { defaults.set(value, forKey: "settings") }
        case "refresh": refresh()
        case "display":
            if let screen = NSScreen.screens.first(where: { $0.displayID == body["value"] }) {
                show(on: screen)
            }
        case "reviewAssignments":
            if let value = body["value"] { defaults.set(value, forKey:"reviewAssignments") }
        case "threadLink", "reviewLink", "flightLink":
            let links = body["action"] == "flightLink" ? flight.links :
                (body["action"] == "threadLink" ? threadLinks : reviewLinks)
            guard let key = body["value"], let url = links[key] else { return }
            if url.scheme == "t3code" {
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.t3tools.t3code").first,
                      let bundle = app.bundleURL else {
                    let alert = NSAlert()
                    alert.messageText = "Open T3 Code first to view this thread."
                    alert.runModal()
                    return
                }
                NSWorkspace.shared.open([url], withApplicationAt:bundle, configuration:NSWorkspace.OpenConfiguration())
            } else if url.scheme == "https" {
                NSWorkspace.shared.open(url)
            }
        case "t3":
            // Only switch windows. Never launch a client or submit work to it.
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.t3tools.t3code").first {
                app.activate(options: [])
            } else {
                let alert = NSAlert()
                alert.messageText = "T3 Code is not running"
                alert.informativeText = "Open T3 Code separately to manage your providers."
                alert.runModal()
            }
        default: break
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Dashboard()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
