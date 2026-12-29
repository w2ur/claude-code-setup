// The owner's remarks on plans: what a remark is, the book that holds them, and what keeps it on disk. Private text: never in a log, a commit, a test.
import Foundation

/// A field longer than this is refused by the page before it is written, and here whatever the page says. The same numbers stand in scene/passages.js.
let REMARK_TEXT_MAX = 4_000, REMARK_QUOTE_MAX = 20_000, REMARKS_MAX = 200
private let AROUND_MAX = 100, SENT_MAX = 10_000, BOOK_MAX = 16_000_000

extension Remark {
    /// What the page sends for one plan. One not understood: none is kept, and it is said. How many is `RemarkStore.keep`'s to judge: two windows may have written more than one can.
    public static func all(_ any: Any?) -> [Remark]? {
        guard let list = any as? [Any], list.count <= SENT_MAX else { return nil }
        var ids: Set<String> = [], out: [Remark] = []
        for item in list {
            guard let r = (item as? [String: Any]).flatMap(Remark.init), ids.insert(r.id).inserted else { return nil }
            out.append(r)
        }
        return out
    }

    private init?(_ o: [String: Any]) {
        func text(_ key: String, _ max: Int, isEmpty: Bool = false) -> String? { (o[key] as? String).flatMap { $0.utf16.count <= max && (isEmpty || $0.contains { !$0.isWhitespace }) ? $0 : nil } }
        func date(_ key: String) -> Double?? { o[key] == nil || o[key] is NSNull ? .some(nil) : number(o[key]).map { .some($0) } }
        guard let id = o["id"] as? String, id.wholeMatch(of: /[a-z0-9]{1,40}/) != nil, let quote = text("quote", REMARK_QUOTE_MAX), let text = text("text", REMARK_TEXT_MAX),
              let before = text2(o["before"]), let after = text2(o["after"]), let of = number(o["of"]), let place = number(o["place"]).flatMap({ Int(exactly: $0) }), place >= 0, let copiedAt = date("copiedAt"), let batch = date("batch"),
              let twin = o["hasTwin"] as? NSNumber, CFGetTypeID(twin) == CFBooleanGetTypeID() else { return nil }
        self.init(id: id, quote: quote, before: before, after: after, hasTwin: twin.boolValue, of: of, place: place, text: text, copiedAt: copiedAt, batch: batch)
    }
}
private func text2(_ any: Any?) -> String? { (any as? String).flatMap { $0.utf16.count <= AROUND_MAX ? $0 : nil } }

/// The file, as it is written.
struct Book: Codable, Equatable {
    static let VERSION = 1
    struct Entry: Codable, Equatable {
        var title: String?
        /// The date of the version last read. nil: never read here.
        var seenAt: Double?
        var trace: Trace?
        var remarks: [Remark] = []
    }
    var version = Book.VERSION
    /// By plan: its path from the home folder.
    var plans: [String: Entry] = [:]

    enum Why: Equatable { case damaged, newer }
    enum Reading: Equatable { case book(Book), no(Why) }

    /// Whole or not at all: a remark not understood would otherwise go at the next writing.
    static func read(_ data: Data) -> Reading {
        struct Head: Decodable { var version: Int }
        guard let head = try? JSONDecoder().decode(Head.self, from: data) else { return .no(.damaged) }
        if head.version > VERSION { return .no(.newer) }
        return head.version == VERSION ? (try? JSONDecoder().decode(Book.self, from: data)).map(Reading.book) ?? .no(.damaged) : .no(.damaged)
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return try encoder.encode(self)
    }

    /// An entry without a remark is only a date: it goes with its plan. One with remarks stays, whatever became of the plan.
    mutating func forget(allBut here: Set<String>) { plans = plans.filter { !$0.value.remarks.isEmpty || here.contains($0.key) } }
}

/// What the page holds, put into what the file holds. `base`: what the page was given. What another window added, changed or kept is not lost:
/// changed on both sides, both are kept.
func merged(base: [Remark], mine: [Remark], theirs: [Remark]) -> [Remark] {
    func byId(_ list: [Remark]) -> [String: Remark] { Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    let was = byId(base), own = byId(mine), other = byId(theirs)
    var out: [Remark] = []
    for t in theirs {
        guard let m = own[t.id] else {
            // Taken back here. Written again elsewhere meanwhile, it stays.
            if was[t.id].map({ $0.text != t.text }) ?? true { out.append(t) }
            continue
        }
        if m == was[t.id] { out.append(t) } else {
            out.append(m)
            if t.text != m.text, t.text != was[t.id]?.text {
                var twin = t
                repeat { twin.id = String((twin.id + "b").suffix(40)) } while other[twin.id] != nil || own[twin.id] != nil
                out.append(twin)
            }
        }
    }
    // Unknown to the file: new, or taken back elsewhere. In that case only what was written here since stays.
    out += mine.filter { m in other[m.id] == nil && was[m.id].map { $0.text != m.text } ?? true }
    return out
}

/// Keeps the book. On its own thread: a lock held elsewhere must not hold back the window.
public actor RemarkStore {
    private let file: OwnFile, clock: @Sendable () -> Double
    private let queue = DispatchSerialQueue(label: "bivouac.remarks", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    /// Of the plans opened in this window: what the page holds as already kept, and the version it shows. No other plan can be written about.
    private var opened: [String: (base: [Remark], title: String?, versions: Set<Double>)] = [:]
    /// Written by the owner, refused by the disk.
    private var unsent: [String: [Remark]] = [:]
    /// A list not understood: it cannot be shown again, but the window does not go without a word.
    private var refused: Set<String> = []
    private var last: (mark: OwnFile.Mark?, reading: Reading)?

    enum Reading: Equatable { case book(Book), no(String) }

    public init(file: OwnFile = OwnFile(), clock: @escaping @Sendable () -> Double = epochNow) { (self.file, self.clock) = (file, clock) }

    static func words(_ why: Book.Why?) -> String {
        switch why {
        case .newer: "Les remarques gardées viennent d’un Bivouac plus récent : celui-ci ne sait pas les lire."
        case .damaged: "Le fichier des remarques est abîmé : celles déjà gardées ne sont pas montrées."
        case nil: "Les remarques déjà gardées n’ont pas pu être lues."
        }
    }

    func book() -> Reading {
        let mark = file.mark
        if let last, last.mark == mark { return last.reading }
        let reading: Reading = switch try? file.read(max: BOOK_MAX) {
        case .some(.none): .book(Book())
        case .data(let data): switch Book.read(data) { case .book(let b): .book(b); case .no(let why): .no(Self.words(why)) }
        case .tooLarge: .no(Self.words(.damaged))
        case nil: .no(Self.words(nil))
        }
        last = (mark, reading)
        return reading
    }

    /// The page shows this version of the plan. `isAgain`: it already held its remarks, and keeps its own.
    func open(_ plan: String, title: String?, version: Double?, isAgain: Bool) -> (remarks: [Remark]?, why: String?) {
        if isAgain, let was = opened[plan] {
            opened[plan] = (was.base, title ?? was.title, was.versions.union([version].compactMap { $0 }))
            return (nil, nil)
        }
        var kept: [Remark] = [], why: String?
        switch book() { case .book(let b): kept = b.plans[plan]?.remarks ?? []; case .no(let words): why = words }
        let was = opened[plan]?.base ?? []
        // A file that cannot be read now has taken nothing back.
        if why != nil, unsent[plan] != nil { kept = was }
        opened[plan] = (kept, title, Set([version].compactMap { $0 }))
        refused.remove(plan)
        // What was refused, put into what the file holds now, from what the page had then: only what was taken back on that page goes.
        if let mine = unsent[plan] {
            let all = merged(base: was, mine: mine, theirs: kept)
            unsent[plan] = all
            return (all, "Tes dernières remarques ne sont pas encore gardées.")
        }
        return (kept, why)
    }

    /// nil: the page sent something else than remarks.
    public func keep(_ plan: String, _ remarks: [Remark]?, turn: Int = 0) -> Kept {
        guard let was = opened[plan] else { return Kept(plan: plan, turn: turn, isKept: false, why: "Pas gardé : ce plan n’est pas ouvert ici.") }
        guard let remarks else { refused.insert(plan); return Kept(plan: plan, turn: turn, isKept: false, why: "Pas gardé : une remarque est trop longue, ou n’a pas été comprise.") }
        guard remarks.count <= max(REMARKS_MAX, was.base.count) else { unsent[plan] = remarks; return Kept(plan: plan, turn: turn, isKept: false, why: "Pas gardé : ce plan a trop de remarques. Retires-en.") }
        do {
            let aside = try write { book in
                var entry = book.plans[plan] ?? Book.Entry()
                entry.remarks = merged(base: was.base, mine: remarks, theirs: entry.remarks)
                entry.title = was.title ?? entry.title
                book.plans[plan] = entry == Book.Entry(title: entry.title) ? nil : entry
            }
            opened[plan]?.base = remarks
            unsent[plan] = nil
            refused.remove(plan)
            return Kept(plan: plan, turn: turn, isKept: true, why: aside.map { "L’ancien fichier des remarques n’était pas lisible ici. Il est mis de côté, dans le même dossier, sous le nom \($0)." })
        } catch {
            unsent[plan] = remarks
            return Kept(plan: plan, turn: turn, isKept: false, why: error is Full ? "Pas gardé : le fichier des remarques est plein." : "Pas gardé : le fichier des remarques n’a pas pu être écrit.")
        }
    }

    public var hasUnsent: Bool { !unsent.isEmpty || !refused.isEmpty }

    /// Which version was read, and what is known of where plans come from. Of no weight beside the remarks: a book that cannot be read is left as it is.
    func note(seen: (plan: String, version: Double)? = nil, traces: [String: Trace] = [:], here: Set<String>? = nil) {
        if let seen, opened[seen.plan]?.versions.contains(seen.version) != true { return }
        guard seen != nil || !traces.isEmpty else { return }
        _ = try? write(isMinor: true) { [opened] book in
            if let seen {
                book.plans[seen.plan, default: Book.Entry()].seenAt = seen.version
                if let title = opened[seen.plan]?.title { book.plans[seen.plan]?.title = title }
            }
            for (plan, trace) in traces { book.plans[plan, default: Book.Entry()].trace = trace }
            if let here { book.forget(allBut: here.union(opened.keys)) }
        }
    }

    private struct Full: Error {}
    private struct Left: Error {}

    private func write(isMinor: Bool = false, _ change: (inout Book) -> Void) throws -> String? {
        try file.change(max: BOOK_MAX) { found in
            var book = Book(), isOdd = false
            switch found {
            case .none: break
            case .data(let data): if case .book(let b) = Book.read(data) { book = b } else { isOdd = true }
            case .tooLarge: isOdd = true
            }
            if isOdd, isMinor { throw Left() }
            let old = book
            change(&book)
            if book == old { return .leave }
            let data = try book.data()
            if data.count > BOOK_MAX { throw Full() }
            return isOdd ? .setAside(as: "remarques-mises-de-cote-\(Self.stamp(clock()))", then: data) : .write(data)
        }
    }

    private static func stamp(_ ms: Double) -> String {
        let d = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: ms / 1000))
        return String(format: "%04d-%02d-%02d-%02d%02d%02d", d.year!, d.month!, d.day!, d.hour!, d.minute!, d.second!)
    }
}
