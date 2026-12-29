import Foundation
import Testing
@testable import BivouacCore

private func remark(_ id: String, _ text: String = "une remarque", quote: String = "des mots", copiedAt: Double? = nil) -> Remark {
    Remark(id: id, quote: quote, before: "avant ", after: " après", hasTwin: false, of: NOW, text: text, copiedAt: copiedAt, batch: copiedAt)
}
/// As the page sends one.
private func sent(_ o: [String: Any] = [:]) -> [String: Any] {
    ["id": "a1", "quote": "des mots", "before": "", "after": "", "hasTwin": false, "of": NOW, "place": 12, "text": "une remarque", "copiedAt": NSNull(), "batch": NSNull()].merging(o) { $1 }
}
private let PLAN = ".claude/plans/a.md"

@Suite struct Remarks {
    @Test func whatThePageSendsIsTakenWholeOrNotAtAll() {
        #expect(Remark.all([sent()])?.first?.text == "une remarque" && Remark.all([]) == [])
        #expect(Remark.all([sent(["copiedAt": 5, "batch": 5])])?.first?.copiedAt == 5)
        let odd: [[String: Any]] = [["id": "../x"], ["id": ""], ["id": 3], ["quote": ""], ["quote": String(repeating: "é", count: REMARK_QUOTE_MAX + 1)], ["text": "  \n"], ["text": String(repeating: "x", count: REMARK_TEXT_MAX + 1)],
                                    ["text": NSNull()], ["before": String(repeating: "x", count: 101)], ["after": 1], ["hasTwin": 1], ["place": -1], ["place": 1.5], ["place": "x"], ["place": NSNull()], ["of": "hier"], ["of": Double.nan], ["of": true], ["copiedAt": "x"], ["batch": Double.infinity]]
        for o in odd { #expect(Remark.all([sent(["id": "b"]), sent(o)]) == nil, "\(o.keys)") }
        #expect(Remark.all([sent(), sent()]) == nil && Remark.all("x") == nil && Remark.all(nil) == nil && Remark.all([1]) == nil)
        #expect(Remark.all([sent()])?.first?.place == 12)
        #expect(Remark.all((0..<10_001).map { sent(["id": "a\($0)"]) }) == nil)
        // The page counts as JavaScript does.
        #expect(Remark.all([sent(["text": String(repeating: "👩‍👩‍👧", count: REMARK_TEXT_MAX / 8)])]) != nil && Remark.all([sent(["text": String(repeating: "👩‍👩‍👧", count: REMARK_TEXT_MAX / 4)])]) == nil)
    }

    @Test func thePageHasTheSameLimits() throws {
        let page = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scene/passages.js"), encoding: .utf8)
        #expect(page.contains("TEXT_MAX = \(REMARK_TEXT_MAX), QUOTE_MAX = \(REMARK_QUOTE_MAX), REMARKS_MAX = \(REMARKS_MAX);"))
    }

    @Test func theBookIsReadWholeOrNotAtAll() throws {
        var book = Book()
        book.plans[PLAN] = .init(title: "A", seenAt: 3, trace: Trace(at: 4), remarks: [remark("a", "é « \u{1F600} »")])
        #expect(Book.read(try book.data()) == .book(book))
        for (text, why) in [("", Book.Why.damaged), ("[]", .damaged), (#"{"plans":{}}"#, .damaged), (#"{"version":0,"plans":{}}"#, .damaged), (#"{"version":1,"plans":{"a":{"remarks":[{"id":"x"}]}}}"#, .damaged), (#"{"version":2,"plans":7}"#, .newer)] {
            #expect(Book.read(Data(text.utf8)) == .no(why), "\(text)")
        }
    }

    @Test func changedOnBothSidesTwiceAllThreeAreKept() {
        let was = remark("a", "un"), once = merged(base: [was], mine: [remark("a", "deux")], theirs: [remark("a", "trois")])
        #expect(once.map(\.text) == ["deux", "trois"])
        let twice = merged(base: [was], mine: [remark("a", "quatre")], theirs: once)
        #expect(Set(twice.map(\.text)) == ["quatre", "deux", "trois"] && Set(twice.map(\.id)).count == 3)
    }

    /// Properties, on lists drawn at random from few ids and few texts, so that they meet.
    @Test func nothingWrittenIsLostWhenTwoWindowsMeet() {
        var dice = SystemRandomNumberGenerator()
        func some(_ from: [Remark]) -> [Remark] {
            var out: [Remark] = from.compactMap { r in
                switch Int.random(in: 0..<4, using: &dice) { case 0: return nil; case 1: var x = r; x.text = "t\(Int.random(in: 0..<4, using: &dice))"; return x; default: return r }
            }
            for i in 0..<6 where Int.random(in: 0..<4, using: &dice) == 0 && !out.contains(where: { $0.id == "n\(i)" }) { out.append(remark("n\(i)", "t\(Int.random(in: 0..<4, using: &dice))")) }
            return out
        }
        func holds(_ list: [Remark], _ r: Remark) -> Bool { list.contains { $0.text == r.text && ($0.id == r.id || $0.id == r.id + "b") } }
        for _ in 0..<5_000 {
            let base = some([]), mine = some(base), theirs = some(base), out = merged(base: base, mine: mine, theirs: theirs)
            #expect(Set(out.map(\.id)).count == out.count)
            // Alone, the page has the last word.
            #expect(Set(merged(base: base, mine: mine, theirs: base).map(\.id)) == Set(mine.map(\.id)) && merged(base: base, mine: mine, theirs: base).allSatisfy { mine.contains($0) })
            #expect(merged(base: base, mine: base, theirs: theirs) == theirs)
            // What one side wrote since is there, whatever the other did.
            for r in mine where base.first(where: { $0.id == r.id })?.text != r.text { #expect(holds(out, r)) }
            for r in theirs where base.first(where: { $0.id == r.id })?.text != r.text { #expect(holds(out, r)) }
            // Nothing appears that neither has.
            #expect(out.allSatisfy { r in (mine + theirs).contains { $0.text == r.text } })
            // Sent again, nothing moves.
            #expect(merged(base: mine, mine: mine, theirs: out) == out)
        }
    }
}

/// On the real disk, in a folder of its own.
@Suite final class RemarkFile {
    private let folder = NSTemporaryDirectory() + "bivouac-\(UUID().uuidString)/Bivouac"
    private var path: String { "\(folder)/remarques.json" }
    private var file: OwnFile { OwnFile(folder: folder, patience: 0.2) }
    private func store() -> RemarkStore { RemarkStore(file: file, clock: { NOW }) }
    private func opened(_ plan: String = PLAN) async -> RemarkStore { let s = store(); _ = await s.open(plan, title: "A", version: 5, isAgain: false); return s }
    private func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() }
    private func put(_ text: String) throws { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true); try Data(text.utf8).write(to: URL(filePath: path)) }
    private func book() throws -> Book { guard case .book(let b) = Book.read(try Data(contentsOf: URL(filePath: path))) else { throw FileError.unreadable }; return b }
    init() throws { try FileManager.default.createDirectory(atPath: (folder as NSString).deletingLastPathComponent, withIntermediateDirectories: true) }
    deinit { chmod(folder, 0o700); try? FileManager.default.removeItem(atPath: (folder as NSString).deletingLastPathComponent) }

    @Test func keptForTheOwnerAloneAndReadBack() async throws {
        let old = umask(0); defer { umask(old) }
        #expect(await opened().keep(PLAN, [remark("a")], turn: 7) == Kept(plan: PLAN, turn: 7, isKept: true))
        var s = stat()
        #expect(lstat(path, &s) == 0 && s.st_mode & 0o777 == 0o600 && names() == ["remarques.json"])
        #expect(lstat(folder, &s) == 0 && s.st_mode & 0o777 == 0o700)
        #expect(await store().open(PLAN, title: nil, version: nil, isAgain: false).remarks == [remark("a")])
        // Emptied, its entry goes.
        let again = await opened()
        #expect(await again.keep(PLAN, []).isKept)
        #expect(try book().plans.isEmpty)
    }

    @Test func onlyAPlanOpenedHereIsWrittenAbout() async {
        #expect(await opened().keep(".claude/plans/b.md", [remark("a")]).isKept == false)
        #expect(await opened().keep(PLAN, nil).isKept == false)
        #expect(names() == [])
    }

    @Test func aDamagedOrNewerFileIsSetAsideAndSaid() async throws {
        for text in ["{ pas du json", #"{"version":2,"plans":{"x":{"texte":"plus tard"}}}"#] {
            try put(text)
            let s = store(), page = await s.open(PLAN, title: "A", version: 5, isAgain: false)
            #expect(page.remarks == [] && page.why != nil)
            // Reading, and noting what was read, leave it as it is.
            await s.note(seen: (PLAN, 5))
            #expect(try String(contentsOfFile: path, encoding: .utf8) == text && names() == ["remarques.json"])
            #expect(await s.keep(PLAN, []).isKept)
            #expect(names() == ["remarques.json"])
            let kept = await s.keep(PLAN, [remark("a")]), aside = try #require(names().first { $0 != "remarques.json" })
            #expect(kept.isKept && kept.why?.contains(aside) == true)
            #expect(try String(contentsOfFile: "\(folder)/\(aside)", encoding: .utf8) == text)
            #expect(try book().plans[PLAN]?.remarks == [remark("a")])
            // Two in the same second: neither takes the place of the other.
            try put(text)
            #expect(await opened().keep(PLAN, [remark("b")]).isKept)
            #expect(names().count == 3)
            for n in names() { try FileManager.default.removeItem(atPath: "\(folder)/\(n)") }
        }
    }

    @Test func aFailedWriteIsSaidAndNothingIsLost() async throws {
        let s = await opened()
        #expect(await s.keep(PLAN, [remark("a")]).isKept)
        chmod(folder, 0o500)
        let kept = await s.keep(PLAN, [remark("a", "autre"), remark("b")])
        #expect(!kept.isKept && kept.why?.contains("Pas gardé") == true)
        #expect(await s.hasUnsent)
        #expect(try book().plans[PLAN]?.remarks == [remark("a")])
        // The page is opened again: it finds what the disk refused.
        let page = await s.open(PLAN, title: "A", version: 5, isAgain: false)
        #expect(page.remarks == [remark("a", "autre"), remark("b")] && page.why != nil)
        chmod(folder, 0o700)
        #expect(await s.keep(PLAN, page.remarks).isKept)
        #expect(await !s.hasUnsent)
        #expect(try book().plans[PLAN]?.remarks == [remark("a", "autre"), remark("b")])
    }

    @Test func aLinkIsNotFollowedAndAFolderIsNotReplaced() async throws {
        let outside = (folder as NSString).deletingLastPathComponent + "/ailleurs.json"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: URL(filePath: outside))
        #expect(symlink(outside, path) == 0)
        #expect(await opened().keep(PLAN, [remark("a")]).isKept == false)
        #expect(try String(contentsOfFile: outside, encoding: .utf8) == "{}")
        unlink(path)
        mkdir(path, 0o700)
        #expect(await opened().keep(PLAN, [remark("a")]).isKept == false)
        var s = stat()
        #expect(lstat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR)
    }

    @Test func aLockHeldElsewhereIsNotWaitedForForEver() async throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let fd = open(folder, O_RDONLY)
        #expect(flock(fd, LOCK_EX) == 0)
        #expect(await opened().keep(PLAN, [remark("a")]).isKept == false)
        close(fd)
        #expect(await opened().keep(PLAN, [remark("a")]).isKept)
    }

    @Test func twoWindowsKeepEachOthersRemarks() async throws {
        let one = await opened(), two = await opened()
        await withTaskGroup(of: Void.self) { g in
            for (s, name) in [(one, "u"), (two, "d")] { g.addTask { for i in 1...40 { #expect(await s.keep(PLAN, (1...i).map { remark("\(name)\($0)") }).isKept) } } }
        }
        #expect(try book().plans[PLAN]?.remarks.count == 80)
        // The page that shows a new version keeps its own list: what the other added is no removal.
        _ = await one.open(PLAN, title: "A", version: 6, isAgain: true)
        #expect(await one.keep(PLAN, []).isKept)
        #expect(Set(try book().plans[PLAN]!.remarks.map(\.id)) == Set((1...40).map { "d\($0)" }))
    }

    @Test func whatTheOtherWindowAddsOutlivesARefusedWriting() async throws {
        let one = await opened(), two = await opened()
        #expect(await one.keep(PLAN, [remark("a"), remark("b")]).isKept)
        let fd = open(folder, O_RDONLY)
        #expect(flock(fd, LOCK_EX) == 0)
        // Refused: one more, one changed, one taken back.
        #expect(await one.keep(PLAN, [remark("a", "autre"), remark("c")]).isKept == false)
        close(fd)
        #expect(await two.keep(PLAN, [remark("d")]).isKept)
        // The plan is opened again: all that is on the disk, and all that was refused.
        let page = await one.open(PLAN, title: "A", version: 5, isAgain: false)
        #expect(Set(page.remarks!.map(\.text)) == ["autre", "une remarque"] && Set(page.remarks!.map(\.id)) == ["a", "c", "d"])
        // Opened twice, nothing written between: the same.
        #expect(await one.open(PLAN, title: "A", version: 5, isAgain: false).remarks == page.remarks)
        #expect(await one.keep(PLAN, page.remarks! + [remark("e")]).isKept)
        #expect(Set(try book().plans[PLAN]!.remarks.map(\.id)) == ["a", "c", "d", "e"])
        // The page never saw this one: its next writing leaves it.
        #expect(await two.keep(PLAN, [remark("d"), remark("f")]).isKept)
        #expect(await one.keep(PLAN, page.remarks!).isKept)
        #expect(Set(try book().plans[PLAN]!.remarks.map(\.id)) == ["a", "c", "d", "f"])
    }

    /// Properties: two windows that open, write, take back, are refused and open again. A remark goes only when a window that showed it took it back.
    @Test func noWindowTakesBackWhatItsOwnerDidNot() async throws {
        var dice = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            try? FileManager.default.removeItem(atPath: path)
            let stores = [await opened(), await opened()]
            var pages: [[Remark]] = [[], []], isDirty = [false, false], alive: Set<String> = [], n = 0
            for _ in 0..<14 {
                let w = Int.random(in: 0..<2, using: &dice)
                switch Int.random(in: 0..<4, using: &dice) {
                case 0: pages[w] = await stores[w].open(PLAN, title: "A", version: 5, isAgain: false).remarks!
                case 1 where !pages[w].isEmpty: alive.remove(pages[w].remove(at: Int.random(in: 0..<pages[w].count, using: &dice)).id)
                default: n += 1; pages[w].append(remark("n\(n)")); alive.insert("n\(n)")
                }
                let isRefused = Int.random(in: 0..<3, using: &dice) == 0
                if isRefused { chmod(folder, 0o500) }
                isDirty[w] = await !stores[w].keep(PLAN, pages[w]).isKept
                chmod(folder, 0o700)
            }
            for w in 0..<2 where isDirty[w] { #expect(await stores[w].keep(PLAN, pages[w]).isKept) }
            #expect(Set((try? book())?.plans[PLAN]?.remarks.map(\.id) ?? []) == alive)
        }
    }

    @Test func tooManyByTwoWindowsAreStillKept() async throws {
        let one = await opened(), two = await opened()
        #expect(await one.keep(PLAN, (0..<150).map { remark("a\($0)") }).isKept)
        #expect(await two.keep(PLAN, (0..<150).map { remark("b\($0)") }).isKept)
        var page = await one.open(PLAN, title: "A", version: 5, isAgain: false).remarks!
        #expect(page.count == 300)
        page[0].text = "autre"
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(page))
        #expect(await one.keep(PLAN, Remark.all(sent)).isKept)
        #expect(try book().plans[PLAN]?.remarks.first?.text == "autre")
        // Not one more, and the window does not close on it in silence.
        #expect(await one.keep(PLAN, page + [remark("c")]).isKept == false)
        #expect(await one.hasUnsent)
        #expect(await one.keep(PLAN, Array(page.dropLast(150))).isKept)
        #expect(await !one.hasUnsent)
    }

    @Test func whatWasRefusedIsStillThereWhenTheFileCannotBeRead() async throws {
        let s = await opened()
        #expect(await s.keep(PLAN, [remark("a"), remark("b")]).isKept)
        let data = try Data(contentsOf: URL(filePath: path))
        chmod(folder, 0o500)
        #expect(await s.keep(PLAN, [remark("a"), remark("c")]).isKept == false)
        chmod(folder, 0o700)
        try put("abîmé")
        #expect(await s.open(PLAN, title: "A", version: 5, isAgain: false).remarks?.map(\.id) == ["a", "c"])
        try data.write(to: URL(filePath: path))
        #expect(await s.open(PLAN, title: "A", version: 5, isAgain: false).remarks?.map(\.id) == ["a", "c"])
        #expect(await s.keep(PLAN, [remark("a"), remark("c")]).isKept)
        #expect(try book().plans[PLAN]?.remarks.map(\.id) == ["a", "c"])
    }

    @Test func aListNotUnderstoodIsNotForgotten() async {
        let s = await opened()
        #expect(await s.keep(PLAN, nil).isKept == false)
        #expect(await s.hasUnsent)
        #expect(await s.keep(PLAN, [remark("a")]).isKept)
        #expect(await !s.hasUnsent)
    }

    @Test func aFolderThatIsALinkIsNotWrittenInto() async throws {
        let outside = (folder as NSString).deletingLastPathComponent + "/ailleurs"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        #expect(symlink(outside, folder) == 0)
        let kept = await opened().keep(PLAN, [remark("a")])
        #expect(!kept.isKept && kept.why != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside) == [])
        try Data(#"{"version":1,"plans":{}}"#.utf8).write(to: URL(filePath: outside + "/remarques.json"))
        #expect(await store().open(PLAN, title: "A", version: 5, isAgain: false).why != nil)
    }

    @Test func whatACutWritingLeavesIsInNobodysWay() async throws {
        #expect(await opened().keep(PLAN, [remark("a")]).isKept)
        let beside = folder + "/.remarques.json.tmp", outside = (folder as NSString).deletingLastPathComponent + "/ailleurs"
        try Data("{ coup".utf8).write(to: URL(filePath: beside))
        #expect(await store().open(PLAN, title: nil, version: nil, isAgain: false).remarks == [remark("a")])
        #expect(await opened().keep(PLAN, [remark("a"), remark("b")]).isKept)
        #expect(names() == ["remarques.json"])
        // A link there that cannot be taken away is not written through.
        try Data("à garder".utf8).write(to: URL(filePath: outside))
        #expect(symlink(outside, beside) == 0 && lchflags(beside, UInt32(UF_IMMUTABLE)) == 0)
        let kept = await opened().keep(PLAN, [remark("c")])
        #expect(lchflags(beside, 0) == 0 && !kept.isKept)
        #expect(try String(contentsOfFile: outside, encoding: .utf8) == "à garder")
        // Nor through a plain file that cannot.
        unlink(beside)
        try Data("x".utf8).write(to: URL(filePath: beside))
        #expect(lchflags(beside, UInt32(UF_APPEND)) == 0)
        #expect(await opened().keep(PLAN, [remark("c")]).isKept == false)
        #expect(lchflags(beside, 0) == 0)
        #expect(try book().plans[PLAN]?.remarks.map(\.id) == ["a", "b"])
    }

    @Test func whatCannotBeSetAsideIsNotWrittenOver() async throws {
        try put("abîmé")
        let s = await opened()
        #expect(await s.keep(PLAN, [remark("a")]).isKept)
        let first = try #require(names().first { $0 != "remarques.json" }).dropLast(5)
        for n in 2...100 { try Data("pris".utf8).write(to: URL(filePath: "\(folder)/\(first)-\(n).json")) }
        try put("abîmé encore")
        let kept = await opened().keep(PLAN, [remark("b")])
        #expect(!kept.isKept && kept.why?.contains("Pas gardé") == true)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "abîmé encore" && names().count == 101)
    }

    @Test func aChangeOfAnotherWindowIsSeenAtOnce() async throws {
        let one = await opened(), two = await opened()
        for i in 0..<20 {
            #expect(await one.keep(PLAN, [remark("a", "t\(i)")]).isKept)
            #expect(await two.open(PLAN, title: "A", version: 5, isAgain: false).remarks == [remark("a", "t\(i)")])
            #expect(await one.open(PLAN, title: "A", version: 5, isAgain: false).remarks == [remark("a", "t\(i)")])
        }
    }

    @Test func aFileThatWouldBeTooLargeIsNotWritten() async throws {
        let s = await opened(), big = String(repeating: "é", count: REMARK_QUOTE_MAX)
        var n = 0
        while n < 6 { n += 1; _ = await s.open(".claude/plans/\(n).md", title: "A", version: 5, isAgain: false); if await !s.keep(".claude/plans/\(n).md", (0..<REMARKS_MAX).map { remark("a\($0)", quote: big) }).isKept { break } }
        #expect(n == 2 && names() == ["remarques.json"])
        #expect(try book().plans.count == 1)
    }

    @Test func onlyAVersionThatWasShownIsRead() async throws {
        let s = await opened()
        await s.note(seen: (PLAN, 6)); await s.note(seen: (".claude/plans/b.md", 5))
        #expect(names() == [])
        await s.note(seen: (PLAN, 5))
        #expect(try book().plans == [PLAN: .init(title: "A", seenAt: 5)])
        // A date goes with its plan, a remark stays.
        let other = store()
        _ = await other.open(".claude/plans/b.md", title: "B", version: 1, isAgain: false)
        #expect(await other.keep(".claude/plans/b.md", [remark("a")]).isKept)
        await other.note(traces: [".claude/plans/c.md": Trace(at: 1)], here: [".claude/plans/c.md"])
        #expect(try book().plans.keys.sorted() == [".claude/plans/b.md", ".claude/plans/c.md"])
    }
}
