// The seam between the shell and whatever reads the sessions.
import Foundation
import BivouacCore

struct Reading: Sendable {
    /// `scene.pitches` is filled in by the shell.
    var scene: SceneState
    var overall: Overall
    /// Limits, tasks and portrait were looked at.
    var isFull = false

    static func unknown(_ why: String) -> Reading {
        Reading(scene: SceneState(readAt: nil, sessions: nil, unknownWhy: why, limits: nil, tasks: nil, unreadableTasks: 0, portrait: nil, pitches: [:]),
                overall: .unknown)
    }
}

protocol SessionSource: Sendable {
    /// `full`: the window or the bubble is open, so transcripts, tasks and portrait are wanted. Otherwise the sessions only.
    /// Never throws: a failure is a reading whose sessions are nil. Must return on its own deadline (20 s).
    func read(full: Bool) async -> Reading
    /// Ticks or unticks a task. The shell reads again right after, so a failure shows as the box going back.
    func setTask(id: String, done: Bool) async
    /// Where a click goes, asked at the click: a terminal's name is given again as soon as it is free.
    func target(for session: String) async -> Target
    /// Where a session on this task starts, asked at the click too. `folder`: the one the owner has just chosen.
    func start(_ task: String, in folder: String?) async -> Start
    /// The session's own word at this moment, before an answer is sent.
    func asNow(_ session: String) async -> (session: SessionView, readAt: Double)?
    /// The owner's choices: which command, which folder.
    func use(_ preferences: Preferences) async
    /// The command to open a session with. nil: not there.
    func claude() async -> String?
    /// Demo only: no session is behind its requests.
    func pretend(answered request: String) async
}
extension SessionSource {
    func pretend(answered request: String) async {}
    func use(_ preferences: Preferences) async {}
    func claude() async -> String? { nil }
}

/// The documents of this Mac, only read. The window asks for them itself.
protocol DocumentSource: Sendable {
    func list(_ words: String) async -> DocumentsView
    func memory(_ words: String) async -> MemoryView
    func page(_ id: String) async -> DocumentPage
    func path(of id: String) async -> String?
    func use(_ folders: Folders) async
}

extension DocumentsReader: DocumentSource {}

/// The plans, and the remarks on them: the one thing the window writes.
protocol PlanSource: Sendable {
    func view() async -> PlansView
    /// The room was opened: the sessions may be looked for.
    func want() async
    /// Looks for the sessions they come from. True: the view has changed.
    func trace() async -> Bool
    /// Any document, a plan with its remarks.
    func page(_ id: String, isAgain: Bool) async -> DocumentPage
    func seen(_ plan: String, version: Double) async
    func keep(_ plan: String, _ remarks: [Remark]?, turn: Int) async -> Kept
    func hasUnsent() async -> Bool
    func use(_ folders: Folders) async
}

extension PlansReader: PlanSource {}

/// THE place where the real source is plugged in.
func makeSource(_ options: LaunchOptions) -> any SessionSource {
    if let demo = options.demo { return DemoSource(demo) }
    return CoreSource()
}

/// The real machine.
struct CoreSource: SessionSource {
    private let reader = SessionsReader(memory: PlaceMemory())

    func read(full: Bool) async -> Reading {
        if full {
            let scene = await reader.full()
            return Reading(scene: scene, overall: overall(scene.sessions, readAt: scene.readAt, now: epochNow()), isFull: true)
        }
        let light = await reader.light()
        let scene = SceneState(readAt: light.readAt, sessions: light.sessions, unknownWhy: light.unknownWhy, limits: nil, tasks: nil,
                               unreadableTasks: 0, portrait: nil, pitches: [:], absent: light.absent)
        return Reading(scene: scene, overall: light.overall(now: epochNow()))
    }

    func setTask(id: String, done: Bool) async { _ = await reader.setTask(id, done: done) }
    func target(for session: String) async -> Target { await reader.target(for: session) }
    func start(_ task: String, in folder: String?) async -> Start { await reader.start(task, in: folder) }
    func asNow(_ session: String) async -> (session: SessionView, readAt: Double)? { await reader.asNow(session) }
    func use(_ preferences: Preferences) async { await reader.use(claude: preferences.claude, projects: preferences.folders.projects) }
    func claude() async -> String? { await reader.claude() }
}

struct LaunchOptions {
    enum Demo: String { case calme, travaille, attend, inconnu, plein, fige }
    /// `--demo <state>`: invented sessions. "fige" reads once, then hangs.
    var demo: Demo?
    /// Demo only: `--page <index.html>` another page, `--apparence clair|sombre`, `--capture <png>` written on SIGUSR2.
    var page: URL?, isLight: Bool?, capture: URL?

    /// `--paysage <name>`: from the icon to its window; in a demo, the one to start with.
    var landscape: Landscape

    /// Handed on to the window's process.
    var passed: [String] = []

    init(_ args: [String]) {
        func value(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        landscape = Landscape(saved: value("--paysage"))
        guard args.contains("--demo") else { return }
        passed = args.dropFirst().filter { $0 != "--fenetre" }
        // A misspelt state must not start the real thing, nor look calm.
        demo = value("--demo").flatMap(Demo.init) ?? .inconnu
        page = value("--page").map { URL(fileURLWithPath: $0).standardizedFileURL }
        isLight = value("--apparence").map { $0 == "clair" }
        capture = value("--capture").map { URL(fileURLWithPath: $0) }
    }
}
