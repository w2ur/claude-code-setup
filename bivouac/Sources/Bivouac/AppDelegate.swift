// The icon, its menu, and the wiring between reader, window, bubble, alert and terminals.
import AppKit
import BivouacCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private let reader: Reader
    private let scene: SceneProcess
    private let pitches: Pitches
    private let settings: Settings, settingsWindow: SettingsWindow
    private let bubble = Bubble(), notch = Notch(), inbox = Inbox()
    /// The session whose request the bubble lays out.
    private var asked: String?
    private var alerts = Alerts()
    private var item: NSStatusItem!, hotKey: HotKey!, shown: Overall?
    /// For the demo's report: what the window and the alert say.
    private var failure: String?, alerted: String?
    private var signals: [any DispatchSourceSignal] = []

    var isInDock: Bool { settings.now.isInDock }

    init(options: LaunchOptions) {
        self.options = options
        reader = Reader(makeSource(options))
        settings = Settings(options)
        settingsWindow = SettingsWindow(settings)
        scene = SceneProcess(options, settings.now)
        pitches = Pitches(isDemo: options.demo != nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "bivouac"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        // On the way down: the same press takes the keys from an open bubble, and must close it, not reopen it.
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        NSApp.mainMenu = mainMenu()
        refresh()

        hotKey = HotKey(settings.now.shortcut) { [weak self] in self?.scene.toggle() }
        settings.pauseKeys = { [weak self] in self?.hotKey.pause() }
        settings.tryKeys = { [weak self] in self?.hotKey.use($0) == .registered ? nil : "\($0.words) est déjà pris par une autre app." }
        settings.onChange = { [weak self] in self?.changed(from: $0) }
        settingsWindow.onClose = { [weak self] in self?.settingsClosed() }
        scene.hasCompany = { [weak self] in self?.settingsWindow.isOpen == true }
        reader.preferences = { [weak self] in self?.settings.now ?? Preferences() }
        (bubble.look, notch.time) = (settings.now.look, settings.now.alertTime)
        reader.onChange = { [weak self] isNew in
            if isNew, let scene = self?.reader.last?.scene { self?.inbox.settle(scene.sessions, readAt: scene.readAt) }
            // Another Bivouac may have held the place, and gone.
            if isNew, let self, self.options.demo == nil, !self.inbox.isOpen { self.inbox.open() }
            self?.refresh()
            if self?.isSilent == true { self?.notch.hush() }
            if isNew { self?.sendState(); self?.announce() }
        }
        scene.onMessage = { [weak self] in self?.heard($0) }
        scene.onToggle = { [weak self] isOpen in
            self?.failure = nil
            self?.setFull()
            // The last reading at once, a full one as soon as it is there.
            if isOpen { self?.sendState(); self?.reader.read() }
        }
        bubble.onToggle = { [weak self] in
            guard let self else { return }
            setFull()
            if bubble.isShown { reader.read() } else { asked = nil }
        }
        notch.isSeen = { [weak self] id in
            guard let self else { return true }
            return await Ghostty.isInFront(reader.target(for: id))
        }
        notch.onGo = { [weak self] in self?.reply(to: $0) }
        notch.onAnswer = { [weak self] in await self?.answer($0, $1) ?? .unfit }
        inbox.onChange = { [weak self] in
            guard let self else { return }
            refresh(); sendState(); keepAlerts(); reader.read()
        }
        if options.demo == nil { inbox.open() }
        scene.onStuck = { [weak self] in self?.alert("La fenêtre ne s’ouvre pas", "L’app a été déplacée ou remplacée : quitte Bivouac et ouvre-le à nouveau.") }
        // build.sh and the system stop the app this way: the same end as « Quitter ».
        on(SIGTERM) { [weak self] in self?.endChildren(); exit(0) }
        reader.start(watching: options.demo == nil ? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/sessions") : nil)
        if options.demo != nil { listenToSignals() }
    }

    func applicationWillTerminate(_ notification: Notification) { endChildren() }

    /// The window, and a `claude agents` that hangs: nothing else would ever stop it. It leads a group, which goes too.
    private func endChildren() {
        inbox.close()
        var children = [pid_t](repeating: 0, count: 64)
        proc_listchildpids(getpid(), &children, Int32(MemoryLayout<pid_t>.stride * children.count))
        for child in children where child > 0 { kill(-child, SIGKILL); kill(child, SIGKILL) }
    }

    /// The Dock, or opened again from the Finder while it already runs.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { scene.open(); return false }

    /// From the app switcher too, an open window comes forward. A closed one stays closed: macOS also activates an app on its own.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard !scene.isLending, alerted == nil, !settingsWindow.isOpen else { return }
        // Chosen by macOS because the window has just gone: nothing to show, the focus goes back.
        if scene.isOpen { scene.open() } else if scene.hasJustEnded { NSApp.hide(nil) }
    }

    /// Gone elsewhere meanwhile: closing Réglages later has no reason to bring the scene forward.
    func applicationDidResignActive(_ notification: Notification) { isFromScene = false }

    private func setFull() { reader.isFull = scene.isOpen || bubble.isShown }

    // MARK: Icon

    private func refresh() {
        let now = reader.overall
        if now != shown {
            shown = now
            item.button?.image = TentIcon.image(now)
        }
        let waiting = waiting().count
        let badge = now == .unknown ? "?" : waiting > 0 ? "\(waiting)" : nil
        if NSApp.dockTile.badgeLabel != badge { NSApp.dockTile.badgeLabel = badge }
        bubble.update(bubbleView)
        var words = now == .waits && waiting > 1 ? "\(waiting) sessions t’attendent" : TentIcon.words(now)
        if let why = reader.why { words += " : " + why.prefix(1).lowercased() + why.dropFirst() }
        if item.button?.toolTip != words {
            item.button?.toolTip = words
            item.button?.setAccessibilityLabel("Bivouac. " + words)
        }
    }

    /// The last reading, with what each session asks.
    private var state: SceneState? {
        guard var scene = reader.last?.scene else { return nil }
        if options.demo == nil { scene.sessions = inbox.filled(scene.sessions) }
        return scene
    }

    private func sendState() {
        guard scene.isOpen, var state else { return }
        state.pitches = pitches.all
        scene.show(state)
    }

    private func waiting() -> [SessionView] {
        reader.overall == .unknown && reader.last?.scene.sessions == nil ? [] : (state?.sessions ?? []).filter { $0.state == .waits }
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            // Lent for one click: a menu left on the item would take the left click too.
            item.menu = menu()
            item.button?.performClick(nil)
            item.menu = nil
        } else if bubble.isShown {
            bubble.close()
        } else if !bubble.hasJustClosed, let button = item.button {
            bubble.show(under: button, bubbleView)
        }
    }

    private func bubbleView(_ arrowX: CGFloat) -> BubbleView {
        // Limits and tasks age too: past a minute they are read again before they are shown.
        let age = reader.age, waits = waiting()
        // Kept through a reading that failed; another only once this one has nothing to answer.
        if reader.last?.scene.sessions != nil, !waits.contains(where: { $0.id == asked && $0.request != nil }) { asked = waits.first { $0.request != nil }?.id }
        return BubbleView(summary: Summary(state, isFresh: reader.isFresh, isFull: reader.last?.isFull == true && age <= Reader.tooOld, why: reader.why, now: epochNow() - age / .milliseconds(1), answered: inbox.answered, asked: asked),
                   arrowX: arrowX, key: hotKey?.outcome == .registered ? settings.now.shortcut.words : nil,
                   go: { [weak self] in self?.bubble.close(); self?.go(to: $0, fromMenu: true) },
                   open: { [weak self] in self?.bubble.close(); self?.scene.open() }, settings: { [weak self] in self?.bubble.close(); self?.openSettings() },
                   asked: asked, answer: { [weak self] in await self?.answer($0, $1) ?? .unfit },
                   unfold: { [weak self] id, inWindow in
                       guard let self else { return }
                       if inWindow { bubble.close(); show(id) } else { asked = id; bubble.update(bubbleView) }
                   })
    }

    // MARK: Answering

    /// The request of this session, laid out in the window.
    private func show(_ session: String) { scene.open(); sendState(); scene.ask(session) }

    /// From the alert: short ones in the bubble, the others in the window, and without a request, its terminal.
    private func reply(to session: SessionView) {
        guard let request = session.request else { return go(to: session.id, fromMenu: true) }
        guard request.tool != nil || request.fitsBubble, let button = item.button else { return show(session.id) }
        asked = session.id
        if bubble.isShown { bubble.update(bubbleView) } else { bubble.show(under: button, bubbleView) }
    }

    private func answer(_ id: String, _ answer: Answer, fromScene: Bool = false) async -> Sent {
        let how = await sent(id, answer)
        refresh()
        if fromScene, scene.isOpen { scene.answered(id, how) }
        sendState()
        guard how != .sent, !(fromScene && scene.isOpen) else { return how }
        alert("La réponse n’est pas partie", how == .tooLate ? "La session a déjà eu sa réponse au terminal, ou elle n’est plus là." : how == .unsure ? "L’état de la session n’a pas pu être lu. Réponds au terminal." : "Cette réponse ne va pas avec la question.")
        return how
    }

    private func sent(_ id: String, _ answer: Answer) async -> Sent {
        if options.demo != nil { await reader.pretend(answered: id); return .sent }
        guard let request = inbox.requests.first(where: { $0.view.id == id }) else { return .tooLate }
        let now = await reader.asNow(request.sessionId), can = canSend(request, session: now?.session, readAt: now?.readAt ?? 0)
        if can == .tooLate { inbox.drop(id) }
        return can == .sent ? await inbox.answer(id, answer) : can
    }

    // MARK: Alert under the notch

    private var isSilent: Bool {
        let t = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return !settings.now.hasAlerts || settings.now.quiet.holds(at: (t.hour ?? 0) * 60 + (t.minute ?? 0))
    }

    private func keepAlerts() { notch.keep(state?.sessions, readAt: reader.last?.scene.readAt ?? 0) }

    /// One alert per question. The dates of a reading count from its own clock.
    private func announce() {
        guard let scene = state, let sessions = scene.sessions else { return }
        let news = alerts.news(sessions, now: scene.readAt ?? epochNow())
        keepAlerts()
        if !isSilent { news.forEach(notch.add) }
    }

    // MARK: Réglages

    /// Each choice is in force at once.
    private func changed(from old: Preferences) {
        let now = settings.now
        scene.preferences = now
        bubble.look = now.look
        settingsWindow.dress()
        notch.time = now.alertTime
        if !now.hasAlerts { notch.clear() } else if isSilent { notch.hush() }
        if now.isInDock != old.isInDock { dock(now.isInDock) }
        if now.claude != old.claude || now.folders != old.folders { reader.read() }
        refresh()
    }

    /// Without its Dock icon the app loses the focus, and its window would go behind.
    private func dock(_ isShown: Bool) {
        let cameFromScene = isFromScene
        NSApp.setActivationPolicy(isShown ? .regular : .accessory)
        DispatchQueue.main.async { [weak self] in if let self, settingsWindow.isOpen { isFromScene = cameFromScene; settingsWindow.open() } }
    }

    /// ⌘, was pressed in the scene: closed, the focus goes back there. Otherwise to the app the owner was in.
    private var isFromScene = false
    @objc private func openSettings() { isFromScene = false; settingsWindow.open() }
    private func settingsClosed() {
        if isFromScene, scene.isOpen { scene.open() } else if NSApp.isActive, NSApp.modalWindow == nil { NSApp.hide(nil) }
    }

    /// Bivouac now has a menu bar when it is in front.
    private func mainMenu() -> NSMenu {
        let bar = NSMenu(), holder = NSMenuItem(), menu = NSMenu(title: "Bivouac")
        for (title, action, key) in [("Afficher Bivouac", #selector(showWindow), "n"), ("Réglages…", #selector(openSettings), ","), ("Quitter Bivouac", #selector(quit), "q")] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        holder.submenu = menu
        bar.addItem(holder)
        // For the field of the bubble and the alert.
        let edit = NSMenu(title: "Édition"), second = NSMenuItem()
        for (title, action, key) in [("Couper", #selector(NSText.cut), "x"), ("Copier", #selector(NSText.copy(_:)), "c"), ("Coller", #selector(NSText.paste), "v"), ("Tout sélectionner", #selector(NSText.selectAll), "a")] { edit.addItem(withTitle: title, action: action, keyEquivalent: key) }
        second.submenu = edit
        bar.addItem(second)
        let window = NSMenu(title: "Fenêtre"), third = NSMenuItem()
        window.addItem(withTitle: "Fermer", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        third.submenu = window
        bar.addItem(third)
        return bar
    }

    @objc private func showWindow() { scene.open() }

    // MARK: Menu

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector? = nil, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.isEnabled = action != nil
            menu.addItem(item)
            return item
        }
        let waiting = waiting()
        if let why = reader.why { add("Inconnu").subtitle = why }
        for session in waiting {
            let line = add(session.name.count > 48 ? session.name.prefix(47) + "…" : session.name, #selector(goToSession))
            line.subtitle = session.reason ?? "attend"
            line.representedObject = session.id
        }
        if waiting.isEmpty, reader.overall != .unknown { _ = add("Aucune session ne t’attend") }
        menu.addItem(.separator())
        let keys = settings.now.shortcut
        let open = add(scene.isOpen ? "Fermer Bivouac" : "Afficher Bivouac", #selector(toggleWindow), key: hotKey.outcome == .registered && keys.key.count == 1 ? keys.key.lowercased() : "")
        let flags: [(UInt32, NSEvent.ModifierFlags)] = [(Shortcut.control, .control), (Shortcut.option, .option), (Shortcut.shift, .shift), (Shortcut.command, .command)]
        open.keyEquivalentModifierMask = NSEvent.ModifierFlags(flags.filter { keys.modifiers & $0.0 != 0 }.map(\.1))
        switch hotKey.outcome {
        case .registered: break
        case .taken: open.subtitle = "\(keys.words) est déjà pris par une autre app"
        case .failed(let status): open.subtitle = "\(keys.words) indisponible (erreur \(status))"
        }
        _ = add("Réglages…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        _ = add("Quitter Bivouac", #selector(quit), key: "q")
        return menu
    }

    @objc private func goToSession(_ line: NSMenuItem) { if let id = line.representedObject as? String { go(to: id, fromMenu: true) } }
    @objc private func toggleWindow() { if scene.isOpen { scene.close() } else { scene.open() } }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: From the scene

    private func heard(_ message: SceneMessage) {
        switch message {
        case .ready: failure = nil; sendState()
        case .open(let session): go(to: session)
        case .task(let id, let done): reader.setTask(id: id, done: done)
        case .start(let task, let folder): start(task, in: folder)
        case .answer(let request, let said): Task { _ = await answer(request, said, fromScene: true) }
        case .pitches(let new): pitches.all = new
        case .failed(let why): failure = why
        case .unsaid(let refusal): alert("Cela n’a pas abouti", refusal)
        case .quit: quit()
        case .settings: isFromScene = true; settingsWindow.open()
        case .error, .choose, .follow, .documents, .memory, .read, .reveal, .copy, .seen, .remarks: break
        }
    }

    /// The scene shows a refusal on the tent. From the menu, or with no such tent on view, an alert does.
    private func go(to session: String, fromMenu: Bool = false) {
        Task {
            guard let refusal = await Ghostty.go(to: reader.target(for: session), claude: reader.claude()) else { return }
            let hasTent = reader.isFresh && reader.last?.scene.sessions?.contains { $0.id == session } == true
            if scene.isOpen, hasTent, !fromMenu { scene.say(refusal, about: session) } else { alertNoWay(refusal) }
        }
    }

    /// Shown on the task itself, or by an alert when the window has gone meanwhile.
    private func start(_ task: String, in folder: String?) {
        Task {
            guard let refusal = await Ghostty.start(reader.start(task, in: folder), claude: reader.claude()) else { return }
            if scene.isOpen { scene.say(refusal, about: task) } else { alert("La session n’a pas pu être ouverte", refusal) }
        }
    }

    private func alertNoWay(_ refusal: String) { alert("Impossible d’aller au terminal", refusal) }

    private func alert(_ title: String, _ text: String) {
        // One at a time: each refused click would otherwise queue another, back as soon as one is closed.
        guard alerted == nil else { return }
        alerted = text
        // From the run loop, not from a task: a modal inside a task would stop the reads and the icon's ageing.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = text
                NSApp.activate()
                // The window belongs to another process, and may be in front.
                alert.window.level = .floating
                alert.runModal()
                self.alerted = nil
            }
        }
    }

    // MARK: Signals

    private func on(_ number: Int32, _ body: @escaping @MainActor () -> Void) {
        // Caught, not ignored: an ignored signal stays ignored in the window's process.
        signal(number) { _ in }
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated(body) }
        source.resume()
        signals.append(source)
    }

    /// Demo only. USR1 opens or closes the window without taking the focus, HUP does what ⌃⌥B does, USR2 writes the capture and prints the menu.
    private func listenToSignals() {
        on(SIGUSR1) { [weak self] in
            guard let self else { return }
            if scene.isOpen { scene.close() } else { scene.open(quietly: true) }
        }
        on(SIGHUP) { [weak self] in self?.scene.toggle() }
        on(SIGUSR2) { [weak self] in
            guard let self else { return }
            if let url = options.capture { scene.capture(to: url) }
            // Invented data only: what the icon and the menu say, for the checks.
            print("icône:", shown?.rawValue ?? "-", "|", item.button?.toolTip ?? "-")
            print("fenêtre:", !scene.isOpen ? "fermée" : failure ?? "scène")
            if let alerted { print("alerte:", alerted) }
            for line in menu().items where !line.isSeparatorItem { print("menu:", line.title, "|", line.subtitle ?? "", "|", line.state.rawValue, line.isEnabled) }
            fflush(stdout)
        }
    }
}

/// Session id → pitch, from one opening to the next.
@MainActor
struct Pitches {
    let isDemo: Bool
    private var key: String { isDemo ? "emplacements-demo" : "emplacements" }
    var all: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:] }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
