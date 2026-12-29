import Foundation
import Testing
@testable import BivouacCore

private func documents(_ files: FakeFiles, now: @escaping @Sendable () -> Double = { NOW }) -> DocumentsReader { DocumentsReader(home: "/h", files: files, clock: now) }

@Suite struct Documents {
    private let files = FakeFiles()

    @Test func theTitleIsWhatTheDocumentSaysOfItself() {
        #expect(titleIn("<!-- portfolio\nname: \"x\"\n-->\n\n# The **Atlas**\n", name: "README.md") == "The Atlas")
        #expect(titleIn("---\nname: river-notes\ndescription: d\n---\n\nplain", name: "a.md") == "river-notes")
        #expect(titleIn("---\nname: river-notes\n---\n# Rivers", name: "a.md") == "Rivers")
        #expect(titleIn("```\n# a comment\n```\n## See [the map](x.md)", name: "a.md") == "See the map")
        #expect(titleIn("", name: "a.md") == "a")
        #expect(titleIn("\u{FEFF}# Rivers", name: "a.md") == "Rivers")
        // Regression: one empty title made the scene refuse the whole list.
        #expect(titleIn("---\nname: <skill-name>\n---\ntext", name: "T.md") == "T" && titleIn("# \u{FEFF}", name: " .md") == "sans titre")
    }

    @Test func eachGoesToItsGroupAndItsPlace() {
        func at(_ id: String) -> [String]? { placed(id).map { [$0.group.rawValue, $0.place] } }
        #expect(at("Dev/atlas/README.md") == ["projets", "atlas"])
        #expect(at("Dev/atlas/docs/a.md") == ["projets", "atlas, docs"])
        #expect(at(".claude/state/night-1/sheet.md") == ["sessions", "night-1"])
        #expect(at(".claude/plans/a.md") == ["sessions", "plan"])
        #expect(at(".claude/projects/-h-Dev-atlas/memory/a.md") == ["memoire", "atlas"])
        #expect(at(".claude/projects/-h-Dev-atlas/notes.md") == nil && at(".claude/projects/-h-Dev-atlas/tool-results/a.md") == nil)
        #expect(at(".claude/skills/tests/SKILL.md") == ["reglages", "skills, tests"])
        #expect(at("Documents/a.md") == nil && at(".ssh/a.md") == nil && at("a.md") == nil)
    }

    @Test func recentOnesLeaveOutCopiesAndDataAndASearchFindsThem() async {
        for i in 0..<5 { files.put("/h/.claude/state/copy/f\(i).md", "# Copied \(i)", modified: NOW) }
        files.put("/h/.claude/state/night/sheet.md", "# Fiche d’été", modified: NOW - 10_000)
        files.put("/h/Dev/atlas/README.md", "# Atlas", modified: NOW - 5_000)
        files.put("/h/Dev/atlas/data/2020/row.md", "# Row", modified: NOW - 4_000)
        let r = documents(files), recent = await r.list("")
        #expect(recent.rows.map(\.title) == ["Fiche d’été", "Atlas"] && recent.total == 8)
        #expect(await r.list("COPIED").found == 5)
        #expect(await r.list("ete fiche").rows.map(\.id) == [".claude/state/night/sheet.md"])
        #expect(await r.list("atlas").rows.map(\.title) == ["Atlas", "Row"])
        #expect(await r.list("nowhere").rows == [])
    }

    @Test func onlyWhatTheWalkFoundIsOpened() async {
        for (path, text) in [("/h/.ssh/key.md", "k"), ("/h/Documents/a.md", "a"), ("/h/Dev/atlas/.env", "SECRET"), ("/h/Dev/atlas/node_modules/x/README.md", "x"), ("/h/Dev/atlas/.hidden/a.md", "h"), ("/h/Dev/atlas/a.md", "fine")] { files.put(path, text) }
        files.put("/h/Dev/atlas/link.md", "led away")
        files.links["/h/Dev/atlas/link.md"] = "/h/.ssh/key.md"
        let r = documents(files)
        #expect(await r.page("Dev/atlas/a.md").text == "fine")
        for id in [".ssh/key.md", "Documents/a.md", "Dev/atlas/.env", "Dev/atlas/node_modules/x/README.md", "Dev/atlas/.hidden/a.md", "Dev/atlas/link.md", "Dev/atlas/../../.ssh/key.md", "/h/Dev/atlas/a.md", ""] {
            let page = await r.page(id)
            #expect(page.text == nil && page.why != nil, "\(id)")
            #expect(await r.path(of: id) == nil)
        }
    }

    @Test func aPartNotReadIsSaid() async {
        files.put("/h/Dev/atlas/a.md", "a")
        files.folders.insert("/h/.claude/plans")
        files.broken = ["/h/.claude/plans"]
        #expect(await documents(files).list("").unread == ["écrits des sessions"])
        files.broken = ["/h/Dev/atlas/a.md"]
        #expect(await documents(files).list("a").unread == ["projets"])
    }

    /// Regressions of the review: a deep file vanished without a word, and the title of a linked file was read before its path was checked.
    @Test func nothingIsLeftOutInSilenceNorReadOutside() async {
        files.put("/h/Dev/" + (0..<14).map { "d\($0)/" }.joined() + "a.md", "# Deep")
        #expect(await documents(files).list("deep").found == 1)
        files.put("/h/Dev/" + (0..<60).map { "e\($0)/" }.joined() + "a.md", "# Too deep")
        #expect(await documents(files).list("").unread == ["projets"])
        files.put("/h/Dev/atlas/link.md", "# SECRET")
        files.put("/h/Dev/atlas/twin.md", "# Twin")
        files.links = ["/h/Dev/atlas/link.md": "/h/.env", "/h/Dev/atlas/twin.md": "/h/Dev/atlas/a.md"]
        #expect(await documents(files).list("secret").found == 0)
        #expect(await documents(files).list("twin").found == 1)
        files.put("/h/.claude/skills/x/SKILL.md", "# Elsewhere")
        files.links["/h/.claude/skills"] = "/x/skills"
        let v = await documents(files).list("elsewhere")
        #expect(v.found == 0 && v.unread.contains("réglages"))
    }

    @Test func aDocumentNotReadIsNotSaidGone() async {
        files.put("/h/Dev/atlas/a.md", "a")
        #expect(await documents(files).page("Dev/atlas/b.md").why == "Ce document n’est plus là.")
        files.broken = ["/h/Dev/atlas"]
        #expect(await documents(files).page("Dev/atlas/a.md").why == "Ce document n’est pas dans les dossiers lus.")
    }

    @Test func aLongDocumentSaysItIsCut() async {
        files.put("/h/Dev/atlas/a.md", String(repeating: "x", count: PAGE_MAX + 5))
        let page = await documents(files).page("Dev/atlas/a.md")
        #expect(page.isCut && page.text?.count == PAGE_MAX)
    }

    @Test func aNewDocumentIsSeenAfterTheListHasAged() async {
        files.put("/h/Dev/atlas/a.md", "# A")
        final class Time: @unchecked Sendable { var now = NOW }
        let time = Time()
        let r = documents(files) { time.now }
        #expect(await r.list("").total == 1)
        files.put("/h/Dev/atlas/b.md", "# B")
        #expect(await r.list("").total == 1)
        // Asked for by name before the list has aged: looked for again.
        #expect(await r.page("Dev/atlas/b.md").text == "# B")
        time.now += WALK_KEPT_MS
        #expect(await r.list("").total == 2)
    }
}
