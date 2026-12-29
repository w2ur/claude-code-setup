// Reads what the app shows, off the main thread. `light` for the icon: sessions
// only, and the question of those that wait. `full` for the open window or bubble.
import Foundation

/// The sessions alone. `sessions` is nil when they could not be read, and `unknownWhy` says why.
public struct SessionsReading: Sendable, Equatable {
    /// The last time they were read, not the last time it was tried.
    public var readAt: Double?
    public var sessions: [SessionView]?
    public var unknownWhy: String?
    /// As in `SceneState`: a window that opens on this reading must not say « inconnu » for a moment.
    public var absent: [Place]
    public init(readAt: Double?, sessions: [SessionView]?, unknownWhy: String?, absent: [Place] = []) {
        (self.readAt, self.sessions, self.unknownWhy, self.absent) = (readAt, sessions, unknownWhy, absent)
    }
    public func overall(now: Double) -> Overall { BivouacCore.overall(sessions, readAt: readAt, now: now) }
}

/// Where a click goes.
public enum Target: Sendable, Equatable {
    /// The Ghostty terminal whose `tty` is this one, "/dev/ttys004".
    case terminal(tty: String)
    /// `claude attach <id>` in a new tab; the id is validated.
    case attach(id: String)
    /// Nowhere: why, in French.
    case none(String)
}

/// Eight hexadecimal digits, alone or followed by the rest of a full id: `claude attach` also takes a piece of a name.
public func isAttachId(_ id: String) -> Bool { id.wholeMatch(of: /[0-9a-f]{8}(-[0-9a-f-]{27})?/) != nil }

public func epochNow() -> Double { Date().timeIntervalSince1970 * 1000 }

private let NOTE_MAX = 8_000_000

public actor SessionsReader {
    private let home: String, config: String, timeout: Double
    private var chosen: String?, projects = Folders.usual.projects
    private let files: any FileAccess, processes: any ProcessAccess
    private let clock: @Sendable () -> Double
    private let memory: PlaceMemory?
    private var seen: Set<Place>
    /// The places that are not on this Mac and never were, as of the last reading.
    private(set) var absent: [Place] = []
    // File reads block: they get their own thread, not one of the shared pool.
    private let queue = DispatchSerialQueue(label: "bivouac.reader", qos: .utility)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var reading: Task<Fetched, Never>?
    private var rows: [Row]?
    private var readAt: Double?
    private var transcripts: [String: Held] = [:]
    private var finished: [String: (seenAt: Double, agent: AgentView)] = [:]
    private var journals: [String: (size: Int, modifiedMs: Double, ended: Set<String>)] = [:]

    public init(home: String = NSHomeDirectory(), files: any FileAccess = Disk(), processes: any ProcessAccess = Processes(),
                timeout: Double = 20, memory: PlaceMemory? = nil, clock: @escaping @Sendable () -> Double = epochNow) {
        self.home = home
        config = "\(home)/.claude"
        (self.files, self.processes, self.timeout, self.clock) = (files, processes, timeout, clock)
        (self.memory, seen) = (memory, memory?.seen ?? [])
    }

    /// Where a change means a session changed state: worth watching between two reads.
    public nonisolated var watchedFolder: String { "\(config)/sessions" }

    public func use(claude: String?, projects: String) { (chosen, self.projects) = (claude, projects) }

    /// The one it runs, for a session opened from here. nil: not there.
    public func claude() -> String? { claudePath(chosen: chosen, home: home, isExecutable: files.isExecutable) }

    // MARK: places

    private func see(_ places: Set<Place>) {
        guard !places.isSubset(of: seen) else { return }
        seen.formUnion(places)
        memory?.keep(seen)
    }

    /// Before their files are read: what comes in between is shown at the next reading, never said to be lost.
    private func lookAround() {
        let found = [Place.limits, .tasks, .portrait].map { ($0, presence($0, in: config, files: files)) }
        see(Set(found.filter { $0.1 == .present }.map(\.0)))
        absent = found.filter { neverSeen($0.1, seen.contains($0.0)) }.map(\.0)
    }

    // MARK: sessions

    private struct Fetched: Sendable { var found: [Found]?, why: String? }
    private struct Found: Sendable { var row: Row, changedAt: Double?, movedFrom: String? }

    /// Two callers at once share one `claude`.
    private func fetch() async -> Fetched {
        if let reading { return await reading.value }
        let task = Task { await fetchOnce() }
        reading = task
        let result = await task.value
        reading = nil
        return result
    }

    private func fetchOnce() async -> Fetched {
        func unknown(_ why: String) -> Fetched { rows = nil; return Fetched(found: nil, why: why) }
        guard let claude = claude() else { return unknown(chosen == nil ? "claude introuvable" : "la commande claude choisie est introuvable") }
        var all: [Row]
        do {
            all = try await list(claude)
            let silent = try unlisted(all)
            if !silent.isEmpty {
                // One that was starting or ending is settled by a second look.
                try? await Task.sleep(for: .milliseconds(500))
                all = try await list(claude)
                all += try unlisted(all).filter { silent[$0.key] != nil }.map(\.value)
            }
        } catch let failure as Unread { return unknown(failure.why) } catch { return unknown("dossier des sessions illisible") }
        let now = clock()
        let dated = all.map { row in
            let job = row.isBackground ? row.jobId.flatMap { note("jobs", $0, "/state.json") } : nil
            let process = row.pid.flatMap { note("sessions", String($0), ".json") }
            return Found(row: row, changedAt: changedAt(row, process: process, job: job, now: now), movedFrom: string(job?["movedFromSessionId"]))
        }
        let moved = Dictionary(dated.map { ($0.row.sessionId, $0.movedFrom) }, uniquingKeysWith: { a, b in a ?? b })
        let kept = ordered(dated.map { ($0.row, $0.changedAt) }.filter { !isLongOver($0.0, changedAt: $0.1, now: now) })
        rows = kept.map(\.row)
        readAt = now
        return Fetched(found: kept.map { Found(row: $0.row, changedAt: $0.changedAt, movedFrom: moved[$0.row.sessionId] ?? nil) }, why: nil)
    }

    private struct Unread: Error { var why: String }

    private func list(_ claude: String) async throws -> [Row] {
        switch await processes.run(claude, ["agents", "--json", "--all"], timeout: timeout) {
        case .ended(0, let data):
            guard let rows = parseSessions(data) else { throw Unread(why: "réponse inattendue de claude agents") }
            return rows
        case .ended(let code, _): throw Unread(why: "claude agents a échoué (code \(code))")
        case .timedOut: throw Unread(why: "claude agents n'a pas répondu en \(Int(timeout)) s")
        case .tooMuch: throw Unread(why: "réponse trop longue de claude agents")
        case .notStarted: throw Unread(why: "claude ne démarre pas")
        }
    }

    /// `claude agents` drops in silence what it cannot read, and still ends with code 0. What its
    /// folders hold beyond its answer, by file, is unknown: a running process's note, or a job
    /// that is no JSON. Without a folder of notes, nothing vouches for the answer: it throws, unless
    /// there never was one here and claude names no session: none was ever started.
    private func unlisted(_ rows: [Row]) throws -> [String: Row] {
        var out: [String: Row] = [:]
        let pids = Set(rows.compactMap(\.pid))
        let notes: [FileEntry]
        do { notes = try files.list(watchedFolder); see([.sessions]) } catch FileError.missing where rows.isEmpty && !seen.contains(.sessions) { notes = [] }
        for e in notes where e.name.hasSuffix(".json") {
            guard let pid = Int32(e.name.dropLast(5)), !pids.contains(pid), let started = processes.startedAt(pid) else { continue }
            let n = note("sessions", String(pid), ".json"), kind = string(n?["kind"])
            // claude lists these two kinds and hides its own helpers.
            guard kind == nil || kind == "interactive" || kind == "bg" else { continue }
            // Its conversation went on as a job: the terminal is left, claude hides it, the job tells.
            if string(n?["parkedJobId"]) != nil { continue }
            // A process younger than the session was given a dead one's number.
            if let at = number(n?["startedAt"]), started > at + 2_000 { continue }
            out[e.name] = Row(sessionId: string(n?["sessionId"]) ?? String(pid), name: oneLine(string(n?["name"]) ?? "processus \(pid)"), cwd: string(n?["cwd"]) ?? "",
                              isBackground: kind == "bg", jobId: string(n?["jobId"]), pid: pid)
        }
        let jobs = Set((rows + out.values).compactMap(\.jobId)), dir = "\(config)/jobs"
        let entries: [FileEntry]
        do { entries = try files.list(dir) } catch FileError.missing { return out }
        for e in entries where e.isDirectory && !jobs.contains(e.name) {
            do { if jsonObject(try files.whole("\(dir)/\(e.name)/state.json", max: NOTE_MAX)) != nil { continue } } catch FileError.missing { continue } catch {}
            out[e.name] = Row(sessionId: e.name, name: oneLine(e.name), cwd: "", isBackground: true, jobId: e.name)
        }
        return out
    }

    /// Undocumented files: whatever is missing is simply not known.
    private func note(_ folder: String, _ name: String, _ end: String) -> [String: Any]? {
        guard isSafeName(name) else { return nil }
        return (try? files.whole("\(config)/\(folder)/\(name)\(end)", max: NOTE_MAX)).flatMap(jsonObject)
    }

    private func view(_ f: Found, now: Double) -> SessionView {
        var view = SessionView(id: f.row.sessionId, name: f.row.name, folder: f.row.folder, state: f.row.state,
                               sinceMs: f.changedAt.map { max(0, now - $0) }, reason: f.row.reason)
        view.movedFrom = f.movedFrom
        return view
    }

    public func light() async -> SessionsReading {
        let got = await fetch()
        lookAround()
        let now = clock()
        var used = Set<String>()
        let sessions = got.found?.map { f in
            var s = view(f, now: now)
            if f.row.mayAsk { s.ask = heard(f, used: &used).flatMap { ask(f, $0) } }
            return s
        }
        if let found = got.found { forget(found, used) }
        return SessionsReading(readAt: readAt, sessions: sessions, unknownWhy: got.why, absent: absent)
    }

    /// The question in full. A prose question counts only for a session that says no more than that it is blocked.
    private func ask(_ f: Found, _ heard: Heard) -> String? { heard.pending ?? (f.row.waitingFor == nil ? heard.prose.flatMap(questionIn) : nil) }

    private func forget(_ found: [Found], _ used: Set<String>) {
        let here = Set(found.map(\.row.sessionId))
        transcripts = transcripts.filter { used.contains($0.key) || here.contains($0.key) }
    }

    // MARK: the whole scene

    public func full(pitches: [String: Int] = [:]) async -> SceneState {
        let got = await fetch()
        // No suspension below: a task ticked meanwhile is either wholly before or wholly after.
        let now = clock()
        lookAround()
        var sessions = got.found?.map { view($0, now: now) }
        if let found = got.found {
            let crews = crews(of: found, now: now)
            var used = Set<String>()
            for (i, f) in found.enumerated() {
                sessions![i].crew = crews[f.row.sessionId] ?? nil
                guard f.row.mayAsk || f.row.state == .rests, let heard = heard(f, used: &used) else { continue }
                if f.row.mayAsk { sessions![i].ask = ask(f, heard) }
                if f.row.state == .rests { sessions![i].endsWithQuestion = heard.prose.map(BivouacCore.endsWithQuestion) ?? false }
            }
            forget(found, used)
        }
        let limits = (try? files.whole("\(config)/state/session-watch/limits.json")).flatMap { limitsOf($0, now: now) }
        let (tasks, unreadable) = readTasks(now: now)
        return SceneState(readAt: readAt, sessions: sessions, unknownWhy: got.why, limits: limits, tasks: tasks, unreadableTasks: unreadable,
                          portrait: absent.contains(.portrait) ? nil : portraitOf(config, files: files), pitches: pitches, absent: absent)
    }

    /// A session moved to the background starts a new transcript: while it is silent, the earlier one speaks.
    private func heard(_ f: Found, used: inout Set<String>) -> Heard? {
        for id in [f.row.sessionId, f.movedFrom].compactMap({ $0 }) {
            guard isSafeName(id), let path = transcriptPath(id) else { continue }
            used.insert(id)
            transcripts[id] = try? readTranscript(path, held: transcripts[id], files: files)
            // There but unreadable: the earlier transcript would answer for a time that is past.
            guard let heard = transcripts[id]?.heard else { return nil }
            if heard.isRead { return heard }
        }
        return nil
    }

    /// Looked for at each read: when two project folders hold this id, the one written last
    /// speaks. One that cannot be looked at may be that one, and is then read in vain.
    private func transcriptPath(_ id: String) -> String? {
        ((try? files.list("\(config)/projects")) ?? []).filter(\.isDirectory).compactMap { p -> (path: String, at: Double)? in
            let path = "\(config)/projects/\(p.name)/\(id).jsonl"
            do { return (path, try files.info(path).modifiedMs) } catch FileError.missing { return nil } catch { return (path, .infinity) }
        }.max { $0.at < $1.at }?.path
    }

    // MARK: subagents

    /// Entries looked at in one read, all sessions together.
    static let ENTRIES_MAX = 20_000

    /// Session id → its agents, or nil when its folders could not be read through.
    private func crews(of found: [Found], now: Double) -> [String: [AgentView]?] {
        guard let projects = try? files.list("\(config)/projects").filter(\.isDirectory) else { return [:] }
        var budget = Self.ENTRIES_MAX, unread = Set<String>()
        var agents: [AgentFile] = [], ended = Set<String>(), seenJournals = Set<String>()

        func walk(_ dir: String, _ session: String, depth: Int) throws {
            let entries: [FileEntry]
            do { entries = try files.list(dir) } catch FileError.missing { return }
            budget -= entries.count
            if budget < 0 { throw FileError.tooLarge }
            for e in entries {
                let path = "\(dir)/\(e.name)"
                if e.isDirectory {
                    if depth == 0 { throw FileError.tooLarge }
                    try walk(path, session, depth: depth - 1)
                    continue
                }
                let isAgent = e.name.hasPrefix("agent-") && e.name.hasSuffix(".jsonl")
                guard isAgent || e.name == "journal.jsonl" else { continue }
                let info: FileInfo
                do { info = try files.info(path) } catch FileError.missing { continue }
                guard now - info.modifiedMs <= AGENT_SHOWN_MS else { continue }
                if isAgent {
                    agents.append(AgentFile(id: String(e.name.dropFirst(6).dropLast(6)), path: path, sessionId: session, startedAt: info.createdMs, seenAt: info.modifiedMs))
                } else {
                    seenJournals.insert(path)
                    if journals[path]?.size != info.size || journals[path]?.modifiedMs != info.modifiedMs {
                        journals[path] = (info.size, info.modifiedMs, endedOf(try files.whole(path, max: 16_000_000)))
                    }
                    ended.formUnion(journals[path]!.ended)
                }
            }
        }

        // Agents started before a move to the background stay under the old id.
        for id in Set(found.flatMap { [$0.row.sessionId, $0.movedFrom].compactMap { $0 } }) {
            do {
                guard isSafeName(id) else { throw FileError.unreadable }
                for p in projects { try walk("\(config)/projects/\(p.name)/\(id)/subagents", id, depth: 4) }
            } catch { unread.insert(id) }
        }

        let awake = Set(found.filter { $0.row.state != .rests }.flatMap { [$0.row.sessionId, $0.movedFrom] })
        var bySession: [String: [AgentView]] = [:]
        var known: [String: (seenAt: Double, agent: AgentView)] = [:]
        for file in uniqueAgents(agents) {
            var agent: AgentView?
            // A finished agent's note only changes if it is woken up, and then its file moves too.
            if let held = finished[file.path], held.seenAt == file.seenAt {
                agent = held.agent
                agent!.sinceMs = max(0, now - file.seenAt)
            } else {
                agent = agentOf(file, meta: try? files.whole(String(file.path.dropLast(6)) + ".meta.json"), ended: ended, isResting: !awake.contains(file.sessionId), now: now)
            }
            guard let agent else { continue }
            if agent.isDone { known[file.path] = (file.seenAt, agent) }
            bySession[file.sessionId, default: []].append(agent)
        }
        finished = known
        journals = journals.filter { seenJournals.contains($0.key) }

        var out: [String: [AgentView]?] = [:]
        for f in found {
            let ids = Set([f.row.sessionId, f.movedFrom].compactMap { $0 })
            out[f.row.sessionId] = .some(ids.isDisjoint(with: unread) ? ids.flatMap { bySession[$0] ?? [] }.sorted {
                ($0.isDone ? 1 : 0, $0.sinceMs, $0.id) < ($1.isDone ? 1 : 0, $1.sinceMs, $1.id)
            } : nil)
        }
        return out
    }

    // MARK: tasks

    private var tasksDir: String { "\(config)/state/tasks" }

    /// nil: gone, not readable, or never there, which `absent` then says.
    private func readTasks(now: Double) -> (tasks: [TaskView]?, unreadable: Int) {
        let entries: [FileEntry]
        do { entries = try files.list(tasksDir) } catch { return (nil, 0) }
        var tasks: [TaskFile] = [], unreadable = 0
        for e in entries where !e.isDirectory && e.name.hasSuffix(".json") && !e.name.hasPrefix(".") {
            do {
                if let t = taskOf(jsonObject(try files.whole("\(tasksDir)/\(e.name)"))), "\(t.id).json" == e.name { tasks.append(t) } else { unreadable += 1 }
            } catch FileError.missing { continue } catch { unreadable += 1 }
        }
        let finder = LinkFinder(home: home, projects: "\(home)/\(projects)", files: files)
        return (board(tasks, now: now, folder: folder, links: finder.links), unreadable)
    }

    /// Transcript → the folder its session was started in, once it has said it.
    private var startedIn: [String: String] = [:]
    private func startOf(_ transcript: String) -> String? {
        if startedIn[transcript] == nil, let head = try? files.read(transcript, from: 0, upTo: 65_536) {
            // One that has not said it yet is asked again; one that is long without having said it is not.
            startedIn[transcript] = head.split(separator: 10).lazy.compactMap { string(jsonObject(Data($0))?["cwd"]) }.first ?? (head.count == 65_536 ? "" : nil)
        }
        return startedIn[transcript].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The folders of this name where Claude was already started, still there, as the disk writes them. Claude keeps a folder's transcripts under its path, each character
    /// other than a letter or a digit written as a dash: only those that may be this one are opened. All of them: two folders can be written the same, « a-b/c » and « a/b/c ».
    private func knownFolders(_ name: String) -> Set<String> {
        let end = "-" + String(name.utf16.map { u in (48...57).contains(u) || (65...90).contains(u) || (97...122).contains(u) ? Character(UnicodeScalar(UInt8(u))) : "-" }).lowercased()
        var found: Set<String> = []
        for p in (try? files.list("\(config)/projects")) ?? [] where p.isDirectory && p.name.lowercased().hasSuffix(end) {
            let transcripts = ((try? files.list("\(config)/projects/\(p.name)")) ?? []).filter { $0.name.hasSuffix(".jsonl") }
            for t in transcripts {
                guard let path = startOf("\(config)/projects/\(p.name)/\(t.name)"), path.hasPrefix(home + "/"), isNamed(path, name), isFolder(path), let real = files.real(path) else { continue }
                found.insert(real)
            }
        }
        return found
    }

    /// The disk takes « Notes » and « notes » for one.
    private func isNamed(_ path: String, _ name: String) -> Bool { (path as NSString).lastPathComponent.lowercased() == name.lowercased() }

    private func isFolder(_ path: String) -> Bool { (try? files.info(path).isDirectory) == true }

    /// Where a session on this task would start. Its project is only a name: the projects' folder itself, or a folder in it; else the only one of
    /// that name where a session was started, the one that wrote the task or another.
    /// nil: no such folder, or several. It is then said, and the owner chooses: never another folder in its place.
    private func folder(_ t: TaskFile) -> String? {
        let dev = "\(home)/\(projects)"
        guard let project = t.project else { return nil }
        if project == ".claude" { return isFolder(config) ? config : nil }
        guard !project.hasPrefix("."), !project.contains("/") else { return nil }
        if isNamed(dev, project), isFolder(dev) { return dev }
        // Looked for in the list, and not asked for by its path: that would say yes to « BIVOUAC » and start there.
        let near = ((try? files.list(dev)) ?? []).map(\.name).filter { isNamed($0, project) && isFolder("\(dev)/\($0)") }
        if let name = near.first(where: { $0 == project }) ?? (near.count == 1 ? near[0] : nil) { return "\(dev)/\(name)" }
        if near.count > 1 { return nil }
        var known = knownFolders(project)
        if let id = t.session, let cwd = transcriptPath(id).flatMap(startOf), cwd.hasPrefix("/"), isNamed(cwd, project), isFolder(cwd) { known.insert(files.real(cwd) ?? cwd) }
        return known.count == 1 ? known.first : nil
    }

    /// Asked at the click: the task may have been closed since the reading. `chosen`: the folder the owner has just named himself.
    public func start(_ id: String, in chosen: String? = nil) -> Start {
        guard isTaskId(id), let data = try? files.whole("\(tasksDir)/\(id).json"), let task = taskOf(jsonObject(data)), task.id == id else { return .none("cette tâche n'existe plus") }
        guard task.status == "open" else { return .none("cette tâche est déjà fermée") }
        if let chosen, !isFolder(chosen) { return .none("ce dossier n'existe plus") }
        guard let folder = chosen ?? folder(task) else { return .none("le dossier de cette tâche n'est pas connu, choisis-le") }
        return .session(task: id, folder: folder)
    }

    /// The only write: ticks or unticks a task that exists.
    public func setTask(_ id: String, done: Bool) -> TaskChange {
        let now = clock()
        let failed = isTaskId(id) ? change("\(tasksDir)/\(id).json", id: id, done: done, now: now) : "tâche inconnue"
        let (tasks, unreadable) = readTasks(now: now)
        return TaskChange(failed: failed, tasks: tasks, unreadableTasks: unreadable)
    }

    private func change(_ path: String, id: String, done: Bool, now: Double) -> String? {
        for _ in 0..<2 {
            do {
                let old = try files.whole(path)
                switch ticked(old, id: id, done: done, now: now) {
                case .already: return nil
                case .no(let why): return why
                case .write(let new):
                    try files.replace(path, holding: old, with: new)
                    return nil
                }
            } catch FileError.changed { continue } catch FileError.missing { return "cette tâche n'existe plus" } catch { return "tâche non enregistrée" }
        }
        return "tâche modifiée ailleurs au même moment"
    }

    /// The session as its own note says at this moment, without `claude`. nil: not known.
    public func asNow(_ sessionId: String) -> (session: SessionView, readAt: Double)? {
        guard let row = rows?.first(where: { $0.sessionId == sessionId }), let pid = row.pid, let n = note("sessions", String(pid), ".json"),
              string(n["sessionId"]) == sessionId, let status = string(n["status"]), let at = number(n["statusUpdatedAt"]) else { return nil }
        let now = clock()
        return (SessionView(id: sessionId, name: row.name, folder: row.folder, state: stateOf(status: status, state: nil), sinceMs: max(0, now - at)), now)
    }

    // MARK: the way to a terminal

    public func target(for sessionId: String) -> Target {
        guard let rows else { return .none("sessions non lues") }
        guard let row = rows.first(where: { $0.sessionId == sessionId }) else { return .none("cette session n'est plus là") }
        if row.isBackground {
            guard let id = row.jobId, isAttachId(id) else { return .none("identifiant de session inattendu") }
            return .attach(id: id)
        }
        guard let pid = row.pid else { return .none("aucun terminal pour cette session") }
        // The process number may have been given to another session since the reading.
        if let said = string(note("sessions", String(pid), ".json")?["sessionId"]), said != sessionId { return .none("cette session n'est plus là") }
        guard let tty = processes.tty(of: pid) else { return .none("aucun terminal pour cette session") }
        return .terminal(tty: tty)
    }
}
