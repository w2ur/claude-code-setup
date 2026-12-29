// The window runs in a second process, this same binary with `--fenetre`: once WebKit has been loaded it never gives
// its memory back, and a process that ends does. It also keeps the icon out of reach of a WebKit crash.
import AppKit
import BivouacCore

/// To the window, one JSON line each.
enum WindowOrder: Codable, Sendable {
    /// `quietly`: the demo's way, without taking the focus.
    case front(quietly: Bool), toggle, close
    /// The owner's choices, at the start and each time they change.
    case prefer(Preferences)
    case show(SceneState), say(String, about: String)
    /// Open the request of this session; what became of an answer.
    case ask(String), answered(String, Sent)
    /// Demo only.
    case capture(URL)
}

/// The icon's side of the window.
@MainActor
final class SceneProcess {
    var onMessage: (SceneMessage) -> Void = { _ in }
    var onToggle: (_ isOpen: Bool) -> Void = { _ in }
    /// The window's process could not start.
    var onStuck: () -> Void = {}
    var preferences: Preferences { didSet { if preferences != oldValue { orders?.send(WindowOrder.prefer(preferences)) } } }
    /// Another window of this process is on view: the focus stays with it.
    var hasCompany: () -> Bool = { false }

    private let options: LaunchOptions
    private var child: Process?, orders: Wire?, lentAt = Date.distantPast, endedAt = Date.distantPast

    init(_ options: LaunchOptions, _ preferences: Preferences) { (self.options, self.preferences) = (options, preferences) }

    var isOpen: Bool { child != nil }
    /// The focus just taken is on its way to the window: no click on the Dock.
    var hasJustEnded: Bool { Date().timeIntervalSince(endedAt) < 1 }
    var isLending: Bool { Date().timeIntervalSince(lentAt) < 1 }

    func open(quietly: Bool = false) { if !quietly { lend() }; if start(quietly) { orders?.send(WindowOrder.front(quietly: quietly)) } }
    func toggle() { if isOpen { lend(); orders?.send(WindowOrder.toggle) } else { open() } }
    func close() { orders?.send(WindowOrder.close) }
    func show(_ state: SceneState) { orders?.send(WindowOrder.show(state)) }
    func say(_ text: String, about session: String) { orders?.send(WindowOrder.say(text, about: session)) }
    func ask(_ session: String) { orders?.send(WindowOrder.ask(session)) }
    func answered(_ request: String, _ how: Sent) { orders?.send(WindowOrder.answered(request, how)) }
    func capture(to url: URL) { orders?.send(WindowOrder.capture(url)) }

    /// The click was given to this process, the window belongs to the other: the focus is taken here, then passed on.
    private func lend() {
        lentAt = Date()
        NSApp.activate()
        if let id = Bundle.main.bundleIdentifier { NSApp.yieldActivation(toApplicationWithBundleIdentifier: id) }
    }

    private func start(_ quietly: Bool) -> Bool {
        if child != nil { return true }
        let child = Process(), toChild = Pipe(), fromChild = Pipe()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--fenetre", "--paysage", preferences.landscape.rawValue] + options.passed
        child.standardInput = toChild
        child.standardOutput = fromChild
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(ended) } }
        }
        // The app was moved or replaced while it ran: said, or the click would seem dead.
        guard (try? child.run()) != nil else { onStuck(); return false }
        self.child = child
        orders = Wire(toChild.fileHandleForWriting)
        orders?.send(WindowOrder.prefer(preferences))
        Wire.listen(fromChild.fileHandleForReading, SceneMessage.self) { [weak self] message in
            if let message, let self, self.child === child { onMessage(message) }
        }
        onToggle(true)
        return true
    }

    private func ended(_ process: Process) {
        guard process === child else { return }
        (child, orders) = (nil, nil)
        endedAt = Date()
        onToggle(false)
        // The focus taken in `lend` goes back to the app the owner was in.
        if NSApp.isActive, NSApp.modalWindow == nil, !hasCompany() { NSApp.hide(nil) }
    }
}

/// JSON lines over a pipe. Written off the main thread: a stuck reader must not freeze the icon.
final class Wire: Sendable {
    private let handle: FileHandle, queue = DispatchQueue(label: "paris.revah.bivouac.wire")
    init(_ handle: FileHandle) { self.handle = handle }

    func send(_ value: some Encodable & Sendable) {
        queue.async { [handle] in
            guard var line = try? JSONEncoder().encode(value) else { return }
            line.append(10)
            try? handle.write(contentsOf: line)
        }
    }

    /// Hands over each value on the main actor, then nil when the other side is gone. A line not understood is dropped.
    static func listen<T: Decodable & Sendable>(_ handle: FileHandle, _: T.Type, _ body: @escaping @MainActor (T?) -> Void) {
        Thread.detachNewThread {
            var rest = Data()
            func turn() -> Bool {
                let chunk = handle.availableData
                if chunk.isEmpty { return false }
                rest.append(chunk)
                while let end = rest.firstIndex(of: 10) {
                    let value = try? JSONDecoder().decode(T.self, from: rest[rest.startIndex..<end])
                    rest = Data(rest[(end + 1)...])
                    if let value { DispatchQueue.main.async { MainActor.assumeIsolated { body(value) } } }
                }
                return true
            }
            // A pool per turn: this thread never ends, and would keep every chunk it has read.
            while autoreleasepool(invoking: turn) {}
            DispatchQueue.main.async { MainActor.assumeIsolated { body(nil) } }
        }
    }
}

/// The places of the scene, in the order of its bar. A name that is a `Place` too is the same word there.
private let PLACES: [(name: String, title: String)] = [(name: "camp", title: "Camp"), ("taches", "Tâches"), ("documents", "Documents"), ("memoire", "Mémoire"), ("portrait", "Portrait")]

/// The window's side: this process lives exactly as long as its window.
@MainActor
final class WindowDelegate: NSObject, NSApplicationDelegate {
    private let scene: SceneWindow, options: LaunchOptions, icon = Wire(.standardOutput)
    private var state: SceneState?, folders = Folders.usual
    /// Here and not in the icon: the list of documents is let go with the window.
    private let documents: any DocumentSource, plans: any PlanSource
    /// The lines of « Présentation ».
    private var places: [NSMenuItem] = []
    /// Remarks are kept one after the other, in the order they were sent.
    private var writing: Task<Void, Never>?, isWarned = false
    private static let plansPeriod: Duration = .seconds(5)

    init(options: LaunchOptions) {
        self.options = options
        if options.demo == nil {
            let reader = DocumentsReader()
            (documents, plans) = (reader, PlansReader(documents: reader))
        } else { (documents, plans) = (DemoDocuments(), DemoPlans()) }
        scene = SceneWindow(page: Self.page(options.landscape, options), isDemo: options.demo != nil)
    }

    private static func page(_ landscape: Landscape, _ options: LaunchOptions) -> URL {
        options.page ?? Bundle.main.bundleURL.appending(path: "Contents/Resources/scene/\(landscape.page)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let isLight = options.isLight { NSApp.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua) }
        NSApp.mainMenu = mainMenu()
        scene.onClose = { NSApp.terminate(nil) }
        scene.onMessage = { [weak self] message in
            guard let self else { return }
            if message == .ready, let state { scene.show(state) }
            if message == .ready { showPlans() }
            switch message {
            case .documents, .memory, .read, .reveal: return answer(message)
            case .copy(let id, let text): return scene.copied(id, copy(text))
            case .seen(let plan, let version): return seen(plan, version)
            case .remarks(let plan, let turn, let remarks): return keep(plan, remarks, turn)
            case .settings: return openSettings()
            case .choose(let task): return choose(for: task)
            case .follow(let task, let start, let target): return follow(task, start, target)
            default: break
            }
            pass(message)
        }
        scene.mayLeave = { [weak self] in await self?.mayLeave() ?? true }
        Task { while true { try? await Task.sleep(for: Self.plansPeriod); showPlans() } }
        Wire.listen(.standardInput, WindowOrder.self) { [weak self] in self?.obey($0) }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { scene.open(); return false }

    /// To the system's clipboard. The demo has its own: the owner's is left alone.
    private func copy(_ text: String) -> Bool {
        let board = options.demo == nil ? NSPasteboard.general : NSPasteboard(name: .init("bivouac-demo"))
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    private func pass(_ message: SceneMessage) {
        // Ghostty is about to come forward: let it.
        if message.goesToGhostty { NSApp.yieldActivation(toApplicationWithBundleIdentifier: Ghostty.bundle) }
        icon.send(message)
    }

    private func choose(for task: String) {
        scene.chooseFolder(at: "\(NSHomeDirectory())/\(folders.projects)") { [weak self] folder in
            self?.scene.say("La session s’ouvre dans Ghostty.", about: task)
            self?.pass(.start(task: task, folder: folder))
        }
    }

    private func follow(_ task: String, _ start: Int, _ target: String) {
        guard options.demo == nil else { return }
        let opening: Opening, finder = NSWorkspace.shared
        switch followed(task: task, start: start, target: target, in: state?.tasks, home: NSHomeDirectory(), files: Disk()) {
        case .no(let why): return scene.say(why, about: task)
        case .open(let it): opening = it
        }
        switch opening {
        case .web(let url): finder.open(url)
        case .file(let path): finder.open(URL(fileURLWithPath: path))
        // Rooted there, and not opened: a folder that is a package would be run.
        case .folder(let path): finder.selectFile(nil, inFileViewerRootedAtPath: path)
        case .reveal(let path): finder.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    // MARK: Plans

    private var isLooking = false
    private func showPlans() {
        guard !isLooking else { return }
        isLooking = true
        Task {
            await plans.use(folders)
            scene.answer(await plans.view())
            isLooking = false
            // The first time takes seconds: the list does not wait for it.
            if await plans.trace() { scene.answer(await plans.view()) }
        }
    }

    private func seen(_ plan: String, _ version: Double) { Task { await plans.seen(plan, version: version); showPlans() } }

    private func keep(_ plan: String, _ remarks: [Remark]?, _ turn: Int) {
        let before = writing
        writing = Task {
            await before?.value
            let kept = await plans.keep(plan, remarks, turn: turn)
            if kept.isKept { isWarned = false }
            scene.answer(kept)
            showPlans()
        }
    }

    /// What was not kept is said once, on the window that stays; asked again, it goes.
    private func mayLeave() async -> Bool {
        await writing?.value
        guard !isWarned, await plans.hasUnsent() else { return true }
        isWarned = true
        scene.say("Des remarques n’ont pas pu être gardées. Copie-les, ou ferme encore une fois pour les abandonner.", about: "remarques")
        return false
    }

    private func answer(_ message: SceneMessage) {
        let before = writing
        Task {
            await documents.use(folders)
            switch message {
            case .documents(let words):
                scene.answer(await documents.list(words))
                await plans.want()
                showPlans()
            case .memory(let words): scene.answer(await documents.memory(words))
            case .read(let id, let again):
                // What was just written about it comes back with it.
                await before?.value
                scene.answer(await plans.page(id, isAgain: again))
            case .reveal(let id): if let path = await documents.path(of: id) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            default: break
            }
        }
    }

    private func obey(_ order: WindowOrder?) {
        switch order {
        case .front(let quietly): scene.open(quietly: quietly)
        case .toggle: scene.toggle()
        case .close: scene.close()
        case .prefer(let new):
            NSApp.appearance = new.look.appearance
            let isMoved = folders != new.folders
            folders = new.folders
            if isMoved { scene.moved(); showPlans() }
            scene.textSize = new.textSize
            scene.page = Self.page(new.landscape, options)
        case .show(let state):
            self.state = state
            // Its key goes with it: hidden alone, a line still answers. The others keep their digit.
            for (i, line) in places.enumerated() {
                line.isHidden = state.absent.contains { $0.rawValue == line.representedObject as? String }
                line.keyEquivalent = line.isHidden ? "" : "\(i + 1)"
            }
            scene.show(state)
        case .say(let text, let session): scene.say(text, about: session)
        case .ask(let session): scene.ask(session)
        case .answered(let request, let how): scene.answered(request, how)
        case .capture(let url): scene.capture(to: url)
        // The icon is gone, so is the window.
        case nil: NSApp.terminate(nil)
        }
    }

    /// The usual keys: this app has no menu bar to show, but its window needs copy and close.
    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func sub(_ title: String, _ lines: [(String, Selector, String)]) {
            let menu = NSMenu(title: title), holder = NSMenuItem()
            for (title, action, key) in lines { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            holder.submenu = menu
            bar.addItem(holder)
        }
        sub("Bivouac", [("Réglages…", #selector(openSettings), ","), ("Quitter Bivouac", #selector(quit), "q")])
        sub("Édition", [("Couper", #selector(NSText.cut), "x"), ("Copier", #selector(NSText.copy(_:)), "c"), ("Coller", #selector(NSText.paste), "v"), ("Tout sélectionner", #selector(NSText.selectAll), "a"), ("Rechercher", #selector(search), "f")])
        sub("Présentation", PLACES.enumerated().map { ($1.title, #selector(goToPlace), "\($0 + 1)") })
        places = bar.items.last?.submenu?.items ?? []
        for (line, place) in zip(places, PLACES) { line.representedObject = place.name }
        sub("Fenêtre", [("Fermer", #selector(NSWindow.performClose), "w"), ("Réduire", #selector(NSWindow.performMiniaturize), "m")])
        return bar
    }

    @objc private func goToPlace(_ line: NSMenuItem) { if let name = line.representedObject as? String { scene.go(to: name) } }
    @objc private func search() { scene.go(to: "chercher") }

    /// It belongs to the icon: the focus is passed on to it.
    @objc private func openSettings() {
        if let id = Bundle.main.bundleIdentifier { NSApp.yieldActivation(toApplicationWithBundleIdentifier: id) }
        icon.send(SceneMessage.settings)
    }
    @objc private func quit() { scene.leave { [icon] in icon.send(SceneMessage.quit) } }
}
