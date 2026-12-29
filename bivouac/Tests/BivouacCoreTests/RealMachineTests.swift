import Foundation
import Testing
@testable import BivouacCore

/// BIVOUAC_REAL=1 swift test --filter RealMachine: reads this Mac, prints counts, states and costs, never a text.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BIVOUAC_REAL"] == "1"), .serialized)
struct RealMachine {
    private func processor(_ who: Int32) -> Double {
        var u = rusage()
        getrusage(who, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
    }
    private func cost<T>(_ name: String, _ work: () async -> T) async -> T {
        let (own, child, start) = (processor(RUSAGE_SELF), processor(RUSAGE_CHILDREN), Date())
        let out = await work()
        print(String(format: "%@: %.0f ms, processor %.1f ms here, %.1f ms in claude", name, Date().timeIntervalSince(start) * 1000, processor(RUSAGE_SELF) - own, processor(RUSAGE_CHILDREN) - child))
        return out
    }
    private func count(_ words: [String]) -> String { Dictionary(words.map { ($0, 1) }, uniquingKeysWith: +).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") }

    /// Project names and folders only, never a task's text.
    @Test func whereSessionsWouldStart() async throws {
        let reader = SessionsReader(), tasks = try #require(await cost("full") { await reader.full() }.tasks)
        for t in tasks where !t.isDone { print("project \(t.project ?? "none") -> \(await reader.start(t.id).folderName), \(t.links.count) links") }
        let finder = LinkFinder(home: NSHomeDirectory(), projects: NSHomeDirectory() + "/Dev", files: Disk())
        _ = await cost("links of all") { tasks.map { finder.links(in: $0.text, folder: nil).count } }
    }

    /// Counts only. The remarks go to a folder of the test.
    @Test func plansAndTheirSessions() async throws {
        let folder = NSTemporaryDirectory() + "bivouac-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let plans = PlansReader(documents: DocumentsReader(), store: RemarkStore(file: OwnFile(folder: folder)))
        let first = try #require(await cost("plans, first") { await plans.view() }.rows)
        await plans.want()
        _ = await cost("their sessions, first") { await plans.trace() }
        let view = await cost("plans, second") { await plans.view() }
        print("plans \(first.count), with a session \(view.rows?.filter { $0.session != nil }.count ?? -1), with a name \(view.rows?.filter { $0.session?.name != nil }.count ?? -1), with a project \(view.rows?.filter { $0.project != nil }.count ?? -1)")
        let tracer = PlanTracer(home: NSHomeDirectory(), files: Disk()), files = try #require(await DocumentsReader().plans()).files.filter { epochNow() - $0.modifiedMs < PLANS_MS }
        let all = await cost("sessions of all") { await tracer.trace(files.map { .init(id: $0.id, createdMs: $0.createdMs, modifiedMs: $0.modifiedMs) }, projects: "Dev") }
        print("of the last 14 days \(files.count), traced \(all.values.filter { $0.session != nil }.count), with a project \(all.values.filter { $0.project != nil }.count)")
        _ = await cost("sessions of all, again") { await tracer.trace(files.map { .init(id: $0.id, createdMs: $0.createdMs, modifiedMs: $0.modifiedMs) }, projects: "Dev") }
    }

    @Test func comparedWithClaudeAgents() async throws {
        let reader = SessionsReader()
        guard case .ended(0, let raw) = await Processes().run(NSHomeDirectory() + "/.local/bin/claude", ["agents", "--json", "--all"], timeout: 20) else { Issue.record("claude did not answer"); return }
        let rows = try #require((try JSONSerialization.jsonObject(with: raw)) as? [[String: Any]])
        let light = await cost("light, first") { await reader.light() }
        for i in 2...4 { _ = await cost("light, \(i)") { await reader.light() } }
        let sessions = try #require(light.sessions)
        print("claude agents: \(rows.count) (\(count(rows.map { "\($0["kind"] ?? "-")/\($0["status"] ?? "-")/\($0["state"] ?? "-")" })))")
        print("here: \(sessions.count) (\(count(sessions.map(\.state.rawValue)))), dated \(sessions.filter { $0.sinceMs != nil }.count), icon \(light.overall(now: epochNow()).rawValue)")
        let shown = Set(sessions.map(\.id))
        // Whatever is hidden is over and has no process.
        for r in rows where !shown.contains(r["sessionId"] as? String ?? "") { #expect(r["pid"] == nil && r["state"] as? String == "done") }
        // Nothing runs here that claude does not list: no false unknown.
        #expect(shown.isSubset(of: rows.compactMap { $0["sessionId"] as? String }))

        let first = await cost("full, first") { await reader.full() }
        let next = await cost("full, second") { await reader.full() }
        _ = await cost("full, third") { await reader.full() }
        let crews = next.sessions?.map { $0.crew.map { "\($0.filter { !$0.isDone }.count)+\($0.filter(\.isDone).count)" } ?? "unknown" } ?? []
        print("agents running+done: \(crews), asks \(next.sessions?.filter { $0.ask != nil }.count ?? -1), end with a question \(next.sessions?.filter { $0.endsWithQuestion == true }.count ?? -1)")
        print("limits five \(next.limits?.five != nil) week \(next.limits?.week != nil) old \(next.limits?.isOld ?? true), tasks \(next.tasks?.count ?? -1), unreadable \(next.unreadableTasks), sheets \(next.portrait?.sheets?.count ?? -1)")
        #expect(first.sessions != nil && next.portrait?.text != nil && next.portrait?.sheets != nil)
        for s in sessions {
            switch await reader.target(for: s.id) {
            case .terminal(let tty): print("target: terminal \(tty)")
            case .attach: print("target: attach")
            case .none(let why): print("target: none, \(why)")
            }
        }
    }
}

private extension Start {
    var folderName: String { if case .session(_, let folder) = self { folder.replacingOccurrences(of: NSHomeDirectory(), with: "~") } else { "asked" } }
}
