// The window and its web view, in the window's process. Anything wrong shows « inconnu ».
import AppKit
import WebKit
import BivouacCore

/// What the scene may ask. Anything else is ignored.
enum SceneMessage: Equatable, Codable, Sendable {
    case ready, open(session: String), task(id: String, done: Bool), start(task: String, folder: String?), answer(request: String, Answer), pitches([String: Int]), error(String)
    /// The window answers by itself: the folder of a session is asked for, a link of a task's text is opened, named by its place in the text and by what the page showed of it.
    case choose(task: String), follow(task: String, start: Int, target: String)
    /// About documents: the window answers by itself too.
    case documents(words: String), memory(words: String), read(document: String, again: Bool), reveal(document: String), copy(id: Int, text: String)
    /// The page shows this version of a plan; the remarks on it, nil when they are not in order. The window keeps them itself: they never go to the icon.
    case seen(plan: String, version: Double), remarks(plan: String, turn: Int, [Remark]?)
    /// From the window itself, never from the page: « inconnu » is shown, and why; a refusal the scene could not show; ⌘Q was pressed.
    case failed(String), unsaid(String), quit
    /// The gear, or ⌘,.
    case settings

    var goesToGhostty: Bool { switch self { case .open, .start: true; default: false } }

    init?(_ body: Any) {
        guard let body = body as? [String: Any], let kind = body["kind"] as? String else { return nil }
        func text(_ key: String, max: Int = 200) -> String? { (body[key] as? String).flatMap { $0.isEmpty || $0.count > max ? nil : $0 } }
        switch kind {
        case "ready": self = .ready
        case "settings": self = .settings
        case "open": guard let id = text("session") else { return nil }; self = .open(session: id)
        case "task": guard let id = text("id"), let done = body["done"] as? Bool else { return nil }; self = .task(id: id, done: done)
        case "start": guard let id = text("task") else { return nil }; self = .start(task: id, folder: nil)
        case "choose": guard let id = text("task") else { return nil }; self = .choose(task: id)
        case "follow": guard let id = text("task"), let start = body["start"] as? Int, let target = text("target", max: 4000) else { return nil }; self = .follow(task: id, start: start, target: target)
        case "documents": guard let words = body["words"] as? String else { return nil }; self = .documents(words: String(words.prefix(200)))
        case "memory": guard let words = body["words"] as? String else { return nil }; self = .memory(words: String(words.prefix(200)))
        case "read": guard let id = text("document", max: 1000) else { return nil }; self = .read(document: id, again: body["again"] as? Bool == true)
        case "reveal": guard let id = text("document", max: 1000) else { return nil }; self = .reveal(document: id)
        case "seen": guard let id = text("plan", max: 1000), let at = body["modifiedAt"] as? Double, at.isFinite else { return nil }; self = .seen(plan: id, version: at)
        case "remarks": guard let id = text("plan", max: 1000), let turn = body["turn"] as? Int else { return nil }; self = .remarks(plan: id, turn: turn, Remark.all(body["remarks"]))
        // Up to a whole document: more than `PAGE_MAX` bytes, for those not understood became three each.
        case "copy": guard let id = body["id"] as? Int, let text = body["text"] as? String, !text.isEmpty, text.utf8.count <= 2_000_000 else { return nil }; self = .copy(id: id, text: text)
        case "decide": guard let id = text("request"), let allow = body["allow"] as? Bool else { return nil }; self = .answer(request: id, allow ? .allow : .refuse)
        case "answer":
            guard let id = text("request"), let all = body["replies"] as? [[String: Any]], !all.isEmpty, all.count <= 20 else { return nil }
            var replies: [AskReply] = []
            // One not understood: none is sent.
            for r in all { guard let picks = r["picks"] as? [String] else { return nil }; replies.append(AskReply(picks: picks, own: r["own"] as? String)) }
            self = .answer(request: id, .replies(replies))
        case "pitches": guard let p = body["pitches"] as? [String: Int], p.count <= 500 else { return nil }; self = .pitches(p)
        case "error": self = .error(String((body["message"] as? String ?? "sans détail").prefix(200)))
        // "shape": a part of the state had the wrong form. The scene already draws that part as unknown.
        default: return nil
        }
    }
}

@MainActor
final class SceneWindow: NSObject {
    private static let readyLimit: Duration = .seconds(5), answerLimit: Duration = .seconds(10), retryGap: Duration = .seconds(300)

    var onMessage: (SceneMessage) -> Void = { _ in }
    var onClose: () -> Void = {}
    /// Asked before the window goes, once the page has sent what was being written. False: it stays.
    var mayLeave: () async -> Bool = { true }

    /// Another page takes the place of the one on view; the state is sent again once it is ready.
    var page: URL { didSet { if page != oldValue, window != nil { reloadedAt = nil; load() } } }
    var textSize = TextSize.normal { didSet { if textSize != oldValue { size() } } }
    private let isDemo: Bool
    private var window: NSWindow?, web: WKWebView?, attempt = 0, isReady = false
    // Suspending: the Mac's sleep is not the scene's silence.
    private let clock = SuspendingClock()
    /// Calls to the scene not answered yet, each with the refusal it carries.
    private var asked: [UUID: String?] = [:]
    private var wanted: String?
    private var reloadedAt: SuspendingClock.Instant?

    init(page: URL, isDemo: Bool) { (self.page, self.isDemo) = (page, isDemo) }

    var isOpen: Bool { window != nil }

    func toggle() {
        // Covered, even in part: bring it forward rather than close what the owner is asking for.
        if let window, window.occlusionState.contains(.visible), !isCovered(window) { close() } else { open() }
    }

    private func isCovered(_ window: NSWindow) -> Bool {
        let id = CGWindowID(window.windowNumber)
        func list(_ option: CGWindowListOption) -> [[String: Any]] { CGWindowListCopyWindowInfo(option, id) as? [[String: Any]] ?? [] }
        guard let b = list(.optionIncludingWindow).first?[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: b) else { return true }
        return BivouacCore.isCovered(frame, by: list([.optionOnScreenAboveWindow, .excludeDesktopElements]))
    }

    func open(quietly: Bool = false) {
        let window = self.window ?? makeWindow()
        if quietly { window.orderFrontRegardless(); return }
        window.deminiaturize(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // macOS may refuse the focus to a process that was not clicked itself: a moment above the others puts the window in front all the same.
        window.level = .floating
        window.orderFrontRegardless()
        Task { try? await Task.sleep(for: .milliseconds(200)); window.level = .normal }
    }

    func close() { leave { [weak self] in self?.window?.close() } }

    private var isLeaving = false
    /// A page that does not answer holds nothing back.
    func leave(_ go: @escaping () -> Void) {
        guard isReady, let web else { return go() }
        guard !isLeaving else { return }
        isLeaving = true
        Task {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                var isOver = false
                func end() { if !isOver { isOver = true; done.resume() } }
                web.callAsyncJavaScript("window.bivouac.leave()", arguments: [:], in: nil, in: .page) { _ in end() }
                Task { try? await Task.sleep(for: .seconds(1)); end() }
            }
            let may = await mayLeave()
            isLeaving = false
            if may { go() }
        }
    }

    /// The owner names a folder, on a sheet of the window.
    func chooseFolder(at start: String, then go: @escaping (String) -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (true, false, false)
        (panel.message, panel.prompt) = ("Le dossier où ouvrir la session", "Ouvrir ici")
        panel.directoryURL = URL(fileURLWithPath: start)
        panel.beginSheetModal(for: window) { if $0 == .OK, let path = panel.url?.path { go(path) } }
    }

    // MARK: To the scene

    func show(_ state: SceneState) {
        guard isReady else { return }
        guard let json = try? JSONEncoder().encode(state) else { return fail("L’état n’a pas pu être transmis à la scène.") }
        call("window.bivouac.receive(JSON.parse(json))", ["json": String(decoding: json, as: UTF8.self)])
    }

    func say(_ text: String, about session: String) {
        guard isReady else { return onMessage(.unsaid(text)) }
        call("window.bivouac.said(id, text)", ["id": session, "text": text], refusal: text)
    }

    /// Of what is read: documents, notes, portrait.
    private func size() {
        guard isReady else { return }
        call("document.documentElement.style.setProperty('--t', size)", ["size": String(textSize.factor)])
    }

    /// Other folders: an open list is asked for again.
    func moved() { if isReady { call("window.bivouac.moved()", [:]) } }

    /// A place of the scene, by its name there, or « chercher ».
    func go(to place: String) { if isReady { call("window.bivouac.place(name)", ["name": place]) } }

    func answer(_ documents: DocumentsView) { hand(documents, to: "documents") }
    func answer(_ memory: MemoryView) { hand(memory, to: "memory") }
    func answer(_ plans: PlansView) { hand(plans, to: "plans") }
    func answer(_ kept: Kept) { hand(kept, to: "kept") }
    func answer(_ page: DocumentPage) { hand(page, to: "page") }

    func copied(_ id: Int, _ isDone: Bool) {
        guard isReady else { return }
        call("window.bivouac.copied(id, ok)", ["id": id, "ok": isDone])
    }

    func answered(_ request: String, _ how: Sent) {
        // The page is starting again: what did not leave is said by the icon.
        let refusal = how == .sent ? nil : "Ta réponse n’est pas partie. Regarde la session."
        guard isReady else { if let refusal { onMessage(.unsaid(refusal)) }; return }
        call("window.bivouac.answered(id, how)", ["id": request, "how": how.rawValue], refusal: refusal)
    }

    /// Opens the request of this session, as soon as the scene is there.
    func ask(_ session: String) {
        guard isReady else { wanted = session; return }
        call("window.bivouac.ask(id)", ["id": session])
    }

    private func hand(_ value: some Encodable, to name: StaticString) {
        guard isReady, let json = try? JSONEncoder().encode(value) else { return }
        call("window.bivouac.\(name)(JSON.parse(json))", ["json": String(decoding: json, as: UTF8.self)])
    }

    /// Values are always arguments, never text of the script.
    private func call(_ body: String, _ arguments: [String: Any], refusal: String? = nil) {
        guard let web else { return }
        let mine = attempt, call = UUID()
        asked.updateValue(refusal, forKey: call)
        // A limit for each call: the answer to one says nothing of the next, which may turn in circles.
        Task {
            try? await Task.sleep(for: Self.answerLimit, clock: clock)
            if asked.keys.contains(call) { fail("La scène ne répond plus.") }
        }
        web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { [weak self] result in
            guard let self, mine == attempt else { return }
            if case .failure(let error) = result {
                let detail = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                fail("Erreur dans la scène : \(detail.prefix(200))")
                return
            }
            asked.removeValue(forKey: call)
            if web.isHidden { web.isHidden = false }
        }
    }

    // MARK: Life

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = "Bivouac"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 760, height: 520)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.backgroundColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.063, alpha: 1) : NSColor(white: 0.79, alpha: 1) }
        window.delegate = self
        let name = isDemo ? "scene-demo" : "scene"
        if !window.setFrameUsingName(name) { window.center() }
        window.setFrameAutosaveName(name)
        self.window = window
        load()
        return window
    }

    private func load() {
        dropWeb()
        window?.contentView = NSView()
        let mine = attempt
        guard FileManager.default.fileExists(atPath: page.path) else { return fail("La scène est absente de l’app.") }
        Task {
            try? await Task.sleep(for: Self.readyLimit)
            if mine == attempt, !isReady, window != nil { fail("La scène n’a pas démarré en 5 secondes.") }
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "local-only", encodedContentRuleList: Self.rules) { [weak self] rules, _ in
            guard let self, mine == attempt, let window else { return }
            // No rules, no page: the scene never runs with the network open.
            guard let rules else { return fail("Le réseau n’a pas pu être fermé à la scène.") }
            let web = makeWeb(rules, frame: window.contentView?.bounds ?? .zero)
            self.web = web
            window.contentView?.addSubview(web)
            window.makeFirstResponder(web)
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
    }

    // One rule per scheme: WebKit's filters have no alternation, and a filter it refuses means no page at all.
    private static let rules = """
    [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}}]
    """

    private func makeWeb(_ rules: WKContentRuleList, frame: NSRect) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.preferences.javaScriptCanOpenWindowsAutomatically = false
        setup.userContentController.add(rules)
        setup.userContentController.add(Ear(self), name: "bivouac")
        // Heard before the scene's own code: an error in its first line counts too.
        setup.userContentController.addUserScript(WKUserScript(source: """
        (() => { const tell = m => webkit.messageHandlers.bivouac.postMessage({ kind: 'error', message: String(m) });
        addEventListener('error', e => { if (e.message) tell(e.message); });
        addEventListener('unhandledrejection', e => tell(e.reason && e.reason.message || e.reason)); })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: frame, configuration: setup)
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        web.underPageBackgroundColor = window?.backgroundColor
        // Shown once it has drawn its first state: no white flash.
        web.isHidden = true
        return web
    }

    private func dropWeb() {
        attempt += 1
        isReady = false
        // A refusal the scene never showed goes back to the icon, which says it itself.
        for case let refusal? in asked.values { onMessage(.unsaid(refusal)) }
        asked = [:]
        guard let web else { return }
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.configuration.userContentController.removeAllUserScripts()
        web.configuration.userContentController.removeAllContentRuleLists()
        web.removeFromSuperview()
        // A script that turns in circles outlives its view, at a full core. WebKit has no public way to end it.
        let end = Selector(("_killWebContentProcessAndResetState"))
        if web.responds(to: end) { web.perform(end) }
        self.web = nil
    }

    private func fail(_ why: String) {
        guard let window else { return }
        // Once by itself, so that a passing error does not leave a dead window. A second one soon after is not passing.
        if reloadedAt.map({ clock.now - $0 > Self.retryGap }) ?? true { reloadedAt = clock.now; return load() }
        dropWeb()
        onMessage(.failed(why))
        window.contentView = UnknownPage(why) { [weak self] in self?.load() }
    }

    fileprivate func heard(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === web, let said = SceneMessage(message.body) else { return }
        switch said {
        case .ready: isReady = true; size()
        case .error(let detail): return fail("Erreur dans la scène : \(detail)")
        default: break
        }
        onMessage(said)
        if said == .ready, let id = wanted { wanted = nil; ask(id) }
    }

    /// Demo only: what the window shows, as a PNG.
    func capture(to url: URL) {
        func write(_ image: NSImage?) {
            guard let tiff = image?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: url)
        }
        if let web { return web.takeSnapshot(with: nil) { image, _ in write(image) } }
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let ground = window?.backgroundColor ?? .black
        write(NSImage(size: view.bounds.size, flipped: false) { r in
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { ground.setFill(); r.fill(); _ = rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil) }
            return true
        })
    }
}

extension SceneWindow: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool { close(); return false }

    func windowWillClose(_ notification: Notification) {
        dropWeb()
        window?.delegate = nil
        window?.contentView = nil
        window = nil
        onClose()
    }
}

extension SceneWindow: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.targetFrame?.isMainFrame == true && action.request.url?.isFileURL == true && action.request.url?.path == page.path && !action.shouldPerformDownload ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === web { fail("Le processus d’affichage s’est arrêté.") }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if webView === web, !isReady { fail("La scène n’a pas pu être chargée.") }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if webView === web, !isReady { fail("La scène n’a pas pu être chargée.") }
    }
}

/// WebKit keeps its handlers alive: this one holds the window weakly.
private final class Ear: NSObject, WKScriptMessageHandler {
    private weak var owner: SceneWindow?
    init(_ owner: SceneWindow) { self.owner = owner }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { owner?.heard(message) }
}

/// Native, so that it stands when the web view does not.
private final class UnknownPage: NSView {
    private let retry: () -> Void

    init(_ why: String, retry: @escaping () -> Void) {
        self.retry = retry
        super.init(frame: .zero)
        let tent = NSImageView(image: TentIcon.image(.unknown))
        tent.imageScaling = .scaleProportionallyUpOrDown
        tent.contentTintColor = .secondaryLabelColor
        tent.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: "Inconnu")
        title.font = .systemFont(ofSize: 26, weight: .regular)
        let reason = NSTextField(wrappingLabelWithString: why)
        reason.font = .systemFont(ofSize: 14)
        reason.textColor = .secondaryLabelColor
        reason.alignment = .center
        reason.isSelectable = true
        let button = NSButton(title: "Réessayer", target: self, action: #selector(again))
        button.controlSize = .large
        button.keyEquivalent = "\r"
        let stack = NSStackView(views: [tent, title, reason, button])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(16, after: tent)
        stack.setCustomSpacing(20, after: reason)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            tent.widthAnchor.constraint(equalToConstant: 90), tent.heightAnchor.constraint(equalToConstant: 90),
            reason.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor), stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }
    @objc private func again() { retry() }
}
