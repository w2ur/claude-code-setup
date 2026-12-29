// The markdown files of this Mac's work, found on disk: what sessions wrote, the projects' own, the setup. And apart, the memory: its notes.
// Only read. A document is asked for by its path from the home folder, and only one that the last walk found is opened.
import Foundation

public enum DocumentGroup: String, Codable, Sendable, CaseIterable { case sessions, projects = "projets", setup = "reglages", memory = "memoire" }

/// Folders never entered. Hidden ones are not either, below a root.
private let SKIPPED: Set<String> = ["node_modules", "dist", "build", "scratch", "wt", "worktrees", "agent-memory", "out", "vendor"]
/// This many files of the same second are a checkout or a copy, not documents someone just wrote: found by a search, kept out of the recent ones.
private let BULK = 4
/// A walk is good for this long: typing a word does not walk the disk at each letter.
let WALK_KEPT_MS = 20_000.0
let RECENT_MAX = 40, FOUND_MAX = 150, PAGE_MAX = 400_000
private let PLANS_ROOT = ".claude/plans"
private let WALK_MAX = 400_000, HEAD_MAX = 3_000, DEPTH_MAX = 30

struct DocumentFile: Sendable, Equatable {
    /// "Dev/atlas/README.md"
    var id: String, group: DocumentGroup, title: String, place: String, modifiedMs: Double, key: String, nameKey: String
    /// Of a note of the memory only.
    var note: NoteHead?
    /// Its text was not read, or not to the end.
    var isPartial = false
    var createdMs = 0.0
}

/// Without case nor accents, for a search.
func folded(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr")) }

/// The first heading, else the `name:` of its front matter, else the file's name. Never empty: the scene refuses a row without a title.
func titleIn(_ head: String, name: String) -> String {
    var inFront = false, isFirst = true, inCode = false, inComment = false, named: String?
    func plain(_ s: Substring) -> String { String(oneLine(String(s).replacing(/[*_`]|<[^>]*>/, with: "").filter { $0 != "\u{FEFF}" }.replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.1) }).prefix(160)) }
    for line in head.drop(while: { $0 == "\u{FEFF}" }).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        let bare = line.drop { $0 == " " }
        defer { isFirst = false }
        if bare == "---", isFirst || inFront { inFront.toggle(); continue }
        if inFront {
            if named == nil, let m = bare.wholeMatch(of: /name:\s*["']?(.+?)["']?\s*/) { let t = plain(m.1); named = t.isEmpty ? nil : t }
            continue
        }
        if bare.hasPrefix("<!--") { inComment = true }
        if inComment { if bare.contains("-->") { inComment = false }; continue }
        if bare.hasPrefix("```") { inCode.toggle(); continue }
        if !inCode, let m = bare.wholeMatch(of: /#{1,3}\s+(.+?)[\s#]*/) { let t = plain(m.1); if !t.isEmpty { return t } }
    }
    let own = plain(Substring(name.hasSuffix(".md") ? String(name.dropLast(3)) : name))
    return named ?? (own.isEmpty ? "sans titre" : own)
}

/// What the file is part of, and where it lives, in words. nil: not one of these documents.
func placed(_ id: String, _ folders: Folders = .usual) -> (group: DocumentGroup, place: String)? {
    let p = id.split(separator: "/").map(String.init)
    guard p.count >= 2 else { return nil }
    let inside = p.dropFirst(2).dropLast().joined(separator: "/")
    if let root = folders.read.first(where: { $0 != Folders.claude && id.hasPrefix($0 + "/") }) {
        let under = id.dropFirst(root.count + 1).split(separator: "/").map(String.init).dropLast()
        // A project is known by its name. Another folder says its own first.
        let words = root == folders.projects ? Array(under) : [lastPart(root)] + under
        return (.projects, words.isEmpty ? lastPart(root) : words.count == 1 ? words[0] : "\(words[0]), \(words.dropFirst().joined(separator: "/"))")
    }
    guard p[0] == Folders.claude else { return nil }
    guard folders.read.contains(Folders.claude) || p[1] == "projects" else { return nil }
    if p.count == 2 { return (.setup, "réglages") }
    switch p[1] {
    case "plans": return (.sessions, inside.isEmpty ? "plan" : "plan, \(inside)")
    case "state": return (.sessions, inside.isEmpty ? "état" : inside)
    case "projects":
        guard p.count >= 5, p[3] == "memory" else { return nil }
        return (.memory, projectName(p[2], in: folders.projects) ?? "autre dossier")
    default: return (.setup, inside.isEmpty ? p[1] : "\(p[1]), \(inside)")
    }
}

func lastPart(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

/// A project's own pages, as opposed to its data: near its top, or in its docs.
private func isMainPage(_ id: String, _ projects: String) -> Bool {
    guard id.hasPrefix(projects + "/") else { return true }
    let p = id.dropFirst(projects.count + 1).split(separator: "/")
    return p.count <= 2 || p.count <= 4 && (p[1] == "docs" || p[1] == "strategy")
}

func documentsView(_ files: [DocumentFile], words: String, unread: [String], projects: String = Folders.usual.projects) -> DocumentsView {
    let wanted = folded(oneLine(words)).split(separator: " ").map(String.init)
    let sorted = files.sorted { ($1.modifiedMs, $0.id) < ($0.modifiedMs, $1.id) }
    var rows: [DocumentFile], found = 0
    if wanted.isEmpty {
        var perSecond: [Double: Int] = [:]
        for f in files where f.group != .projects { perSecond[(f.modifiedMs / 1000).rounded(.down), default: 0] += 1 }
        // Plans have their own list.
        let shown = sorted.filter { !isPlan($0.id) }.filter { $0.group == .projects ? isMainPage($0.id, projects) : perSecond[($0.modifiedMs / 1000).rounded(.down)]! < BULK }
        rows = DocumentGroup.allCases.flatMap { g in shown.filter { $0.group == g }.prefix(RECENT_MAX) }
        found = rows.count
    } else {
        let hits = sorted.filter { f in wanted.allSatisfy(f.key.contains) }
        found = hits.count
        // A word in the title or the file's name counts before one in its folders.
        rows = Array((hits.filter { f in wanted.allSatisfy(f.nameKey.contains) } + hits.filter { f in !wanted.allSatisfy(f.nameKey.contains) }).prefix(FOUND_MAX))
    }
    return DocumentsView(words: words, rows: rows.map {
        var row = DocumentRow(id: $0.id, title: $0.title, place: $0.place, group: $0.group, modifiedAt: $0.modifiedMs)
        row.isPlan = isPlan($0.id)
        return row
    },
                         found: found, total: files.count, unread: unread)
}

/// On its own thread: a walk of the disk must not hold back the sessions.
public actor DocumentsReader {
    private let home: String, files: any FileAccess
    private var folders = Folders.usual
    private let clock: @Sendable () -> Double
    private let queue = DispatchSerialQueue(label: "bivouac.documents", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    /// The memory is walked apart from the rest: neither waits for the other, and what one misses is not said of the other.
    /// The plans are walked a second time, alone: a few files, looked at every few seconds.
    private enum Part { case documents, memory, plans }
    private struct Walk { var held: [String: DocumentFile] = [:], unread: [String] = [], at: Double? }
    private var walks: [Part: Walk] = [:]
    /// Folder of `.claude/projects` → its name in words, once found.
    private var names: [String: String] = [:]

    public init(home: String = NSHomeDirectory(), files: any FileAccess = Disk(), clock: @escaping @Sendable () -> Double = epochNow) {
        (self.home, self.files, self.clock) = (home, files, clock)
    }

    /// Other folders: nothing found in the old ones is shown any more.
    public func use(_ new: Folders) {
        guard new != folders else { return }
        (folders, walks, names) = (new, [:], [:])
    }

    public func list(_ words: String) -> DocumentsView {
        let w = recent(.documents)
        return documentsView(Array(w.held.values), words: words, unread: w.unread, projects: folders.projects)
    }

    public func memory(_ words: String) -> MemoryView {
        let w = recent(.memory)
        return memoryView(Array(w.held.values), words: words, unread: w.unread)
    }

    /// nil: this folder is not read. `isWhole`: nothing in it was missed.
    func plans() -> (files: [PlanFile], isWhole: Bool)? {
        guard folders.read.contains(Folders.claude) else { return ([], false) }
        let w = walk(.plans)
        if w.held.isEmpty, !w.unread.isEmpty { return nil }
        return (w.held.values.map { PlanFile(id: $0.id, title: $0.title, createdMs: $0.createdMs, modifiedMs: $0.modifiedMs) }, w.unread.isEmpty)
    }

    private func recent(_ part: Part) -> Walk {
        if let w = walks[part], let at = w.at, (0..<WALK_KEPT_MS).contains(clock() - at) { return w }
        return walk(part)
    }

    /// The file and the walk that lists it, or a new walk when the last one does not.
    private func find(_ id: String) -> (file: DocumentFile?, unread: [String]) {
        guard let group = placed(id, folders)?.group else { return (nil, []) }
        let part = group == .memory ? Part.memory : isPlan(id) ? .plans : .documents
        // A plan is read again as it changes: its title and its date are those of now.
        if part != .plans, let file = walks[part]?.held[id] { return (file, []) }
        let w = walk(part)
        return (w.held[id], w.unread)
    }

    /// The file itself, for one the walk found. nil: not one of them, or gone out of the folders by a link.
    public func path(of id: String) -> String? {
        find(id).file == nil ? nil : inside(id)
    }

    /// Its real path, when that is still one of these documents.
    private func inside(_ id: String) -> String? {
        guard let real = files.real("\(home)/\(id)"), let base = files.real(home), real.hasPrefix("\(base)/"),
              real.hasSuffix(".md"), let there = placed(String(real.dropFirst(base.count + 1)), folders),
              // A link from one to the other would show a note among the documents.
              (there.group == .memory) == (placed(id, folders)?.group == .memory) else { return nil }
        return real
    }

    public func page(_ id: String) -> DocumentPage {
        let (file, unread) = find(id)
        guard let file, let path = inside(id) else {
            // Gone only when nothing was missed and nothing answers to this name.
            let isGone = unread.isEmpty && (try? files.info("\(home)/\(id)")) == nil
            return DocumentPage(id: id, why: isGone ? "Ce document n’est plus là." : "Ce document n’est pas dans les dossiers lus.")
        }
        var page = DocumentPage(id: id, title: file.title, place: file.place, modifiedAt: file.modifiedMs)
        guard let data = try? files.read(path, from: 0, upTo: PAGE_MAX + 1) else { page.why = "Ce document n’a pas pu être lu."; return page }
        page.isCut = data.count > PAGE_MAX
        page.text = String(decoding: data.prefix(PAGE_MAX), as: UTF8.self)
        return page
    }

    @discardableResult private func walk(_ part: Part) -> Walk {
        let held = walks[part]?.held ?? [:]
        var found: [String: DocumentFile] = [:], missed: [String] = [], budget = WALK_MAX

        func miss(_ label: String) { if !missed.contains(label) { missed.append(label) } }
        func add(_ id: String, _ name: String, _ label: String, isLink: Bool) {
            // A link is followed only to another of these documents, before a byte of it is read.
            guard let (group, place) = placed(id, folders), part != .plans || isPlan(id) else { return }
            if isLink, inside(id) == nil {
                if part == .memory, name != MEMORY_INDEX, files.real("\(home)/\(id)") != nil { miss(label) }
                return
            }
            let info: FileInfo
            // Gone since its folder was listed, or a link to nowhere: nothing to read. Anything else is said.
            do { info = try files.info("\(home)/\(id)") } catch FileError.missing { return } catch { return miss(label) }
            if group == .memory {
                if name == MEMORY_INDEX { return }
                if let old = held[id], !old.isPartial, old.modifiedMs == info.modifiedMs, old.place == label { found[id] = old; return }
                // Without all its text a note lacks links, and no search finds it: said each time, and a note not read is tried again.
                let text = try? files.read("\(home)/\(id)", from: 0, upTo: PAGE_MAX + 1)
                var file = noteFile(id, name: name, place: label, modifiedMs: info.modifiedMs, text: String(decoding: (text ?? Data()).prefix(PAGE_MAX), as: UTF8.self))
                if text.map({ $0.count > PAGE_MAX }) ?? true { file.isPartial = true; miss(label) }
                found[id] = file
                return
            }
            if let old = held[id], old.modifiedMs == info.modifiedMs { found[id] = old; return }
            let head = (try? files.read("\(home)/\(id)", from: 0, upTo: HEAD_MAX)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let title = titleIn(head, name: name), nameKey = folded("\(title) \(name)")
            found[id] = DocumentFile(id: id, group: group, title: title, place: oneLine(place), modifiedMs: info.modifiedMs, key: folded("\(id) ") + nameKey, nameKey: nameKey, createdMs: info.createdMs)
        }
        // A folder reached by a link is left: it would be read twice, or lead out.
        func enter(_ id: String, _ label: String, depth: Int = DEPTH_MAX, isAlone: Bool = false) {
            if depth == DEPTH_MAX, let real = files.real("\(home)/\(id)"), let base = files.real(home), real.lowercased() != "\(base)/\(id)".lowercased() {
                // The memory of another project, shared by a link: that one is read.
                let parts = real.hasPrefix("\(base)/.claude/projects/") ? real.dropFirst(base.count + 1).split(separator: "/") : []
                return parts.count == 4 && parts[3] == "memory" ? () : miss(label)
            }
            let entries: [FileEntry]
            do { entries = try files.list("\(home)/\(id)") } catch FileError.missing { return } catch { return miss(label) }
            budget -= entries.count
            if budget < 0 { return miss(label) }
            for e in entries where !e.name.hasPrefix(".") {
                if e.isDirectory {
                    if isAlone || part == .documents && SKIPPED.contains(e.name) { continue }
                    if depth > 0 { enter("\(id)/\(e.name)", label, depth: depth - 1) } else { miss(label) }
                }
                else if e.name.hasSuffix(".md") { add("\(id)/\(e.name)", e.name, label, isLink: e.isLink) }
                else if part == .memory, e.isLink, (try? files.info("\(home)/\(id)/\(e.name)"))?.isDirectory == true { miss(label) }
            }
        }
        switch part {
        case .plans: enter(PLANS_ROOT, "plans")
        case .documents:
            if folders.read.contains(Folders.claude) {
                enter(".claude", "réglages", isAlone: true)
                for folder in ["commands", "agents", "skills", "mods"] { enter(".claude/\(folder)", "réglages") }
                for folder in ["plans", "state"] { enter(".claude/\(folder)", "écrits des sessions") }
            }
            for root in folders.read where root != Folders.claude {
                let label = root == folders.projects ? "projets" : lastPart(root)
                // Chosen by hand and gone, or a file now: said, or its documents would seem never to have been.
                if root != Folders.usual.projects, (try? files.info("\(home)/\(root)").isDirectory) != true { miss(label); continue }
                // Renamed by its capitals alone: found by the disk, but none of its pages would open.
                if let real = files.real("\(home)/\(root)"), let base = files.real(home), real != "\(base)/\(root)", real.lowercased() == "\(base)/\(root)".lowercased() { miss(label); continue }
                enter(root, label)
            }
        case .memory:
            do {
                var given: Set<String> = []
                for p in try files.list("\(home)/.claude/projects").sorted(by: { $0.name < $1.name }) where p.isDirectory || p.isLink {
                    // Most projects keep no memory: no need to look for their names. One that cannot be read is said by `enter`.
                    do { _ = try files.info("\(home)/.claude/projects/\(p.name)/memory") } catch FileError.missing { continue } catch {}
                    // Two folders of one name are two projects.
                    let own = name(of: p.name)
                    var label = own, n = 2
                    while !given.insert(label).inserted { (label, n) = ("\(own) (\(n))", n + 1) }
                    enter(".claude/projects/\(p.name)/memory", label)
                }
            } catch FileError.missing {} catch { miss("toute la mémoire") }
        }
        let new = Walk(held: found, unread: missed, at: clock())
        walks[part] = new
        return new
    }

    /// The folder of a project outside `Dev` is told by its transcripts: dashes stand for slashes, spaces and accents alike.
    private func name(of folder: String) -> String {
        if let known = projectName(folder, in: folders.projects) ?? names[folder] { return known }
        let at = "\(home)/.claude/projects/\(folder)"
        let transcripts = ((try? files.list(at)) ?? []).filter { !$0.isDirectory && !$0.isLink && $0.name.hasSuffix(".jsonl") }
            .compactMap { e in (try? files.info("\(at)/\(e.name)")).map { (e.name, $0.modifiedMs) } }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }
        for (file, _) in transcripts.prefix(3) {
            guard let head = try? files.read("\(at)/\(file)", from: 0, upTo: TRANSCRIPT_HEAD), let name = folderName(in: String(decoding: head, as: UTF8.self), encodedAs: folder) else { continue }
            names[folder] = name
            return name
        }
        return "autre dossier"
    }
}
