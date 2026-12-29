// Invented sessions, for `--demo`. No destination here leads to a real terminal.
import Foundation
import BivouacCore

actor DemoSource: SessionSource {
    private let demo: LaunchOptions.Demo
    private var reads = 0
    private var done: Set<String> = []
    private let start = Date()
    private var answered: Set<String> = []
    func pretend(answered request: String) { answered.insert(request) }
    func asNow(_ session: String) -> (session: SessionView, readAt: Double)? { nil }

    init(_ demo: LaunchOptions.Demo) { self.demo = demo }

    func setTask(id: String, done isDone: Bool) { if isDone { done.insert(id) } else { done.remove(id) } }

    /// The second task has no folder.
    func start(_ task: String, in folder: String?) -> Start { .none(task == "t1" ? "ceci est une démonstration" : "aucun dossier pour cette tâche") }

    /// The last session has gone since the reading.
    func target(for session: String) -> Target { sessions.dropLast().contains { $0.id == session } ? .terminal(tty: "/dev/ttys999") : .none("cette session n’est plus là") }

    func read(full: Bool) async -> Reading {
        reads += 1
        if demo == .fige, reads > 1 { try? await Task.sleep(for: .seconds(3600)) }
        if demo == .inconnu { return .unknown("La commande claude n’a pas répondu en 20 secondes.") }
        let sessions = self.sessions
        let overall: Overall = sessions.contains { $0.state == .waits } ? .waits
            : sessions.contains { $0.state == .unknown } ? .unknown
            : sessions.contains { $0.state == .works } ? .works : .calm
        let hour = 3_600_000.0
        let limits = LimitsView(readMsAgo: 40_000, isOld: false,
                                five: LimitView(percent: demo == .plein ? 91 : 38, resetsInMs: 1.1 * hour, landing: demo == .plein ? 100 : 52, fullEarlyMs: demo == .plein ? 0.75 * hour : nil),
                                week: LimitView(percent: 61, resetsInMs: 52 * hour, landing: 84))
        let tasks = [TaskView(id: "t1", text: "Relire la carte des étapes", who: "toi", due: "8 janv. 2027", project: "atlas", dueInDays: 12, addedMsAgo: 9 * 24 * hour, folder: "atlas"),
                     TaskView(id: "t2", text: "Comparer deux services", who: "claude", addedMsAgo: hour)]
            .map { var t = $0; t.isDone = done.contains(t.id); return t }
        let scene = SceneState(readAt: Date().timeIntervalSince1970 * 1000, sessions: sessions, unknownWhy: nil, limits: full ? limits : nil,
                               tasks: full ? tasks : nil, unreadableTasks: 0,
                               portrait: full ? PortraitView(text: "# Camille\n\n## Points clés\n\n- Dessine des cartes à la main.\n- Marche le matin.\n", modifiedAt: 1_797_000_000_000, sheets: [PortraitSheet(date: "2026-12-20", changes: [PortraitChange(kind: .changes, before: "le matin", after: "le soir", source: "invention")], notes: [])]) : nil, pitches: [:])
        return Reading(scene: scene, overall: overall, isFull: full)
    }

    private var sessions: [SessionView] {
        let ran = Date().timeIntervalSince(start) * 1000, minute = 60_000.0
        func s(_ n: Int, _ name: String, _ state: SessionState, _ minutes: Double, reason: String? = nil, ask: String? = nil, crew: [AgentView]? = [], request: RequestView? = nil) -> SessionView {
            if let request, answered.contains(request.id) { return s(n, name, .works, 0, crew: crew) }
            var one = SessionView(id: "demo-\(n)", name: name, folder: "atlas", state: state, sinceMs: ran + minutes * minute, reason: reason, ask: ask, endsWithQuestion: false, crew: crew)
            one.request = request
            return one
        }
        let agent = AgentView(id: "a1", name: "Relecture", model: "sonnet", sinceMs: 3 * minute, isDone: false)
        let rest = [s(1, "Brouillon de l’article", .rests, 42), s(2, "Carte des étapes", .rests, 180)]
        let work = [s(3, "Relire les branches de la nuit", .works, 6, crew: [agent]), s(4, "Mise à jour des dépendances", .works, 2)]
        let wait = [s(5, "Migration des livres", .waits, 4, reason: "attend une réponse", ask: "Je garde les deux colonnes, ou je les réunis en une seule ?",
                      request: RequestView(id: "r5", questions: [AskQuestion(text: "Je garde les deux colonnes, ou je les réunis en une seule ?", options: [AskOption(label: "Les réunir (conseillé)", detail: "Une seule colonne, les anciennes valeurs sont recopiées."), AskOption(label: "Garder les deux", detail: "Rien ne change pour les livres déjà saisis.")])], folder: "/ailleurs/atlas"))]
        switch demo {
        case .calme, .fige: return rest
        case .travaille: return rest + work
        case .attend: return rest + work + wait
        case .inconnu: return []
        case .plein:
            return rest + work + wait + [s(6, "Grille à seuil caché", .waits, 84, reason: "attend une autorisation", request: RequestView(id: "r6", tool: "Bash", fields: [AskField(name: "command", value: "make grilles && ls sorties/")], folder: "/ailleurs/atlas")), s(7, "Un nom de session vraiment très long, comme il en arrive parfois", .works, 11, crew: nil),
                                         s(8, "Comparer deux services", .unknown, 1), s(9, "Index des lettres", .works, 25), s(10, "Tri des images", .rests, 600)]
        }
    }
}

struct DemoDocuments: DocumentSource {
    private static let rows = [
        DocumentRow(id: "Dev/atlas/README.md", title: "Atlas", place: "atlas", group: .projects, modifiedAt: 1_797_000_000_000),
        DocumentRow(id: ".claude/state/cote/releve.md", title: "Relevé de la côte", place: "cote", group: .sessions, modifiedAt: 1_797_050_000_000),
    ]
    func list(_ words: String) -> DocumentsView {
        let rows = Self.rows.filter { words.isEmpty || $0.title.localizedCaseInsensitiveContains(words) }
        return DocumentsView(words: words, rows: rows, found: rows.count, total: 2, unread: [])
    }
    private static let notes = [
        MemoryNote(id: ".claude/projects/-Dev-atlas/memory/project_tides.md", title: "Tides", about: "Les marées de la côte", place: "atlas", kind: .project, modifiedAt: 1_797_000_000_000, links: [".claude/projects/-Dev-atlas/memory/feedback_ink.md"]),
        MemoryNote(id: ".claude/projects/-Dev-atlas/memory/feedback_ink.md", title: "Ink", about: "Quelle encre, et pourquoi", place: "atlas", kind: .feedback, modifiedAt: 1_797_050_000_000, links: []),
    ]
    func memory(_ words: String) -> MemoryView {
        MemoryView(words: words, notes: Self.notes, found: Self.notes.filter { words.isEmpty || $0.title.localizedCaseInsensitiveContains(words) }.map(\.id), unread: [])
    }
    func page(_ id: String) -> DocumentPage {
        if let note = Self.notes.first(where: { $0.id == id }) { return DocumentPage(id: id, title: note.title, place: note.place, modifiedAt: note.modifiedAt, text: "Une note inventée.\n") }
        guard let row = Self.rows.first(where: { $0.id == id }) else { return DocumentPage(id: id, why: "Ce document n’est plus là.") }
        return DocumentPage(id: id, title: row.title, place: row.place, modifiedAt: row.modifiedAt, text: "# \(row.title)\n\nUn document inventé, avec du **gras** et une liste :\n\n- un\n- deux\n")
    }
    func path(of id: String) -> String? { nil }
    func use(_ folders: Folders) {}
}

/// Remarks written in a demo go with it: the owner's file is not touched.
actor DemoPlans: PlanSource {
    private static let id = ".claude/plans/cartes.md", text = "# Plan des cartes\n\nUn plan inventé, à commenter.\n\n## Étapes\n\n1. **Relever.** Trois jours, de la jetée au phare.\n2. **Dessiner.** Une seule épaisseur de trait par idée.\n"
    private let documents = DemoDocuments()
    private var remarks: [Remark] = [], seenAt: Double?
    private var row: PlanRow { PlanRow(id: Self.id, title: "Plan des cartes", project: "atlas", session: PlanSession(id: "demo-2", name: "Carte des étapes"), modifiedAt: 1_797_050_000_000, seenAt: seenAt, remarks: remarks.count, copied: remarks.filter { $0.copiedAt != nil }.count) }
    func view() -> PlansView { PlansView(rows: [row]) }
    func want() {}
    func trace() -> Bool { false }
    func page(_ id: String, isAgain: Bool) -> DocumentPage {
        guard id == Self.id else { return documents.page(id) }
        var page = DocumentPage(id: id, title: row.title, place: "plan", modifiedAt: row.modifiedAt, text: Self.text)
        (page.plan, page.remarks) = (row, isAgain ? nil : remarks)
        return page
    }
    func seen(_ plan: String, version: Double) { seenAt = version }
    func keep(_ plan: String, _ new: [Remark]?, turn: Int) -> Kept { if let new { remarks = new }; return Kept(plan: plan, turn: turn, isKept: new != nil) }
    func hasUnsent() -> Bool { false }
    func use(_ folders: Folders) {}
}
