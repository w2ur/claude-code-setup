import Foundation
import Testing
@testable import BivouacCore

/// As JavaScript writes it: slashes are not escaped.
private func line(_ o: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes) + Data([10]) }
private func wrote(_ plan: String, _ id: String, tool: String = "Write", cwd: String = "/h/Dev/atlas") -> Data {
    line(["type": "assistant", "cwd": cwd, "message": ["content": [["type": "tool_use", "id": id, "name": tool, "input": ["file_path": "/h/\(plan)", "content": "x"]]]]])
}
private func answered(_ id: String, isRefused: Bool = false) -> Data {
    line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": id, "is_error": isRefused, "content": "fait"]]]])
}

@Suite final class Plans {
    private let files = FakeFiles(), folder = NSTemporaryDirectory() + "bivouac-\(UUID().uuidString)"
    private final class Time: @unchecked Sendable { var now = NOW }
    private let time = Time()
    private func plans() async -> PlansReader { let p = plans(isOpen: true); await p.want(); return p }
    private func plans(isOpen: Bool) -> PlansReader {
        let clock: @Sendable () -> Double = { [time] in time.now }
        return PlansReader(documents: DocumentsReader(home: "/h", files: files, clock: clock), store: RemarkStore(file: OwnFile(folder: folder), clock: clock), home: "/h", files: files, clock: clock)
    }
    private func put(_ name: String, _ text: String = "# Plan\n\nDes mots.", daysAgo: Double = 1) { files.put("/h/.claude/plans/\(name)", text, modified: NOW - daysAgo * DAY, created: NOW - daysAgo * DAY) }
    private func transcript(_ session: String, _ data: Data, project: String = "-h-Dev", modified: Double = NOW) { files.put("/h/.claude/projects/\(project)/\(session).jsonl", data, modified: modified) }
    /// Looked for anew, or as the last window kept it.
    private func session(_ plan: String = "a.md", isKept: Bool = false) async -> PlanSession? {
        if !isKept { try? FileManager.default.removeItem(atPath: folder) }
        let p = await plans(); _ = await p.trace()
        return await p.view().rows?.first { $0.id == ".claude/plans/\(plan)" }?.session
    }
    @Test func noTranscriptIsReadBeforeTheDocumentsAreOpened() async {
        put("a.md"); transcript(SID, wrote(".claude/plans/a.md", "t1") + answered("t1"))
        let p = plans(isOpen: false)
        #expect(await p.view().rows?.count == 1)
        #expect(await p.trace() == false)
        #expect(!files.reads.contains { $0.path.contains("/projects/") })
        await p.want()
        #expect(await p.trace())
    }
    init() { files.folders.insert("/h/.claude/plans") }
    deinit { try? FileManager.default.removeItem(atPath: folder) }
    private let remark = Remark(id: "a", quote: "Des mots.", before: "", after: "", hasTwin: false, of: NOW - DAY, text: "à revoir")

    @Test func fiveAtMostOfTheLastFourteenDaysWithoutTheirReviews() async {
        for i in 1...7 { put("p\(i).md", "# P\(i)", daysAgo: Double(i)) }
        put("p1-review.md", daysAgo: 0.1); put("old.md", daysAgo: 14.01); put("notes.txt", daysAgo: 0.1)
        put("\(SID)-drafts/plan-for-review.md", "# Brouillon", daysAgo: 0.5); put("\(SID)-drafts/plan-for-review-review.md", daysAgo: 0.2)
        #expect(await plans().view().rows?.map(\.title) == ["Brouillon", "P1", "P2", "P3", "P4"])
        for i in 1...6 { files.remove("/h/.claude/plans/p\(i).md") }
        put("edge.md", "# Bord", daysAgo: 14)
        #expect(await plans().view().rows?.map(\.title) == ["Brouillon", "P7", "Bord"])
    }

    @Test func theOthersThroughTheSearchAndNoneTwice() async {
        put("a.md", "# Phares éteints", daysAgo: 40); put("a-review.md", "# Phares, relecture", daysAgo: 40)
        let r = DocumentsReader(home: "/h", files: files, clock: { NOW })
        #expect(await r.list("").rows.map(\.id) == [".claude/plans/a-review.md"])
        #expect(await r.list("phares").rows.map { [$0.id, "\($0.isPlan)"] } == [[".claude/plans/a-review.md", "false"], [".claude/plans/a.md", "true"]])
        let p = await plans(), page = await p.page(".claude/plans/a.md")
        #expect(page.plan?.id == ".claude/plans/a.md" && page.remarks == [])
        // On the page, it is followed as the ones in the list are.
        let v = await p.view()
        #expect(v.rows == [] && v.open?.id == ".claude/plans/a.md")
        #expect(await p.page(".claude/plans/a-review.md").plan == nil)
    }

    @Test func aFolderNotReadIsNotAnEmptyOne() async {
        var v = await plans().view()
        #expect(v.rows == [] && v.why == nil)
        files.broken = ["/h/.claude/plans"]
        v = await plans().view()
        #expect(v.rows == nil && v.why != nil)
        let p = await plans(); await p.use(Folders(projects: "Dev", read: ["Dev"]))
        v = await p.view()
        #expect(v.rows == [] && v.why != nil)
        put("a.md")
        #expect(await p.page(".claude/plans/a.md").text == nil)
    }

    /// The rules of documents hold for plans.
    @Test func onlyAPlanOfTheWalkIsOpenedOrWrittenAbout() async {
        put("a.md"); files.put("/h/.ssh/key.md", "SECRET"); put("lien.md")
        files.links["/h/.claude/plans/lien.md"] = "/h/.ssh/key.md"
        let p = await plans()
        for id in [".claude/plans/lien.md", ".claude/plans/../../.ssh/key.md", ".claude/plans/absent.md", "/h/.claude/plans/a.md", ".ssh/key.md"] {
            #expect(await p.page(id).text == nil, "\(id)")
            #expect(await p.keep(id, [remark], turn: 1).isKept == false, "\(id)")
        }
        #expect(await p.view().rows?.map(\.id) == [".claude/plans/a.md"])
        #expect(files.paths.contains { $0.contains("remarques") } == false && !FileManager.default.fileExists(atPath: folder))
    }

    @Test func readCommentedAndFollowed() async {
        put("a.md")
        let p = await plans(), id = ".claude/plans/a.md"
        var row = await p.view().rows?.first
        #expect(row?.seenAt == nil && row?.remarks == 0)
        let page = await p.page(id)
        await p.seen(id, version: page.modifiedAt!)
        #expect(await p.keep(id, [remark], turn: 1).isKept)
        row = await p.view().rows?.first
        #expect(row?.seenAt == NOW - DAY && row?.remarks == 1 && row?.copied == 0)
        // Written again: seen at once, and the page keeps its own remarks.
        put("a.md", "# Autre", daysAgo: 0.1)
        row = await p.view().rows?.first
        #expect(row?.title == "Autre" && row!.modifiedAt > row!.seenAt!)
        let again = await p.page(id, isAgain: true)
        #expect(again.text == "# Autre" && again.remarks == nil && again.modifiedAt == row?.modifiedAt)
        #expect(await plans().page(id).remarks == [remark])
        #expect(files.data("/h/\(id)") == Data("# Autre".utf8))
    }

    @Test func theRemarksOfAPlanThatIsGoneAreSaidAndKept() async {
        put("a.md", "# Le plan"); put("b.md")
        let id = ".claude/plans/a.md", p = await plans()
        _ = await p.page(id)
        #expect(await p.keep(id, [remark], turn: 1).isKept)
        files.remove("/h/\(id)")
        let v = await p.view()
        #expect(v.gone.map { [$0.title, "\($0.isGone)", "\($0.remarks!)"] } == [["Le plan", "true", "1"]] && v.open?.isGone == true)
        let late = await plans(), page = await late.page(id)
        #expect(page.text == nil && page.why != nil && page.remarks == [remark] && page.plan?.isGone == true)
        // Reading another plan does not sweep them away; taken back one by one, they leave the list.
        let other = await late.page(".claude/plans/b.md")
        await late.seen(".claude/plans/b.md", version: other.modifiedAt!)
        #expect(await late.view().gone.count == 1)
        let third = await plans(), b = await third.page(".claude/plans/b.md")
        await third.seen(".claude/plans/b.md", version: b.modifiedAt!)
        #expect(await third.view().gone.count == 1)
        #expect(await late.keep(id, [], turn: 2).isKept)
        #expect(await late.view().gone == [])
        // A folder that cannot be read says nothing of what is gone.
        put("a.md")
        _ = await late.page(id); _ = await late.keep(id, [remark], turn: 3)
        files.broken = ["/h/.claude/plans"]
        #expect(await late.view().gone == [])
    }

    @Test func nothingIsSaidGoneWhenAFolderWasMissed() async {
        put("a.md"); put("\(SID)-drafts/plan-for-review.md")
        let id = ".claude/plans/\(SID)-drafts/plan-for-review.md", p = await plans()
        _ = await p.page(id)
        #expect(await p.keep(id, [remark], turn: 1).isKept)
        files.broken = ["/h/.claude/plans/\(SID)-drafts"]
        let v = await p.view()
        #expect(v.rows?.map(\.id) == [".claude/plans/a.md"] && v.gone == [] && v.open == nil)
        #expect(await plans().page(id).plan == nil)
    }

    @Test func aSearchWithNothingToLookForHoldsBackNoOther() async {
        let p = await plans()
        #expect(await p.trace() == false)
        put("a.md"); transcript(SID, wrote(".claude/plans/a.md", "t1") + answered("t1"))
        #expect(await p.trace())
        #expect(await p.view().rows?.first?.session?.id == SID)
    }

    @Test func aTranscriptThatDidNotChangeIsNotReadAgain() async {
        put("a.md", daysAgo: 2)
        // Its last line is still being written.
        transcript(OTHER, line(["type": "user"]) + Data("{\"type\":".utf8))
        let p = await plans(), at = "/h/.claude/projects/-h-Dev/\(OTHER).jsonl"
        _ = await p.trace()
        #expect(files.reads.contains { $0.path == at })
        files.reads = []
        put("b.md")
        #expect(await p.trace())
        #expect(!files.reads.contains { $0.path == at })
    }

    @Test func aSearchThatFailedWaitsBeforeTheNext() async {
        put("a.md"); transcript(SID, wrote(".claude/plans/a.md", "t1") + answered("t1")); transcript("0-abime", line([:]))
        let bad = "/h/.claude/projects/-h-Dev/zz.jsonl"
        files.put(bad, "x"); files.unreadable = [bad]
        let p = await plans()
        #expect(await p.trace() == false)
        files.unreadable = []
        #expect(await p.trace() == false)
        time.now += 61_000
        #expect(await p.trace())
    }

    @Test func aSessionIsNamedOnlyWhenItIsTheOne() async {
        let id = ".claude/plans/a.md"
        put("a.md")
        #expect(await session() == nil)
        transcript(SID, wrote(id, "t1") + answered("t1") + line(["type": "ai-title", "aiTitle": "Une idée"]) + line(["type": "agent-name", "agentName": "Carte\nd’été"]))
        #expect(await session() == PlanSession(id: SID, name: "Carte d’été"))
        // Refused, or about another file: no writer. Not answered yet: perhaps one, so it is not known.
        transcript(OTHER, wrote(id, "t2", tool: "Edit") + answered("t2", isRefused: true) + wrote(id, "t3", tool: "Read") + wrote(".claude/plans/a-review.md", "t4") + answered("t4") + wrote(".claude/plans/ba.md", "t5") + answered("t5") + line(["type": "user", "message": ["content": "/h/\(id) \"tool_use\" \"file_path\""]]))
        #expect(await session()?.id == SID)
        transcript(OTHER, wrote(id, "t2", tool: "Edit"))
        #expect(await session() == nil)
        transcript(OTHER, wrote(id, "t2", tool: "Edit") + answered("t2"))
        #expect(await session() == nil)
        // One transcript that cannot be read: it may be the second.
        files.unreadable = ["/h/.claude/projects/-h-Dev/\(OTHER).jsonl"]
        #expect(await session() == nil)
    }

    @Test func aDraftNamesItsSession() async {
        put("\(SID)-drafts/plan-for-review.md")
        #expect(await session("\(SID)-drafts/plan-for-review.md")?.id == SID)
        put("mes-drafts/plan.md")
        #expect(await session("mes-drafts/plan.md") == nil)
        transcript(OTHER, wrote(".claude/plans/\(SID)-drafts/plan-for-review.md", "t1") + answered("t1"))
        #expect(await session("\(SID)-drafts/plan-for-review.md") == nil)
    }

    @Test func theProjectIsTheFolderItWasWrittenFrom() async {
        for (cwd, want) in [("/h/Dev/atlas", "atlas"), ("/h/Dev/atlas/docs/x", "atlas"), ("/h/Dev", nil), ("/h", nil), ("/h/.claude/state/x", nil), ("/ailleurs/carnet", "carnet")] as [(String, String?)] {
            put("a.md"); transcript(SID, wrote(".claude/plans/a.md", "t1", cwd: cwd) + answered("t1"))
            try? FileManager.default.removeItem(atPath: folder)
            let p = await plans(); _ = await p.trace()
            #expect(await p.view().rows?.first?.project == want, "\(cwd)")
        }
    }

    @Test func aTraceIsKeptAndMadeAgainForANewVersion() async {
        let id = ".claude/plans/a.md", at = "/h/.claude/projects/-h-Dev/\(SID).jsonl"
        put("a.md"); transcript(SID, wrote(id, "t1") + answered("t1"))
        #expect(await session()?.id == SID)
        files.reads = []
        let p = await plans()
        #expect(await p.trace() == false)
        #expect(await p.view().rows?.first?.session?.id == SID)
        #expect(files.reads.allSatisfy { $0.path != at })
        put("a.md", daysAgo: 0.5); transcript(OTHER, wrote(id, "t9") + answered("t9"))
        #expect(await p.view().rows?.first?.session == nil)
        _ = await p.trace()
        #expect(await p.view().rows?.first?.session == nil)
        // Warm: only what was added is read.
        files.reads = []
        let more = files.data(at)! + wrote(id, "t10") + answered("t10")
        transcript(SID, more); put("a.md", daysAgo: 0.4)
        _ = await p.view()
        #expect(files.reads.filter { $0.path == at && $0.from == 0 && $0.count > more.count / 2 }.isEmpty)
    }

    @Test func aTraceMadeTooEarlyIsMadeAgain() async {
        put("a.md", daysAgo: 0)
        let p = await plans()
        _ = await p.trace()
        #expect(await p.view().rows?.first?.session == nil)
        transcript(SID, wrote(".claude/plans/a.md", "t1") + answered("t1"))
        time.now += 61_000
        #expect(await p.view().rows?.first?.session?.id == SID)
    }
}
