// The plans sessions write, to be read and commented. A plan is a document, read like the others and never written; the remarks on it are Bivouac's own.
import Foundation

let PLANS_SHOWN = 5, PLANS_MS = 14 * 24 * HOUR
private let PLANS_FOLDER = ".claude/plans/"
/// A trace made just after a plan was written is made again: the transcript may have been late.
private let TRACE_SETTLES_MS = 60_000.0

/// The sheets that review a plan stand beside it under its name. A draft is called « plan-for-review », and is a plan.
public func isPlan(_ id: String) -> Bool { id.hasPrefix(PLANS_FOLDER) && id.hasSuffix(".md") && (!id.hasSuffix("-review.md") || id.hasSuffix("/plan-for-review.md")) }

struct PlanFile: Sendable, Equatable { var id: String, title: String, createdMs: Double, modifiedMs: Double }

/// The last ones written, a few, and not old.
func recentPlans(_ files: [PlanFile], now: Double) -> [PlanFile] {
    Array(files.filter { isPlan($0.id) && now - $0.modifiedMs <= PLANS_MS }.sorted { ($1.modifiedMs, $0.id) < ($0.modifiedMs, $1.id) }.prefix(PLANS_SHOWN))
}

/// What the window asks about plans.
public actor PlansReader {
    private let documents: DocumentsReader, store: RemarkStore, tracer: PlanTracer
    private let clock: @Sendable () -> Double
    private var projects = Folders.usual.projects
    private var traces: [String: (trace: Trace, isSettled: Bool)] = [:], missedAt: Double?
    /// The page's own plan: followed even when it is not in the list.
    private var openPlan: String?, isTracing = false, isWanted = false

    public init(documents: DocumentsReader, store: RemarkStore = RemarkStore(), home: String = NSHomeDirectory(), files: any FileAccess = Disk(), clock: @escaping @Sendable () -> Double = epochNow) {
        (self.documents, self.store, self.clock) = (documents, store, clock)
        tracer = PlanTracer(home: home, files: files)
    }

    public func use(_ folders: Folders) async {
        if folders.projects != projects { (projects, traces) = (folders.projects, [:]) }
        await documents.use(folders)
    }

    public func view() async -> PlansView {
        guard let (files, isWhole) = await documents.plans() else { return PlansView(rows: nil, why: "Le dossier des plans n’a pas pu être lu.") }
        let book = await store.book(), shown = recentPlans(files, now: clock())
        if await tracer.isWarm { await trace(shown + files.filter { $0.id == openPlan }, book) }
        var view = PlansView(rows: shown.map { row($0, book) })
        if case .no(let why) = book { view.why = why }
        if files.isEmpty, !isWhole { view.why = "Les plans ne sont pas parmi les dossiers lus." }
        if await store.hasUnsent { view.why = "Des remarques ne sont pas encore gardées : rouvre leur plan." }
        // Said gone only when nothing was missed.
        if isWhole, case .book(let b) = book {
            let here = Set(files.map(\.id))
            view.gone = b.plans.filter { !$0.value.remarks.isEmpty && !here.contains($0.key) }.map { goneRow($0.key, $0.value) }.sorted { ($1.modifiedAt, $0.id) < ($0.modifiedAt, $1.id) }
        }
        if let openPlan { view.open = files.first { $0.id == openPlan }.map { row($0, book) } ?? view.gone.first { $0.id == openPlan } ?? (isWhole ? PlanRow(id: openPlan, title: "", modifiedAt: 0, isGone: true) : nil) }
        return view
    }

    /// The documents are being looked at. Before that no transcript is read: the list alone tells what is to be read.
    public func want() { isWanted = true }

    /// Looks for the sessions of the plans on view that are not known yet. True: there is something new to show.
    public func trace() async -> Bool {
        guard isWanted, let (files, _) = await documents.plans() else { return false }
        return await trace(recentPlans(files, now: clock()) + files.filter { $0.id == openPlan }, await store.book())
    }

    @discardableResult private func trace(_ plans: [PlanFile], _ book: RemarkStore.Reading) async -> Bool {
        let now = clock()
        func isOld(_ p: PlanFile) -> Bool { now - p.modifiedMs > TRACE_SETTLES_MS }
        let wanted = plans.filter { p in
            if let t = traces[p.id], t.trace.at == p.modifiedMs { return !t.isSettled && isOld(p) }
            return kept(p, book) == nil
        }
        if wanted.isEmpty || isTracing || missedAt.map({ now - $0 < TRACE_SETTLES_MS }) == true { return false }
        isTracing = true
        defer { isTracing = false }
        let found = await tracer.trace(wanted.map { .init(id: $0.id, createdMs: $0.createdMs, modifiedMs: $0.modifiedMs) }, projects: projects)
        missedAt = found.isEmpty ? now : nil
        var isNew = false, settled: [String: Trace] = [:]
        for p in wanted {
            guard let t = found[p.id] else { continue }
            if traces[p.id]?.trace != t { isNew = true }
            traces[p.id] = (t, isOld(p))
            if isOld(p) { settled[p.id] = t }
        }
        await store.note(traces: settled)
        return isNew
    }

    private func kept(_ p: PlanFile, _ book: RemarkStore.Reading) -> Trace? {
        guard case .book(let b) = book, let t = b.plans[p.id]?.trace, t.at == p.modifiedMs else { return nil }
        return t
    }

    private func row(_ p: PlanFile, _ book: RemarkStore.Reading) -> PlanRow {
        let trace = traces[p.id].flatMap { $0.trace.at == p.modifiedMs ? $0.trace : nil } ?? kept(p, book)
        var row = PlanRow(id: p.id, title: p.title, project: trace?.project, session: trace?.session, modifiedAt: p.modifiedMs)
        if case .book(let b) = book {
            let entry = b.plans[p.id]
            (row.seenAt, row.remarks, row.copied) = (entry?.seenAt, entry?.remarks.count ?? 0, entry?.remarks.filter { $0.copiedAt != nil }.count ?? 0)
        }
        return row
    }

    private func goneRow(_ id: String, _ entry: Book.Entry) -> PlanRow {
        PlanRow(id: id, title: entry.title ?? titleIn("", name: lastPart(id)), session: entry.trace?.session, modifiedAt: entry.remarks.map(\.of).max() ?? 0, seenAt: entry.seenAt,
                remarks: entry.remarks.count, copied: entry.remarks.filter { $0.copiedAt != nil }.count, isGone: true)
    }

    /// Any document. A plan comes with the owner's remarks, unless the page already holds them.
    public func page(_ id: String, isAgain: Bool = false) async -> DocumentPage {
        guard isPlan(id) else { return await documents.page(id) }
        var page = await documents.page(id)
        let files = await documents.plans(), book = await store.book()
        if page.text != nil, let file = files?.files.first(where: { $0.id == id }) {
            openPlan = id
            var row = row(file, book)
            // The version on the page, whatever became of the file since.
            if let at = page.modifiedAt { row.modifiedAt = at }
            page.plan = row
        } else if !isAgain, files?.isWhole == true, files?.files.contains(where: { $0.id == id }) == false, case .book(let b) = book, let entry = b.plans[id], !entry.remarks.isEmpty {
            openPlan = id
            let gone = goneRow(id, entry)
            (page.plan, page.title, page.modifiedAt, page.why) = (gone, gone.title, gone.modifiedAt, "Ce plan n’est plus là. Tes remarques sont gardées jusqu’à ce que tu les retires.")
        } else { return page }
        let (remarks, why) = await store.open(id, title: page.title, version: page.modifiedAt, isAgain: isAgain)
        (page.remarks, page.remarksWhy) = (remarks, why)
        return page
    }

    public func seen(_ plan: String, version: Double) async {
        let files = await documents.plans()
        await store.note(seen: (plan, version), here: files.flatMap { $0.isWhole ? Set($0.files.map(\.id)) : nil })
    }

    public func keep(_ plan: String, _ remarks: [Remark]?, turn: Int) async -> Kept { await store.keep(plan, remarks, turn: turn) }
    /// Something the owner wrote is not on the disk.
    public func hasUnsent() async -> Bool { await store.hasUnsent }
}
