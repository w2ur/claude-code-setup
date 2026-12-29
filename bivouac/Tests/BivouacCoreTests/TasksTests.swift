import Foundation
import Testing
@testable import BivouacCore

private var TASK: [String: Any] { ["id": "fix-it-abc", "text": "Fix the season table", "project": "tables", "who": "owner", "status": "open", "addedAt": 1] }
private func task(_ o: [String: Any] = [:]) -> [String: Any] { TASK.merging(o) { $1 } }
private let DIR = "/h/.claude/state/tasks"

private let UNKNOWN = Start.none("le dossier de cette tâche n'est pas connu, choisis-le")
private let CLOUD = "/h/Library/Mobile Documents/com~apple~CloudDocs", DRIVE = "/h/Library/CloudStorage/GoogleDrive-x.y@example.com/Mon Drive"
private let IN_DEV = ["phares", "estuaire", "reliures", "bivouac", "boussole", "carte-de-la-cote", "cartographe", "cale-seche", "encres", "tables-de-marees", "jean-bart", "lampe-tempete", "marees",
    "ma-bibliotheque", "page-suivante-svp", "papier", "photos", "pierre-seche", "grille-indice", "grilles", "relief", "sextant", "voiles", "atlas-du-vieux-port"]

@Suite struct Tasks {
    @Test func aFileThatIsNoTaskIsUnknown() {
        #expect(taskOf(task())?.text == "Fix the season table")
        for bad in [[:], task(["status": "closed"]), task(["id": "../x"]), task(["text": " \n"]), task(["addedAt": "x"]), task(["id": 4])] as [[String: Any]] { #expect(taskOf(bad) == nil) }
    }

    @Test func theOwnerFirstThenTheDatedThenTheOldest() {
        func t(_ id: String, _ o: [String: Any]) -> TaskFile { taskOf(task(["id": id].merging(o) { $1 }))! }
        let all = [t("c", ["who": "claude", "addedAt": 0]), t("new", ["addedAt": 9]), t("old", ["addedAt": 2]), t("due", ["due": "2026-12-24", "addedAt": 10]),
                   t("over", ["status": "done", "endedAt": NOW - 2 * HOUR]), t("ticked", ["status": "done", "addedAt": 5, "endedAt": NOW - 1]), t("dropped", ["status": "dropped", "endedAt": NOW - 1])]
        #expect(board(all, now: NOW).map(\.id) == ["due", "old", "ticked", "new", "c"])
        #expect(board(all, now: NOW).map(\.isDone) == [false, false, true, false, false])
        #expect(board(all, now: NOW).map(\.who) == ["toi", "toi", "toi", "toi", "claude"])
    }

    @Test func datesAreSaidInFrench() {
        var paris = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        // 22 December 2026, 00:30 in Paris: still the 21st in UTC.
        let now = 1_797_895_800_000.0
        // Regression: a date of next year read like one of next week, and 31 February was a date.
        #expect(["2027-12-30", "2025-12-30", "2027-02-31"].map { dueLabel($0, now: now, calendar: paris) } == ["30 déc. 2027", "en retard, 30 déc. 2025", "2027-02-31"])
        #expect(["2026-12-21", "2026-12-22", "2026-12-23", "2027-02-01", "2026-19-99"].map { dueLabel($0, now: now, calendar: paris) } == ["en retard, 21 déc.", "aujourd'hui", "23 déc.", "1 févr. 2027", "2026-19-99"])
    }

    @Test func daysAreCountedOnTheCalendar() {
        var paris = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        // 00:30 on 22 December in Paris, then across the change of hour.
        #expect(["2026-12-21", "2026-12-22", "2026-12-29", "2027-04-01", "2027-02-31", "soon"].map { daysTo($0, now: 1_797_895_800_000, calendar: paris) } == [-1, 0, 7, 100, nil, nil])
        // Regression: a day that begins at one o'clock was not counted.
        var cairo = Calendar(identifier: .gregorian)
        cairo.timeZone = TimeZone(identifier: "Africa/Cairo")!
        let eve = cairo.date(from: DateComponents(year: 2026, month: 4, day: 24, hour: 12))!.timeIntervalSince1970 * 1000
        #expect(daysTo("2026-04-25", now: eve, calendar: cairo) == 1 && daysTo("2026-04-23", now: eve, calendar: cairo) == -1)
    }

    @Test func aSessionStartsInTheFolderOfItsProject() async {
        let (files, reader) = setUp(["session": SID])
        func start() async -> Start { await reader.start("fix-it-abc") }
        #expect(await start() == UNKNOWN)
        // Regression: the projects' folder took the place of one that was not found, and the session started there.
        files.folders.insert("/h/Dev")
        #expect(await start() == UNKNOWN)
        #expect(await reader.full().tasks?.first?.folder == nil)
        // Elsewhere on the disk: the session that wrote the task says where.
        files.folders.insert("/x/tables")
        // Regression: a transcript that had not said it yet was held to have no folder.
        files.put("/h/.claude/projects/p/\(SID).jsonl", "{\"type\":\"mode\"}\n")
        #expect(await start() == UNKNOWN)
        files.put("/h/.claude/projects/p/\(SID).jsonl", "{\"type\":\"mode\"}\n" + String(decoding: json(["cwd": "/x/tables"]), as: UTF8.self) + "\n")
        #expect(await start() == .session(task: "fix-it-abc", folder: "/x/tables"))
        files.folders.insert("/h/Dev/tables")
        #expect(await start() == .session(task: "fix-it-abc", folder: "/h/Dev/tables"))
        #expect(await reader.full().tasks?.first?.folder == "tables")
    }

    @Test func aProjectNameNeverLeadsOutOfDev() async {
        for name in ["../..", "/etc", "a/b", "..", "~", "$(x)", ".", ".ssh"] {
            let (files, reader) = setUp(["project": name])
            files.folders.formUnion(["/h/Dev", "/h/Dev/a/b", "/etc", "/h/Dev/../..", "/h/Dev/..", "/h/Dev/.", "/h/Dev/.ssh"])
            #expect(await reader.start("fix-it-abc") == UNKNOWN)
        }
    }

    /// Every kind of project a real list was seen to hold, on a disk laid out like a real one; the names are invented. nil: the owner is asked.
    @Test(arguments: [
        ("Dev", "/h/Dev"), (".claude", "/h/.claude"), ("Vieux Papiers", CLOUD + "/Vieux Papiers"), ("envois", DRIVE + "/envois"),
        ("general", nil), ("radeau", nil), ("epave", nil), ("tri-2026-01-02", nil),
    ] + IN_DEV.map { ($0, "/h/Dev/\($0)") } as [(String, String?)])
    func everyRealProjectHasItsFolder(project: String, folder: String?) async {
        // The session that wrote the task was started in ~/Dev, as most are: it says nothing of the project's place.
        let (files, reader) = setUp(["project": project, "session": SID])
        files.folders.formUnion(["/h/Dev", CLOUD + "/Vieux Papiers", DRIVE + "/envois"] + IN_DEV.map { "/h/Dev/\($0)" })
        func started(_ id: String, _ cwd: String) { files.put("/h/.claude/projects/\(String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }))/\(id).jsonl", json(["cwd": cwd])) }
        started(SID, "/h/Dev")
        started("a1", CLOUD + "/Vieux Papiers")
        started("a2", DRIVE + "/envois")
        // Its folder was deleted since.
        started("a3", "/h/Dev/epave")
        #expect(await reader.start("fix-it-abc") == (folder.map { .session(task: "fix-it-abc", folder: $0) } ?? UNKNOWN))
        #expect(await reader.full().tasks?.first?.folder == folder.map { ($0 as NSString).lastPathComponent })
    }

    @Test func twoFoldersOfTheSameNameAreNotChosenBetween() async {
        let (files, reader) = setUp(["project": "cartes"])
        files.folders.formUnion(["/h/Dev", "/h/a/cartes", "/h/b/cartes", "/h/c/mes-cartes", "/x/cartes"])
        func started(_ dir: String, _ cwd: String) { files.put("/h/.claude/projects/\(dir)/s.jsonl", json(["cwd": cwd])) }
        // Ends alike once written with dashes, and is another; and one outside the home folder.
        started("-h-c-mes-cartes", "/h/c/mes-cartes")
        started("-x-cartes", "/x/cartes")
        #expect(await reader.start("fix-it-abc") == UNKNOWN)
        started("-h-a-cartes", "/h/a/cartes")
        #expect(await reader.start("fix-it-abc") == .session(task: "fix-it-abc", folder: "/h/a/cartes"))
        started("-h-b-cartes", "/h/b/cartes")
        #expect(await reader.start("fix-it-abc") == UNKNOWN)
        // Even when the session that wrote the task was started in one of them.
        let (more, second) = setUp(["project": "cartes", "session": SID])
        more.folders.formUnion(["/h/Dev", "/h/a/cartes", "/h/b/cartes"])
        more.put("/h/.claude/projects/-h-a-cartes/\(SID).jsonl", json(["cwd": "/h/a/cartes"]))
        #expect(await second.start("fix-it-abc") == .session(task: "fix-it-abc", folder: "/h/a/cartes"))
        more.put("/h/.claude/projects/-h-b-cartes/s.jsonl", json(["cwd": "/h/b/cartes"]))
        #expect(await second.start("fix-it-abc") == UNKNOWN)
        // The same one by two roads is one.
        files.links["/h/b/cartes"] = "/h/a/cartes"
        #expect(await reader.start("fix-it-abc") != UNKNOWN)
    }

    /// Regression: both are kept by Claude under « -h-a-b-cartes », and the first one read was taken for the only one.
    @Test func twoFoldersWrittenTheSameAreNotChosenBetween() async {
        let (files, reader) = setUp(["project": "cartes"])
        files.folders.formUnion(["/h/Dev", "/h/a-b/cartes", "/h/a/b/cartes"])
        files.put("/h/.claude/projects/-h-a-b-cartes/1.jsonl", json(["cwd": "/h/a-b/cartes"]))
        #expect(await reader.start("fix-it-abc") == .session(task: "fix-it-abc", folder: "/h/a-b/cartes"))
        for i in 2...30 { files.put("/h/.claude/projects/-h-a-b-cartes/\(i).jsonl", json(["cwd": "/h/a-b/cartes"])) }
        files.put("/h/.claude/projects/-h-a-b-cartes/99.jsonl", json(["cwd": "/h/a/b/cartes"]))
        #expect(await reader.start("fix-it-abc") == UNKNOWN)
    }

    /// Regression, on a real disk: it says yes to any case, and « ATELIER » was started as such, a second folder in Claude's eyes.
    @Test func theFolderIsWrittenAsTheDiskWritesIt() async throws {
        let home = try #require(Disk().real(NSTemporaryDirectory())) + "/bivouac-\(UUID().uuidString)", disk = FileManager.default
        defer { try? disk.removeItem(atPath: home) }
        for f in ["Dev/atelier", ".claude/state/tasks", ".claude/projects/p", "Ailleurs/Phares"] { try disk.createDirectory(atPath: "\(home)/\(f)", withIntermediateDirectories: true) }
        let reader = SessionsReader(home: home, processes: FakeProcesses([]))
        try json(["cwd": "\(home)/ailleurs/PHARES"]).write(to: URL(fileURLWithPath: "\(home)/.claude/projects/p/\(SID).jsonl"))
        for (project, folder) in [("ATELIER", "Dev/atelier"), ("atelier", "Dev/atelier"), ("dev", "Dev"), ("phares", "Ailleurs/Phares")] {
            try json(task(["project": project, "session": SID])).write(to: URL(fileURLWithPath: "\(home)/.claude/state/tasks/fix-it-abc.json"))
            #expect(await reader.start("fix-it-abc") == .session(task: "fix-it-abc", folder: "\(home)/\(folder)"))
        }
    }

    @Test func theFolderTheOwnerChoosesIsTheOneUsed() async {
        let (files, reader) = setUp(["project": "tables"])
        files.folders.formUnion(["/h/Dev", "/h/Dev/tables", "/h/Un autre"])
        #expect(await reader.start("fix-it-abc", in: "/h/Un autre") == .session(task: "fix-it-abc", folder: "/h/Un autre"))
        #expect(await reader.start("fix-it-abc", in: "/h/parti") == .none("ce dossier n'existe plus"))
        #expect(await reader.start("other", in: "/h/Un autre") == .none("cette tâche n'existe plus"))
    }

    @Test func aClosedOrMissingTaskStartsNothing() async {
        let (files, reader) = setUp(["status": "done"])
        files.folders.insert("/h/Dev")
        #expect(await reader.start("fix-it-abc") == .none("cette tâche est déjà fermée"))
        for id in ["other", "../../x", "", "a'; rm -rf x"] { #expect(await reader.start(id) == .none("cette tâche n'existe plus")) }
    }

    private func setUp(_ o: [String: Any] = [:]) -> (FakeFiles, SessionsReader) {
        let files = FakeFiles()
        files.put("\(DIR)/fix-it-abc.json", json(task(o)))
        return (files, reader(files, FakeProcesses([])))
    }
    private func disk(_ files: FakeFiles) -> [String: Any] { jsonObject(files.data("\(DIR)/fix-it-abc.json")!)! }

    @Test func tickedThenUntickedItIsTheSameTaskUnknownFieldsIncluded() async {
        let (files, reader) = setUp(["mystery": ["a": 0.1, "b": [1, NSNull()]], "session": SID])
        let before = disk(files)
        let done = await reader.setTask("fix-it-abc", done: true)
        #expect(done.failed == nil && done.tasks?.map(\.isDone) == [true])
        #expect(disk(files)["status"] as? String == "done" && disk(files)["endedAt"] as? Double == NOW)
        #expect((disk(files)["mystery"] as? NSDictionary) == (before["mystery"] as? NSDictionary))
        #expect(await reader.setTask("fix-it-abc", done: false).failed == nil)
        #expect(disk(files) as NSDictionary == before as NSDictionary)
    }

    @Test func aTaskThatIsNotThereIsNeverCreated() async {
        let (files, reader) = setUp()
        for id in ["other", "../../x", "", "fix-it-abc.json"] { #expect(await reader.setTask(id, done: true).failed != nil) }
        files.beforeReplace = { files.remove("\(DIR)/fix-it-abc.json") }
        #expect(await reader.setTask("fix-it-abc", done: true).failed == "cette tâche n'existe plus")
        #expect(files.paths.isEmpty)
    }

    @Test func aDroppedOrBrokenTaskIsLeftAlone() async {
        let (files, reader) = setUp(["status": "dropped"])
        #expect(await reader.setTask("fix-it-abc", done: false).failed != nil)
        #expect(disk(files)["status"] as? String == "dropped")
        files.put("\(DIR)/fix-it-abc.json", "{\"id\":")
        let r = await reader.setTask("fix-it-abc", done: true)
        #expect(r.failed != nil && r.unreadableTasks == 1 && files.data("\(DIR)/fix-it-abc.json") == Data("{\"id\":".utf8))
    }

    @Test func aChangeMadeElsewhereMeanwhileIsKept() async {
        let (files, reader) = setUp()
        files.beforeReplace = { files.put("\(DIR)/fix-it-abc.json", json(task(["text": "Reworded"]))) }
        #expect(await reader.setTask("fix-it-abc", done: true).failed == nil)
        #expect(disk(files)["text"] as? String == "Reworded" && disk(files)["status"] as? String == "done")
    }
}
