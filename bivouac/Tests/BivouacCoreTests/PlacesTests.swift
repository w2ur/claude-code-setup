import Foundation
import Testing
@testable import BivouacCore

private let C = "/h/.claude"

/// A place, a file of its own and what it holds; `known` says whether a state shows it.
struct Kind: Sendable, CustomTestStringConvertible {
    var place: Place, path: String, text: String, folder: String
    var known: @Sendable (SceneState) -> Bool
    var testDescription: String { "\(place) \(path)" }
    static let all = [
        Kind(place: .limits, path: "\(C)/state/session-watch/limits.json", text: "{\"at\":\(Int(NOW)),\"windows\":[]}", folder: "\(C)/state/session-watch/limits.json") { $0.limits != nil },
        Kind(place: .tasks, path: "\(C)/state/tasks/a.json", text: "{\"id\":\"a\",\"text\":\"x\",\"status\":\"open\",\"addedAt\":1}", folder: "\(C)/state/tasks") { $0.tasks?.count == 1 },
        Kind(place: .portrait, path: "\(C)/portrait.md", text: "# Camille", folder: "\(C)/portrait.md") { $0.portrait?.text != nil },
        Kind(place: .portrait, path: "\(C)/state/portrait/proposition-2026-01-02.md", text: "1. [+] Second", folder: "\(C)/state/portrait") { $0.portrait?.sheets?.count == 1 },
    ]
}

@Suite struct Places {
    let files = FakeFiles()

    @Test(arguments: Kind.all) func neverSeenAndNotThereIsAbsent(_ k: Kind) async {
        let r = reader(files, FakeProcesses([]))
        // Both readings say so: the window opens on the light one.
        let s = await r.full()
        #expect(s.absent == [.limits, .tasks, .portrait] && !k.known(s))
        #expect(s.limits == nil && s.tasks == nil && s.portrait == nil)
        #expect(await r.light().absent == s.absent)
    }

    @Test(arguments: Kind.all) func seenThenGoneIsUnknownNotAbsent(_ k: Kind) async {
        let r = reader(files, FakeProcesses([]))
        files.put(k.path, k.text)
        // Seen without any window: the icon's own reading is enough.
        _ = await r.light()
        files.remove(k.path)
        let s = await r.full()
        #expect(await !r.absent.contains(k.place))
        #expect(!k.known(s))
        if k.place == .tasks { #expect(s.tasks == nil) }
    }

    @Test(arguments: Kind.all) func whatCannotBeReadIsNotAbsent(_ k: Kind) async {
        files.broken = [k.folder]
        let r = reader(files, FakeProcesses([]))
        let s = await r.full()
        #expect(await !r.absent.contains(k.place))
        #expect(!k.known(s))
        if k.place == .tasks { #expect(s.tasks == nil) }
        // It could not be looked at: that is no proof that it was there.
        files.broken = []
        _ = await r.full()
        #expect(await r.absent.contains(k.place))
    }

    /// A link was put there by someone: what it leads to is gone, or its disk is not plugged in.
    @Test func aLinkThatLeadsNowhereIsNotAbsent() throws {
        let home = NSTemporaryDirectory() + "bivouac-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/state", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        #expect(presence(.tasks, in: home, files: Disk()) == .absent)
        try FileManager.default.createSymbolicLink(atPath: home + "/state/tasks", withDestinationPath: home + "/nowhere")
        #expect(presence(.tasks, in: home, files: Disk()) == .unreadable)
    }

    @Test func aFileThatIsThereAndDoesNotOpenWasSeen() async {
        let k = Kind.all[0], r = reader(files, FakeProcesses([]))
        files.put(k.path, k.text)
        files.unreadable = [k.path]
        #expect(await r.full().limits == nil)
        #expect(await !r.absent.contains(.limits))
        files.remove(k.path)
        _ = await r.full()
        #expect(await !r.absent.contains(.limits))
    }

    @Test(arguments: Kind.all) func whatIsThereIsShown(_ k: Kind) async {
        let r = reader(files, FakeProcesses([]))
        _ = await r.full()
        // It comes by itself, on a Mac that did not have it.
        files.put(k.path, k.text)
        let s = await r.full()
        #expect(await !r.absent.contains(k.place))
        #expect(k.known(s))
    }

    /// Regression: on a Mac where Claude Code never ran a session, the first screen said that a folder could not be read.
    @Test func withoutTheFolderOfSessionsNoneIsNoSessionYet() async {
        files.folders.remove("\(C)/sessions")
        let p = FakeProcesses([]), r = reader(files, p)
        let s = await r.light()
        #expect(s.sessions == [] && s.unknownWhy == nil && s.overall(now: NOW) == .calm)
        // A session is named, and nothing vouches for the answer.
        p.answer = .ended(code: 0, output: json([row(["status": "idle"])]))
        #expect(await r.light().unknownWhy == "dossier des sessions illisible")
        // Unreadable is not absent.
        p.answer = .ended(code: 0, output: json([]))
        files.broken = ["\(C)/sessions"]
        #expect(await r.light().unknownWhy == "dossier des sessions illisible")
        // Seen, then gone.
        (files.broken, files.folders) = ([], files.folders.union(["\(C)/sessions"]))
        #expect(await r.light().sessions == [])
        files.folders.remove("\(C)/sessions")
        #expect(await r.light().unknownWhy == "dossier des sessions illisible")
    }

    @Test func aBrokenJobIsStillSaidWithoutTheFolderOfSessions() async {
        files.folders.remove("\(C)/sessions")
        files.put("\(C)/jobs/0a1b2c3d/state.json", "{\"half\":")
        #expect(await reader(files, FakeProcesses([])).light().sessions?.map(\.state) == [.unknown])
    }

    /// The scene leaves out what these words name, and nothing on a word it does not know.
    @Test func theSceneKnowsTheSameWords() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scene/state.js").standardizedFileURL
        let words = try #require(try String(contentsOf: file, encoding: .utf8).firstMatch(of: /const PLACES = \{ (.*?) \};/)?.1)
        #expect(words == "limites: 'limits', taches: 'tasks', portrait: 'portrait'")
        let state = SceneState(readAt: nil, sessions: [], unknownWhy: nil, limits: nil, tasks: nil, unreadableTasks: 0, portrait: nil, pitches: [:], absent: [.limits, .tasks, .portrait])
        let sent = try #require(jsonObject(try JSONEncoder().encode(state)))
        #expect(sent["absent"] as? [String] == words.split(separator: ", ").map { String($0.prefix { $0 != ":" }) })
        #expect(jsonObject(try JSONEncoder().encode(SceneState(readAt: nil, sessions: [], unknownWhy: nil, limits: nil, tasks: nil, unreadableTasks: 0, portrait: nil, pitches: [:])))?["absent"] as? [String] == [])
    }

    @Test func whatWasSeenIsKeptFromOneStartToTheNext() async {
        // By its path: a name alone would leave a file among the owner's preferences.
        let folder = NSTemporaryDirectory() + "bivouac-\(UUID().uuidString)", domain = folder + "/places", memory = PlaceMemory(domain: domain)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        func start() -> SessionsReader { SessionsReader(home: "/h", files: files, processes: FakeProcesses([]), memory: memory, clock: { NOW }) }
        files.put(Kind.all[1].path, Kind.all[1].text)
        _ = await start().light()
        #expect(memory.seen == [.tasks, .sessions])
        files.remove(Kind.all[1].path)
        let next = start()
        #expect(await next.full().tasks == nil)
        #expect(await next.absent == [.limits, .portrait])
        // A word of another version is no place, and takes no other with it.
        UserDefaults(suiteName: domain)!.set(["taches", "lune"], forKey: "places-vues")
        #expect(memory.seen == [.tasks])
    }
}
