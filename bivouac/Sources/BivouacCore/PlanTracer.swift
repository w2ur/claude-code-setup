// Which session wrote a plan, from the transcripts: the calls that wrote this very file and were not refused. One session, or it is not known.
import Foundation

/// Where a plan comes from, as far as its version of `at` tells.
struct Trace: Codable, Equatable, Sendable {
    var at: Double
    /// nil: none found, or several.
    var session: PlanSession?
    var project: String?
}

/// Transcripts looked into: those written since the plan was born, and at least this far before its last version.
private let TRACE_BACK_MS = 21 * 24 * HOUR
private let SPAN = 8_000_000, SPAN_MAX = 64_000_000, NAME_TAIL = 400_000

/// On its own thread, and in no hurry: the first time it goes through a month of transcripts. After that only what was added is read.
actor PlanTracer {
    struct Asked: Sendable { var id: String, createdMs: Double, modifiedMs: Double }

    private let home: String, files: any FileAccess
    private let queue = DispatchSerialQueue(label: "bivouac.tracer", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// One call that wrote a plan. `isDone`: its answer was read, and was no refusal.
    private struct Call { var plan: String, cwd: String?, isDone = false }
    private struct Seen { var inode: UInt64, size: Int, offset: Int, calls: [String: Call] = [:] }
    private var seen: [String: Seen] = [:]
    /// The transcripts were gone through once: the next time is short.
    private(set) var isWarm = false

    init(home: String, files: any FileAccess) { (self.home, self.files) = (home, files) }

    /// Plan → its trace. One missing: a transcript could not be read, so that nothing can be said.
    func trace(_ plans: [Asked], projects: String) -> [String: Trace] {
        guard !plans.isEmpty else { return [:] }
        let since = plans.map { min($0.createdMs, $0.modifiedMs - TRACE_BACK_MS) }.min()!
        guard let transcripts = transcripts(since: since) else { return [:] }
        for t in transcripts { guard (try? read(t.path)) != nil else { return [:] } }
        isWarm = true
        var out: [String: Trace] = [:]
        for p in plans {
            var done: [String: String?] = [:], open: Set<String> = []
            for t in transcripts {
                for call in (seen[t.path]?.calls ?? [:]).values where call.plan == p.id {
                    if call.isDone { done[t.session] = .some(call.cwd) } else { open.insert(t.session) }
                }
            }
            // A draft says it in its folder's name.
            if let id = draftSession(p.id), done[id] == nil { done[id] = .some(nil) }
            var trace = Trace(at: p.modifiedMs)
            if done.count == 1, let (id, cwd) = done.first, open.isSubset(of: [id]) {
                let path = transcripts.first { $0.session == id }?.path
                trace.session = PlanSession(id: id, name: path.flatMap(name))
                trace.project = (cwd ?? path.flatMap(firstFolder)).flatMap { project(of: $0, projects) }
            }
            out[p.id] = trace
        }
        return out
    }

    private func transcripts(since: Double) -> [(session: String, path: String)]? {
        let root = "\(home)/.claude/projects"
        let projects: [FileEntry]
        do { projects = try files.list(root) } catch FileError.missing { return [] } catch { return nil }
        var out: [(String, String)] = []
        for p in projects where p.isDirectory {
            guard let entries = try? files.list("\(root)/\(p.name)") else { return nil }
            for e in entries where e.name.hasSuffix(".jsonl") && !e.isDirectory && !e.isLink {
                let session = String(e.name.dropLast(6)), path = "\(root)/\(p.name)/\(e.name)"
                guard isSafeName(session) else { continue }
                let info: FileInfo
                do { info = try files.info(path) } catch FileError.missing { continue } catch { return nil }
                if info.modifiedMs >= since { out.append((session, path)) }
            }
        }
        return out.sorted { $0.1 < $1.1 }
    }

    private func read(_ path: String) throws {
        let info: FileInfo
        do { info = try files.info(path) } catch FileError.missing { seen[path] = nil; return }
        var s = seen[path].flatMap { $0.inode == info.inode && info.size >= $0.size ? $0 : nil } ?? Seen(inode: info.inode, size: 0, offset: 0)
        if s.size == info.size { seen[path] = s; return }
        var span = SPAN
        while s.offset < info.size {
            let start = s.offset
            let data = try autoreleasepool { try files.read(path, from: start, upTo: min(span, info.size - start)) }
            guard !data.isEmpty else { break }
            guard let end = data.lastIndex(of: 10) else {
                // The last line is still being written, or one line is longer than all this.
                if start + data.count >= info.size { break }
                guard span < SPAN_MAX else { throw FileError.tooLarge }
                span = min(span * 2, SPAN_MAX)
                continue
            }
            take(data[data.startIndex...end], into: &s.calls)
            s.offset = start + (end - data.startIndex) + 1
            span = SPAN
        }
        s.size = info.size
        seen[path] = s
    }

    /// Most lines are neither a write nor its answer, and some are very long: looked at as bytes before being parsed.
    private func take(_ data: Data, into calls: inout [String: Call]) {
        data.withUnsafeBytes { (all: UnsafeRawBufferPointer) in
            func find(_ word: StaticString, in part: Range<Int>) -> Int? { find(UnsafeRawBufferPointer(start: word.utf8Start, count: word.utf8CodeUnitCount), in: part) }
            func find(_ word: UnsafeRawBufferPointer, in part: Range<Int>) -> Int? {
                guard let base = all.baseAddress, let hit = memmem(base + part.lowerBound, part.count, word.baseAddress!, word.count) else { return nil }
                return hit - UnsafeMutableRawPointer(mutating: base)
            }
            func line(around at: Int) -> Range<Int> {
                var from = at, to = at
                while from > 0, all[from - 1] != 10 { from -= 1 }
                while to < all.count, all[to] != 10 { to += 1 }
                return from..<to
            }
            func object(_ part: Range<Int>) -> [String: Any]? { jsonObject(Data(all[part])) }

            var at = 0
            while at < all.count, let hit = find("/.claude/plans/", in: at..<all.count) {
                let part = line(around: hit)
                at = part.upperBound
                guard find("\"tool_use\"", in: part) != nil, find("\"file_path\"", in: part) != nil, let d = object(part), string(d["type"]) == "assistant" else { continue }
                for b in (d["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] where string(b["type"]) == "tool_use" {
                    guard ["Write", "Edit", "MultiEdit"].contains(string(b["name"]) ?? ""), let id = string(b["id"]), isSafeName(id),
                          let file = string((b["input"] as? [String: Any])?["file_path"]), file.hasPrefix(home + "/"), isPlan(String(file.dropFirst(home.count + 1))) else { continue }
                    calls[id] = Call(plan: String(file.dropFirst(home.count + 1)), cwd: string(d["cwd"]))
                }
            }
            for (id, call) in calls where !call.isDone {
                var at = 0
                Array(id.utf8).withUnsafeBytes { word in
                    while at < all.count, let hit = find(word, in: at..<all.count) {
                        let part = line(around: hit)
                        at = part.upperBound
                        guard find("\"tool_result\"", in: part) != nil, let d = object(part), string(d["type"]) == "user" else { continue }
                        for b in (d["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] where string(b["type"]) == "tool_result" && string(b["tool_use_id"]) == id {
                            if isTrue(b["is_error"]) { calls[id] = nil } else { calls[id]?.isDone = true }
                            return
                        }
                    }
                }
            }
        }
    }

    /// The last name it was given, by hand first. nil: none in its last lines.
    private func name(_ path: String) -> String? {
        guard let info = try? files.info(path), let tail = try? files.read(path, from: max(0, info.size - NAME_TAIL), upTo: NAME_TAIL) else { return nil }
        var found: [String: String] = [:]
        for line in tail.split(separator: 10).reversed() where line.count < 4_000 && found["customTitle"] == nil {
            guard line.range(of: Data("-title\"".utf8)) != nil || line.range(of: Data("\"agent-name\"".utf8)) != nil, let d = jsonObject(Data(line)) else { continue }
            for key in ["customTitle", "agentName", "aiTitle"] where found[key] == nil { found[key] = string(string(d[key]).map { String(oneLine($0).prefix(160)) }) }
        }
        return found["customTitle"] ?? found["agentName"] ?? found["aiTitle"]
    }

    private func firstFolder(_ path: String) -> String? {
        (try? files.read(path, from: 0, upTo: TRANSCRIPT_HEAD))?.split(separator: 10).lazy.compactMap { string(jsonObject(Data($0))?["cwd"]) }.first
    }

    /// By its name. A session started in the projects' folder, at home, or among Claude Code's own files says nothing of the project.
    private func project(of folder: String, _ projects: String) -> String? {
        let dev = "\(home)/\(projects)"
        if folder.hasPrefix(dev + "/") { return folder.dropFirst(dev.count + 1).split(separator: "/").first.map { oneLine(String($0)) } }
        guard folder != dev, folder != home, !folder.hasPrefix("\(home)/.claude/"), folder != "\(home)/.claude" else { return nil }
        return string(oneLine(lastPart(folder)))
    }
}

/// « <session>-drafts »: plan mode names its folder after the session.
func draftSession(_ plan: String) -> String? {
    let p = plan.split(separator: "/")
    guard p.count >= 4, p[2].hasSuffix("-drafts") else { return nil }
    let id = String(p[2].dropLast(7))
    return id.wholeMatch(of: /[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/) != nil ? id : nil
}
