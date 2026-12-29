import Foundation
import Testing
@testable import BivouacCore

private let ATLAS = ".claude/projects/-h-Dev-atlas/memory"

@Suite struct Memory {
    private let files = FakeFiles()
    private func reader(now: @escaping @Sendable () -> Double = { NOW }) -> DocumentsReader { DocumentsReader(home: "/h", files: files, clock: now) }
    private func note(_ id: String, _ text: String = "text", modified: Double = NOW) { files.put("/h/\(id)", text, modified: modified) }

    @Test func aNoteSaysWhatItIs() {
        let head = noteHead("---\nname: tide-tables\ndescription: \"Les \\\"grandes\\\" marées\"\nmetadata:\n  type: reference\n---\n\nVoir [[ink_choice]], [[lights|les phares]] et [le carnet](log-book.md#ports).\n\n[loin](https://example.com/z.md) [ailleurs](../b/c.md)")
        #expect(head == NoteHead(name: "tide-tables", about: "Les \"grandes\" marées", kind: .reference, refs: ["ink-choice", "lights", "log-book"]))
        #expect(noteHead("---\r\ndescription: >\r\n  Deux\r\n  lignes\r\ntype: rumeur\r\n---\r\ntext") == NoteHead(name: nil, about: "Deux lignes", kind: nil, refs: []))
        #expect(noteHead("name: not a front matter\n[[a]]") == NoteHead(name: nil, about: nil, kind: nil, refs: ["a"]))
        // A front matter that never ends is text.
        #expect(noteHead("---\nname: a\n[[b]]") == NoteHead(name: nil, about: nil, kind: nil, refs: ["b"]))
        #expect(noteHead("") == NoteHead(name: nil, about: nil, kind: nil, refs: []))
    }

    @Test func aTitleComesFromTheNameOfTheFile() {
        #expect(noteTitle("feedback_far_ideas_are_things.md") == "Far ideas are things")
        #expect(noteTitle("project_night_review_2026_12_21.md") == "Night review" && noteTitle("log-20261222.md") == "Log" && noteTitle("project_plan_2026_10.md") == "Plan")
        #expect(noteTitle("project_.md") == "Project_")
        #expect(noteTitle(" .md") == "sans titre" && noteTitle("2026_12.md") == "2026 12")
    }

    @Test func theNamesOfLinksAreFoundInTheirOwnFolder() async {
        note("\(ATLAS)/project_tides.md", "[[ink-choice]] [[INK_CHOICE]] [[project-tides]] [[nowhere]] [[far]]")
        note("\(ATLAS)/feedback_ink.md", "---\nname: ink-choice\ntype: feedback\n---\n[x](project_tides.md)")
        note(".claude/projects/-h-Dev-voyages/memory/far.md", "[[project_tides]]")
        note("\(ATLAS)/MEMORY.md", "- [Tides](project_tides.md)")
        let v = await reader().memory("")
        #expect(v.notes.map(\.id) == ["\(ATLAS)/feedback_ink.md", "\(ATLAS)/project_tides.md", ".claude/projects/-h-Dev-voyages/memory/far.md"])
        #expect(v.notes.map(\.links) == [["\(ATLAS)/project_tides.md"], ["\(ATLAS)/feedback_ink.md"], []])
        #expect(v.notes.map(\.place) == ["atlas", "atlas", "voyages"] && v.notes.map(\.kind) == [.feedback, nil, nil] && v.unread == [])
    }

    @Test func wordsAreLookedForInTheTextAndTheTitleCountsFirst() async {
        note("\(ATLAS)/a.md", "La marée d’été", modified: NOW - 1)
        note("\(ATLAS)/maree.md", "rien", modified: NOW - 9)
        note("\(ATLAS)/b.md", "rien", modified: NOW - 2)
        let r = reader()
        #expect(await r.memory("MAREE").found == ["\(ATLAS)/maree.md", "\(ATLAS)/a.md"])
        #expect(await r.memory("ete maree").found == ["\(ATLAS)/a.md"])
        #expect(await r.memory("").found == ["a", "b", "maree"].map { "\(ATLAS)/\($0).md" })
        let none = await r.memory("nowhere")
        #expect(none.found == [] && none.notes.count == 3 && none.words == "nowhere")
    }

    @Test func aNoteIsReadLikeADocumentAndIsNotOneOfThem() async {
        note("\(ATLAS)/a.md", "le texte")
        files.put("/h/.claude/projects/-h-Dev-atlas/s.jsonl", "{}")
        files.put("/h/.claude/projects/-h-Dev-atlas/tool-results/x.md", "x")
        files.put("/h/Dev/atlas/README.md", "# Atlas")
        let r = reader(), page = await r.page("\(ATLAS)/a.md")
        #expect(page.text == "le texte" && page.place == "atlas")
        #expect(await r.path(of: "\(ATLAS)/a.md") == "/h/\(ATLAS)/a.md")
        #expect(await r.list("").total == 1)
        #expect(await r.list("texte").found == 0)
        #expect(await r.page("\(ATLAS)/MEMORY.md").text == nil)
        #expect(await r.page(".claude/projects/-h-Dev-atlas/tool-results/x.md").text == nil)
    }

    @Test func aProjectNotReadIsSaidAndOnlyInTheMemory() async {
        note("\(ATLAS)/a.md")
        files.put("/h/Dev/atlas/README.md", "# Atlas")
        note(".claude/projects/-h-Dev-voyages/memory/b.md")
        files.broken = ["/h/\(ATLAS)"]
        var v = await reader().memory("")
        #expect(v.unread == ["atlas"] && v.notes.count == 1)
        #expect(await reader().list("").unread == [])
        files.broken = ["/h/.claude/projects"]
        v = await reader().memory("")
        #expect(v.unread == ["toute la mémoire"] && v.notes == [])
        // Listed but not readable: it stays on the map, and what is missing is said.
        files.unreadable = ["/h/\(ATLAS)/a.md"]; files.broken = []
        v = await reader().memory("")
        #expect(v.unread == ["atlas"] && v.notes.count == 2)
        files.unreadable = []
    }

    @Test func aLinkOutOfTheMemoryIsNotRead() async {
        note("\(ATLAS)/key.md", "SECRET"); note("\(ATLAS)/log.md", "SECRET")
        files.links = ["/h/\(ATLAS)/key.md": "/h/.ssh/key.md", "/h/\(ATLAS)/log.md": "/h/.claude/projects/-h-Dev-atlas/log.md"]
        #expect(await reader().memory("secret").notes == [])
    }

    @Test func aFolderOutsideDevIsNamedByItsTranscript() async {
        let folder = "-h-Cloud--crits-du-soir"
        note(".claude/projects/\(folder)/memory/a.md")
        files.put("/h/.claude/projects/\(folder)/old.jsonl", "{\"cwd\":\"/h/other\"}", modified: NOW - 5)
        files.put("/h/.claude/projects/\(folder)/new.jsonl", "{\"type\":\"x\"}\n{\"cwd\":\"/h/Cloud/écrits du soir\"}\n{\"cwd\":\"/h\"}")
        #expect(await reader().memory("").notes.map(\.place) == ["écrits du soir"])
        // A transcript that speaks of another folder names nothing.
        files.put("/h/.claude/projects/\(folder)/new.jsonl", "{\"cwd\":\"/h/other\"}")
        files.put("/h/.claude/projects/\(folder)/led.jsonl", "{\"cwd\":\"/h/Cloud/écrits du soir\"}", modified: NOW + 1)
        files.links["/h/.claude/projects/\(folder)/led.jsonl"] = "/h/.ssh/id"
        #expect(await reader().memory("").notes.map(\.place) == ["autre dossier"])
        #expect(projectName("-h-Dev") == "Dev" && projectName("-h-Dev-") == nil && projectName("-h-Dev-atlas-docs") == "atlas-docs")
    }

    /// Regressions of the review: said once then forgotten, a long note cut without a word, folders left out in silence.
    @Test func whatIsMissingIsSaidEachTimeAndReadOnceItCanBe() async {
        final class Time: @unchecked Sendable { var now = NOW }
        let time = Time(), r = reader { time.now }
        note("\(ATLAS)/a.md", "phare [[b]]"); note("\(ATLAS)/b.md")
        files.unreadable = ["/h/\(ATLAS)/a.md"]
        for _ in 0..<2 { #expect(await r.memory("phare").unread == ["atlas"]); time.now += WALK_KEPT_MS }
        files.unreadable = []
        let v = await r.memory("phare")
        #expect(v.unread == [] && v.found.count == 1 && v.notes[0].links.count == 1)
        note("\(ATLAS)/a.md", String(repeating: "x", count: PAGE_MAX) + " phare", modified: NOW + 1)
        for _ in 0..<2 { time.now += WALK_KEPT_MS; #expect(await r.memory("").unread == ["atlas"]) }
    }

    @Test func noFolderIsLeftOutAndTwoOfOneNameStayTwo() async {
        note("\(ATLAS)/build/a.md"); note(".claude/projects/-h-Cloud-atlas/memory/b.md")
        files.put("/h/.claude/projects/-h-Cloud-atlas/s.jsonl", "{\"cwd\":\"/h/Cloud/atlas\"}")
        #expect(await reader().memory("").notes.map(\.place) == ["atlas", "atlas (2)"])
        files.links["/h/.claude/projects/-h-Dev-atlas"] = "/h/elsewhere"; files.links["/h/\(ATLAS)"] = "/h/elsewhere/memory"
        #expect(await reader().memory("").unread == ["atlas (2)"])
    }

    @Test func aLinkFromAProjectDoesNotBringANoteAmongTheDocuments() async {
        note("\(ATLAS)/a.md", "# Note"); files.put("/h/Dev/atlas/n.md", "# Note")
        files.links["/h/Dev/atlas/n.md"] = "/h/\(ATLAS)/a.md"
        #expect(await reader().list("").total == 0)
        #expect(await reader().page("Dev/atlas/n.md").text == nil)
    }

    @Test func aFrontMatterIsReadAsWritten() {
        #expect(noteHead("---\n\nParagraphe [[a]]\ntype: user\n\n---\nFin") == NoteHead(name: nil, about: nil, kind: nil, refs: ["a"]))
        #expect(noteHead("---\ndescription: |\n  name: faux\n  type: user\nname: vrai\ntype: project\n---\n") == NoteHead(name: "vrai", about: "name: faux type: user", kind: .project, refs: []))
        #expect(noteHead("---\ndescription: une phrase\n  qui continue\nname: n\n---").about == "une phrase qui continue")
        #expect(noteHead("[x](b.md \"titre\") [y](<d.md>) [z](f%20g.md) [[ h ]] `[[code]]`\n```\n[[code]]\n```").refs.sorted() == ["b", "d", "f g", "h"])
    }

    /// One table for the shell and the page (`state.test.mjs`): what is a link in one is a path in the other.
    @Test func theLinksOfAnoteAreThoseOfThePage() throws {
        let table = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scene/work/links.json")
        let cases = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [[Any]])
        #expect(cases.count > 20)
        for c in cases { #expect(noteHead(c[0] as! String).refs.sorted() == c[1] as! [String], "\(c[0])") }
    }

    @Test func aLinkLeftAsideIsSaidUnlessItsNotesAreRead() async {
        note("\(ATLAS)/a.md"); note("\(ATLAS)/lien.md"); files.links["/h/\(ATLAS)/lien.md"] = "/h/Dev/atlas/n.md"
        #expect(await reader().memory("").unread == ["atlas"])
        files.remove("/h/\(ATLAS)/lien.md"); note("\(ATLAS)/sous/b.md")
        #expect(await reader().memory("").unread == [])
        files.links["/h/\(ATLAS)/sous"] = "/h/elsewhere"
        #expect(await reader().memory("").unread == ["atlas"])
        files.remove("/h/\(ATLAS)/sous/b.md")
        note(".claude/projects/-h-Dev-atlas-wt/memory/a.md"); files.links["/h/.claude/projects/-h-Dev-atlas-wt"] = "/h/.claude/projects/-h-Dev-atlas"
        files.links["/h/.claude/projects/-h-Dev-atlas-wt/memory"] = "/h/\(ATLAS)"
        let v = await reader().memory("")
        #expect(v.unread == [] && v.notes.count == 1)
    }

    /// The first of two projects of one name goes: the other takes the name, though its notes did not change.
    @Test func aProjectNameFollowsTheFolders() async {
        final class Time: @unchecked Sendable { var now = NOW }
        let time = Time(), r = reader { time.now }
        note("\(ATLAS)/a.md"); note(".claude/projects/-h-Cloud-atlas/memory/b.md"); files.put("/h/.claude/projects/-h-Cloud-atlas/s.jsonl", "{\"cwd\":\"/h/Cloud/atlas\"}")
        #expect(await r.memory("").notes.first { $0.id.hasSuffix("a.md") }?.place == "atlas (2)")
        files.remove("/h/.claude/projects/-h-Cloud-atlas/memory/b.md"); time.now += WALK_KEPT_MS
        #expect(await r.memory("").notes.map(\.place) == ["atlas"])
    }

    @Test func aNoteRewrittenIsReadAgain() async {
        final class Time: @unchecked Sendable { var now = NOW }
        let time = Time(), r = reader { time.now }
        note("\(ATLAS)/a.md", "[[b]]"); note("\(ATLAS)/b.md")
        #expect(await r.memory("").notes[0].links.count == 1)
        note("\(ATLAS)/a.md", "rien", modified: NOW + 1)
        time.now += WALK_KEPT_MS
        #expect(await r.memory("").notes[0].links == [])
    }
}
