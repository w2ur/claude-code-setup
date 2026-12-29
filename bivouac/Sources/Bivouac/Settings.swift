// The Réglages window: three tabs, the system's own controls. Each change is in force and saved at once.
import AppKit
import ServiceManagement
import SwiftUI
import BivouacCore

let HOME = NSHomeDirectory()
private func short(_ path: String) -> String { path.hasPrefix(HOME + "/") ? "~" + path.dropFirst(HOME.count) : path }

@MainActor
final class Settings: ObservableObject {
    private static let key = "reglages"
    @Published var now: Preferences { didSet { if now != oldValue { save(); onChange(oldValue) } } }
    /// What the window says of the machine, looked at again each time it comes forward.
    @Published var claude = "Recherche…"
    @Published var hook = HookState.absent
    @Published var login = SMAppService.Status.notRegistered
    @Published var missing: Set<String> = []
    @Published var isRecording = false
    /// Said next to what was refused.
    @Published var refused: [Place: String] = [:]
    enum Place { case shortcut, claude, projects, folders, login }

    var onChange: (_ old: Preferences) -> Void = { _ in }
    /// The keys are let go while new ones are typed; then tried. nil: they work. Otherwise why not.
    var pauseKeys: () -> Void = {}, tryKeys: (Shortcut) -> String? = { _ in nil }
    let isDemo: Bool
    private var monitor: Any?, looks = 0, choices = 0

    /// A demo starts from its own options, reads none of the owner's choices and keeps none.
    init(_ options: LaunchOptions) {
        isDemo = options.demo != nil
        if isDemo {
            now = Preferences()
            now.landscape = options.landscape
            now.look = options.isLight.map { $0 ? .light : .dark } ?? .system
        } else {
            let kept = UserDefaults.standard
            now = Preferences(saved: kept.data(forKey: Self.key), landscape: kept.string(forKey: "paysage"), isSilent: kept.bool(forKey: "alertes-coupees"))
        }
    }

    private func save() { if !isDemo, let data = try? JSONEncoder().encode(now) { UserDefaults.standard.set(data, forKey: Self.key) } }

    // MARK: The machine

    static var helper: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    func look() {
        guard !isDemo else { (claude, hook, login) = ("~/.local/bin/claude, version 2.1.357", .connected, .enabled); return }
        login = SMAppService.mainApp.status
        let file = "\(HOME)/.claude/settings.json"
        hook = FileManager.default.fileExists(atPath: file) ? FileManager.default.contents(atPath: file).map { hookState($0, helper: Self.helper, home: HOME) } ?? .unreadable : .absent
        missing = Set((now.folders.read + [now.folders.projects]).filter { f in var isFolder: ObjCBool = false; return !(FileManager.default.fileExists(atPath: "\(HOME)/\(f)", isDirectory: &isFolder) && isFolder.boolValue) })
        looks += 1
        let mine = looks, chosen = now.claude
        guard let path = claudePath(chosen: chosen, home: HOME, isExecutable: FileManager.default.isExecutableFile) else {
            claude = chosen.map { "Introuvable : \(short($0))" } ?? "Introuvable. Choisis son fichier."
            return
        }
        Task {
            let version = await Self.version(path)
            if mine == looks { claude = "\(short(path)), " + (version.map { "version \($0)" } ?? "version inconnue") }
        }
    }

    private static func version(_ path: String) async -> String? {
        if case .ended(0, let said) = await Processes().run(path, ["--version"], timeout: 15) { return claudeVersion(said) }
        return nil
    }

    func toggleLogin() {
        guard !isDemo else { return }
        let service = SMAppService.mainApp
        refused[.login] = nil
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { refused[.login] = "Rien n’a changé : \(error.localizedDescription)" }
        login = service.status
    }

    // MARK: Choices that can be refused

    private func choose(_ title: String, folder: Bool, at start: String) -> String? {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (folder, !folder, false)
        // The command is a link that each update moves: the link is what is kept.
        (panel.resolvesAliases, panel.showsHiddenFiles) = (folder, !folder)
        (panel.message, panel.prompt) = (title, "Choisir")
        panel.directoryURL = URL(fileURLWithPath: start)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    func chooseClaude() {
        guard let path = choose("Le fichier de la commande claude", folder: false, at: "\(HOME)/.local/bin") else { return }
        refused[.claude] = nil
        guard isShellSafe(path) else { refused[.claude] = "Ce chemin contient des espaces ou des accents, que Bivouac ne passe pas au terminal."; return }
        // By this name an open session is found again.
        guard lastName(path) == "claude" else { refused[.claude] = "Le fichier doit s’appeler claude."; return }
        let mine = nextChoice()
        claude = "Vérification de \(short(path))…"
        Task {
            let version = await Self.version(path)
            // Another choice since, or the window closed: this one is no longer wanted.
            guard mine == choices else { return }
            if version == nil { refused[.claude] = "\(short(path)) ne répond pas comme la commande claude." } else { now.claude = path }
            look()
        }
    }

    private func lastName(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
    private func nextChoice() -> Int { choices += 1; looks += 1; return choices }

    func findClaude() { _ = nextChoice(); refused[.claude] = nil; now.claude = nil; look() }

    /// The window goes: nothing goes on behind it.
    func leave() { stopRecording(); _ = nextChoice(); refused = [:] }

    private func folder(_ title: String, _ place: Place) -> String? {
        guard let path = choose(title, folder: true, at: HOME) else { return nil }
        refused[place] = nil
        do { return try folderChosen(Disk().real(path) ?? path, home: Disk().real(HOME) ?? HOME) } catch { refused[place] = error.why; return nil }
    }

    func chooseProjects() {
        guard let f = folder("Le dossier qui contient tes projets", .projects) else { return }
        guard f != Folders.claude else { refused[.projects] = "~/.claude ne contient pas de projets."; return }
        // In one go: each change is saved and sent.
        var folders = now.folders
        refused[.folders] = folders.move(projects: f)
        now.folders = folders
        look()
    }

    func addFolder() {
        guard let f = folder("Un dossier de documents à lire", .folders) else { return }
        if let why = now.folders.canRead(f) { refused[.folders] = why } else { now.folders.read.append(f) }
        look()
    }

    func remove(_ folder: String) { refused[.folders] = nil; now.folders.read.removeAll { $0 == folder } }

    // MARK: The shortcut

    func record() {
        guard !isRecording else { return stopRecording() }
        (isRecording, refused[.shortcut]) = (true, nil)
        pauseKeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.typed(event) }
            return nil
        }
    }

    /// Without new keys, the old ones are back.
    func stopRecording(_ new: Shortcut? = nil) {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        (monitor, isRecording, refused[.shortcut]) = (nil, false, nil)
        if let new, new != now.shortcut {
            if let why = tryKeys(new) { refused[.shortcut] = why } else { now.shortcut = new; return }
        }
        if let why = tryKeys(now.shortcut) { refused[.shortcut] = why }
    }

    private func typed(_ event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 53, held.isEmpty { return stopRecording() }
        let names: [UInt16: String] = [49: "Espace", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        var modifiers: UInt32 = 0
        for (flag, bit) in [(NSEvent.ModifierFlags.command, Shortcut.command), (.shift, Shortcut.shift), (.option, Shortcut.option), (.control, Shortcut.control)] where held.contains(flag) { modifiers |= bit }
        let new = Shortcut(code: UInt32(event.keyCode), modifiers: modifiers, key: names[event.keyCode] ?? (event.characters(byApplyingModifiers: []) ?? "").uppercased())
        guard new.isSafe else { refused[.shortcut] = "Il faut deux touches parmi ⌃ ⌥ ⇧ ⌘, dont ⌃ ou ⌘, puis une lettre."; return }
        stopRecording(new)
    }

    func copyHook() {
        let board = isDemo ? NSPasteboard(name: .init("bivouac-demo")) : .general
        board.clearContents()
        board.setString(hookSnippet(helper: Self.helper, home: HOME), forType: .string)
    }
}

// MARK: Panes

private struct Line: View {
    let title: String, about: String?, refusal: String?
    init(_ title: String, _ about: String? = nil, refusal: String? = nil) { (self.title, self.about, self.refusal) = (title, about, refusal) }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let about { Text(about).font(.caption).foregroundStyle(.secondary) }
            if let refusal { Text(refusal).font(.caption).foregroundStyle(.red) }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsPane: View {
    static let width: CGFloat = 540
    enum Tab: String, CaseIterable { case general = "Général", alerts = "Alertes", claude = "Claude Code"
        var icon: String { switch self { case .general: "gearshape"; case .alerts: "bell"; case .claude: "terminal" } } }
    let tab: Tab
    @ObservedObject var settings: Settings

    var body: some View {
        Form { switch tab { case .general: general; case .alerts: alerts; case .claude: claude } }
            .formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true).frame(width: Self.width)
            .environment(\.locale, Locale(identifier: "fr_FR"))
    }

    @ViewBuilder private var general: some View {
        Section {
            Toggle(isOn: Binding(get: { settings.login == .enabled }, set: { _ in settings.toggleLogin() })) {
                Line("Ouvrir à la connexion", settings.login == .requiresApproval ? "À autoriser dans Réglages Système." : nil, refusal: settings.refused[.login])
            }
            Toggle(isOn: $settings.now.isInDock) { Line("Icône dans le Dock", "Sans elle, Bivouac reste dans la barre des menus.") }
            LabeledContent { Button(settings.isRecording ? "Tape le raccourci…" : settings.now.shortcut.words) { settings.record() } } label: {
                Line("Raccourci", settings.isRecording ? "Échap pour garder \(settings.now.shortcut.words)." : "Affiche ou cache la fenêtre. Clique, puis tape le nouveau.", refusal: settings.refused[.shortcut])
            }
        }
        Section("Fenêtre") {
            Picker("Paysage", selection: $settings.now.landscape) { ForEach(Landscape.allCases, id: \.self) { Text($0.name) } }
            Picker("Apparence", selection: $settings.now.look) { Text("Comme le système").tag(Look.system); Text("Claire").tag(Look.light); Text("Sombre").tag(Look.dark) }
            Picker(selection: $settings.now.textSize) { Text("Normale").tag(TextSize.normal); Text("Grande").tag(TextSize.large); Text("Très grande").tag(TextSize.larger) } label: { Line("Taille des textes", "Ceux qui se lisent, comme les documents et la mémoire.") }
        }
    }

    @ViewBuilder private var alerts: some View {
        Section {
            Toggle(isOn: $settings.now.hasAlerts) { Line("Alerte sous l’encoche", "Quand une session commence à t’attendre.") }
            Picker("Reste affichée", selection: $settings.now.alertTime) {
                ForEach(AlertTime.allCases, id: \.self) { t in Text(t.seconds.map { "\($0) secondes" } ?? "Jusqu’à la réponse") }
            }.disabled(!settings.now.hasAlerts)
        }
        Section("Heures calmes") {
            Toggle(isOn: $settings.now.quiet.isOn) { Line("Aucune alerte la nuit", "La tente s’allume quand même.") }
            hour("De", $settings.now.quiet.from)
            hour("À", $settings.now.quiet.to)
        }.disabled(!settings.now.hasAlerts)
    }

    private func hour(_ title: String, _ minutes: Binding<Int>) -> some View {
        // Any day without a change of hour.
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 15))!
        let date = Binding(get: { Calendar.current.date(byAdding: .minute, value: minutes.wrappedValue, to: day)! },
                           set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
        return LabeledContent(title) { DatePicker(title, selection: date, displayedComponents: .hourAndMinute).labelsHidden() }.disabled(!settings.now.quiet.isOn)
    }

    @ViewBuilder private var claude: some View {
        Section {
            LabeledContent { HStack { if settings.now.claude != nil { Button("Automatique") { settings.findClaude() } }; Button("Choisir…") { settings.chooseClaude() } } } label: { Line("Commande claude", settings.claude, refusal: settings.refused[.claude]) }
            LabeledContent { Button("Choisir…") { settings.chooseProjects() } } label: { Line("Dossier des projets", said(settings.now.folders.projects), refusal: settings.refused[.projects]) }
        }
        Section("Documents lus") {
            ForEach(settings.now.folders.read, id: \.self) { f in
                LabeledContent { Button { settings.remove(f) } label: { Image(systemName: "minus") }.accessibilityLabel("Ne plus lire ~/\(f)") } label: { Text(said(f)) }
            }
            LabeledContent { Button("Ajouter un dossier…") { settings.addFolder() } } label: { Line(settings.now.folders.read.isEmpty ? "Aucun dossier" : "", refusal: settings.refused[.folders]) }
        }
        Section("Répondre depuis Bivouac") {
            LabeledContent { Button("Copier la configuration") { settings.copyHook() } } label: { let (title, about) = hook; Line(title, about) }
        }
    }

    private func said(_ folder: String) -> String { "~/\(folder)" + (settings.missing.contains(folder) ? ", introuvable" : "") }

    private var hook: (String, String) {
        switch settings.hook {
        case .connected: ("Branché", "Le hook PermissionRequest est dans ~/.claude/settings.json.")
        case .partly: ("Branché en partie", "Le hook ne vise que certains outils : son « matcher » devrait être *.")
        case .absent: ("Pas branché", "Colle cette configuration dans ~/.claude/settings.json.")
        case .off: ("Coupé", "Tous les hooks sont coupés dans ~/.claude/settings.json.")
        case .unreadable: ("Inconnu", "~/.claude/settings.json ne se lit pas : peut-être une virgule en trop, ou une clé écrite deux fois.")
        }
    }
}

// MARK: Window

/// Keys are not listened to out of sight.
private final class Tabs: NSTabViewController {
    var onTurn: () -> Void = {}
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) { super.tabView(tabView, didSelect: item); onTurn() }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let settings: Settings
    private var window: NSWindow?
    /// The focus it had is to be given back.
    var onClose: () -> Void = {}
    init(_ settings: Settings) { self.settings = settings }

    var isOpen: Bool { window != nil }

    func open() {
        let window = self.window ?? make()
        settings.look()
        NSApp.unhideWithoutActivation()
        NSApp.activate()
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        // As for the scene: macOS may refuse the focus, the window comes in front all the same.
        window.orderFrontRegardless()
    }

    func dress() { window?.appearance = settings.now.look.appearance }

    func make() -> NSWindow {
        let tabs = Tabs()
        tabs.tabStyle = .toolbar
        tabs.onTurn = { [weak settings] in settings?.stopRecording() }
        for tab in SettingsPane.Tab.allCases {
            let host = NSHostingController(rootView: SettingsPane(tab: tab, settings: settings))
            host.sizingOptions = .preferredContentSize
            host.title = tab.rawValue
            let item = NSTabViewItem(viewController: host)
            (item.label, item.image) = (tab.rawValue, NSImage(systemSymbolName: tab.icon, accessibilityDescription: nil))
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        (window.styleMask, window.toolbarStyle, window.isReleasedWhenClosed, window.delegate) = ([.titled, .closable], .preference, false, self)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        self.window = window
        dress()
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) { settings.look() }
    func windowDidResignKey(_ notification: Notification) { settings.stopRecording() }
    func windowWillClose(_ notification: Notification) {
        settings.leave()
        window?.delegate = nil
        window = nil
        if NSApp.isActive { DispatchQueue.main.async { [onClose] in onClose() } }
    }
}

extension Look {
    /// nil: the system's.
    var appearance: NSAppearance? { switch self { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) } }
}
