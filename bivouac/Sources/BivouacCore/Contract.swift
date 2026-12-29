// What the shell sends to the scene, as JSON: `window.bivouac.receive(state)`.
// `nil` always means "could not be read", and the scene draws it as unknown, unless `absent` names its place.
// An empty list means "read, and there is none".
import Foundation

public enum SessionState: String, Codable, Sendable {
    case waits = "attend", works = "travaille", rests = "repos", unknown = "inconnu"
}

/// What the menu-bar icon says. Priority: waits, unknown, works, calm.
public enum Overall: String, Codable, Sendable { case waits, unknown, works, calm }

public struct AgentView: Codable, Sendable, Equatable {
    public var id: String, name: String, model: String, sinceMs: Double, isDone: Bool
    public init(id: String, name: String, model: String, sinceMs: Double, isDone: Bool) {
        (self.id, self.name, self.model, self.sinceMs, self.isDone) = (id, name, model, sinceMs, isDone)
    }
}

public struct SessionView: Codable, Sendable, Equatable, Identifiable {
    /// The session id: stable, the key of its pitch.
    public var id: String
    public var name: String, folder: String
    public var state: SessionState
    /// How long in this state. nil: not known, and never replaced by the session's age.
    public var sinceMs: Double?
    /// What it waits for, for a person: « attend une autorisation ». nil unless it waits.
    public var reason: String?
    /// The question in full, only when it really is one.
    public var ask: String?
    /// At rest, but its last message ends with a question in prose. nil: that message was not read.
    public var endsWithQuestion: Bool?
    /// nil: not read. [] : read, none.
    public var crew: [AgentView]?
    /// What can be answered here. nil: in its terminal only.
    public var request: RequestView?
    /// The id it had before it was moved to the background: what it wrote then is under that one.
    public var movedFrom: String?
    public init(id: String, name: String, folder: String, state: SessionState, sinceMs: Double? = nil, reason: String? = nil,
                ask: String? = nil, endsWithQuestion: Bool? = nil, crew: [AgentView]? = nil) {
        (self.id, self.name, self.folder, self.state, self.sinceMs) = (id, name, folder, state, sinceMs)
        (self.reason, self.ask, self.endsWithQuestion, self.crew) = (reason, ask, endsWithQuestion, crew)
    }
}

public struct LimitView: Codable, Sendable, Equatable {
    public var percent: Double
    public var resetsInMs: Double?
    /// Where this window ends at the known pace, 0...100, projected from the reading. nil: pace unknown.
    public var landing: Double?
    /// How long before the reset it fills. nil: it does not, or the pace is unknown.
    public var fullEarlyMs: Double?
    public init(percent: Double, resetsInMs: Double? = nil, landing: Double? = nil, fullEarlyMs: Double? = nil) {
        (self.percent, self.resetsInMs, self.landing, self.fullEarlyMs) = (percent, resetsInMs, landing, fullEarlyMs)
    }
}

public struct LimitsView: Codable, Sendable, Equatable {
    public var readMsAgo: Double
    /// Past 30 minutes: the figures stay and their age is shown.
    public var isOld: Bool
    public var five: LimitView?, week: LimitView?
    public init(readMsAgo: Double, isOld: Bool, five: LimitView?, week: LimitView?) {
        (self.readMsAgo, self.isOld, self.five, self.week) = (readMsAgo, isOld, five, week)
    }
}

public struct TaskView: Codable, Sendable, Equatable {
    public var id: String, text: String
    /// "toi" or "claude"
    public var who: String
    public var due: String?, project: String?
    public var isDone: Bool
    /// Days from today to the due date, below zero when it is past. nil: no date, or one not understood.
    public var dueInDays: Int?
    public var addedMsAgo: Double?
    /// The folder a session on this task would start in, by its name. nil: not known, the owner chooses it.
    public var folder: String?
    /// What its text names that can be opened.
    public var links: [TextLink]
    public init(id: String, text: String, who: String, due: String? = nil, project: String? = nil, isDone: Bool = false,
                dueInDays: Int? = nil, addedMsAgo: Double? = nil, folder: String? = nil, links: [TextLink] = []) {
        (self.id, self.text, self.who, self.due, self.project, self.isDone) = (id, text, who, due, project, isDone)
        (self.dueInDays, self.addedMsAgo, self.folder, self.links) = (dueInDays, addedMsAgo, folder, links)
    }
}

/// One change the weekly job proposes. `/portrait` applies it; here it is shown at its place in the text.
public struct PortraitChange: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case adds = "ajoute", changes = "change", removes = "retire" }
    public var kind: Kind, before: String?, after: String?, source: String?
    public init(kind: Kind, before: String? = nil, after: String? = nil, source: String? = nil) {
        (self.kind, self.before, self.after, self.source) = (kind, before, after, source)
    }
}

public struct PortraitSheet: Codable, Sendable, Equatable {
    /// "2026-12-20"
    public var date: String
    public var changes: [PortraitChange]
    /// Lines not understood, or what went wrong with the sheet. Shown as they are.
    public var notes: [String]
    public init(date: String, changes: [PortraitChange], notes: [String]) { (self.date, self.changes, self.notes) = (date, changes, notes) }
}

public struct PortraitView: Codable, Sendable, Equatable {
    /// The portrait itself, markdown. nil: not read.
    public var text: String?
    public var modifiedAt: Double?
    /// The pending sheets. nil: their folder could not be read.
    public var sheets: [PortraitSheet]?
    public init(text: String?, modifiedAt: Double? = nil, sheets: [PortraitSheet]?) { (self.text, self.modifiedAt, self.sheets) = (text, modifiedAt, sheets) }
}

// Documents travel apart, each as the answer to a question of the scene.
public struct DocumentRow: Codable, Sendable, Equatable {
    /// Its path from the home folder.
    public var id: String
    public var title: String, place: String, group: DocumentGroup, modifiedAt: Double
    /// It opens as a plan, to be commented.
    public var isPlan = false
    public init(id: String, title: String, place: String, group: DocumentGroup, modifiedAt: Double) {
        (self.id, self.title, self.place, self.group, self.modifiedAt) = (id, title, place, group, modifiedAt)
    }
}

public struct DocumentsView: Codable, Sendable, Equatable {
    /// The words this answers. Empty: the recent ones of each group.
    public var words: String
    public var rows: [DocumentRow]
    /// How many answer, shown or not, and how many there are.
    public var found: Int, total: Int
    /// Parts that could not be read through.
    public var unread: [String]
    public init(words: String, rows: [DocumentRow], found: Int, total: Int, unread: [String]) {
        (self.words, self.rows, self.found, self.total, self.unread) = (words, rows, found, total, unread)
    }
}

/// The memory's own words for what a note is.
public enum NoteKind: String, Codable, Sendable { case project, feedback, reference, user }

public struct MemoryNote: Codable, Sendable, Equatable {
    /// Its path from the home folder: `read` and `reveal` take it.
    public var id: String
    /// The name it gives itself, which links may use.
    public var name: String?
    public var title: String, about: String?, place: String
    /// nil: not said, or a word not known.
    public var kind: NoteKind?
    public var modifiedAt: Double
    /// The notes it names, by id. Only those there are.
    public var links: [String]
    public init(id: String, name: String? = nil, title: String, about: String? = nil, place: String, kind: NoteKind?, modifiedAt: Double, links: [String]) {
        (self.id, self.name, self.title, self.about, self.place, self.kind, self.modifiedAt, self.links) = (id, name, title, about, place, kind, modifiedAt, links)
    }
}

public struct MemoryView: Codable, Sendable, Equatable {
    /// The words this answers.
    public var words: String
    /// All of them, whatever the words.
    public var notes: [MemoryNote]
    /// The ids that answer, the best first. Without words: all, the last written first.
    public var found: [String]
    /// The projects that could not be read through.
    public var unread: [String]
    public init(words: String, notes: [MemoryNote], found: [String], unread: [String]) {
        (self.words, self.notes, self.found, self.unread) = (words, notes, found, unread)
    }
}

/// The session a plan comes from. Whether it is still there, the scene knows from its sessions.
public struct PlanSession: Codable, Sendable, Equatable {
    public var id: String, name: String?
    public init(id: String, name: String? = nil) { (self.id, self.name) = (id, name) }
}

public struct PlanRow: Codable, Sendable, Equatable {
    /// Its path from the home folder.
    public var id: String, title: String
    /// nil: not known, and said so. A session only when the plan leads to that one alone.
    public var project: String?, session: PlanSession?
    public var modifiedAt: Double
    /// The date of the version last read here. nil: none.
    public var seenAt: Double?
    /// nil: the remarks could not be read.
    public var remarks: Int?, copied: Int?
    /// Its file is no longer there; its remarks are.
    public var isGone: Bool
    public init(id: String, title: String, project: String? = nil, session: PlanSession? = nil, modifiedAt: Double, seenAt: Double? = nil, remarks: Int? = nil, copied: Int? = nil, isGone: Bool = false) {
        (self.id, self.title, self.project, self.session, self.modifiedAt) = (id, title, project, session, modifiedAt)
        (self.seenAt, self.remarks, self.copied, self.isGone) = (seenAt, remarks, copied, isGone)
    }
}

public struct PlansView: Codable, Sendable, Equatable {
    /// The last ones. nil: their folder could not be read.
    public var rows: [PlanRow]?
    /// What could not be read, plans or remarks.
    public var why: String?
    /// Those whose file is gone and whose remarks are kept.
    public var gone: [PlanRow] = []
    /// The one on the page, in the list or not.
    public var open: PlanRow?
    public init(rows: [PlanRow]?, why: String? = nil) { (self.rows, self.why) = (rows, why) }
}

/// A remark: the words it is about, a little of what stands around them, and what the owner says of them.
public struct Remark: Codable, Sendable, Equatable {
    public var id: String, quote: String, before: String, after: String
    /// Their line stood in several places when it was written, figures aside.
    public var hasTwin: Bool
    /// The date of the version it was written on, and where the words stood in it.
    public var of: Double, place: Int
    public var text: String
    /// When it was copied, and with which others.
    public var copiedAt: Double?, batch: Double?
    public init(id: String, quote: String, before: String, after: String, hasTwin: Bool, of: Double, place: Int = 0, text: String, copiedAt: Double? = nil, batch: Double? = nil) {
        (self.id, self.quote, self.before, self.after, self.hasTwin) = (id, quote, before, after, hasTwin)
        (self.of, self.place, self.text, self.copiedAt, self.batch) = (of, place, text, copiedAt, batch)
    }
}

/// What became of the remarks the page sent. `why` is shown, kept or not.
public struct Kept: Codable, Sendable, Equatable {
    public var plan: String, turn: Int, isKept: Bool, why: String?
    public init(plan: String, turn: Int, isKept: Bool, why: String? = nil) { (self.plan, self.turn, self.isKept, self.why) = (plan, turn, isKept, why) }
}

public struct DocumentPage: Codable, Sendable, Equatable {
    public var id: String, title: String?, place: String?, modifiedAt: Double?
    /// Markdown. nil: not read, and `why` says so.
    public var text: String?, why: String?
    /// Longer than what is shown.
    public var isCut = false
    /// Of a plan only: its row, the remarks kept on it (nil when the page already holds them), and why some may be missing.
    public var plan: PlanRow?, remarks: [Remark]?, remarksWhy: String?
    public init(id: String, title: String? = nil, place: String? = nil, modifiedAt: Double? = nil, text: String? = nil, why: String? = nil) {
        (self.id, self.title, self.place, self.modifiedAt, self.text, self.why) = (id, title, place, modifiedAt, text, why)
    }
}

public struct SceneState: Codable, Sendable, Equatable {
    /// When the sessions were last read, epoch ms. The scene ages it with its own clock.
    public var readAt: Double?
    /// nil: sessions not read; `unknownWhy` then says why.
    public var sessions: [SessionView]?
    public var unknownWhy: String?
    public var limits: LimitsView?
    public var tasks: [TaskView]?
    public var unreadableTasks: Int
    public var portrait: PortraitView?
    /// Session id → pitch number, from the last opening.
    public var pitches: [String: Int]
    /// Limits, tasks, portrait: what is not on this Mac and never was. Left out, and not said to be unknown. Always sent, empty or not.
    public var absent: [Place]
    public init(readAt: Double?, sessions: [SessionView]?, unknownWhy: String?, limits: LimitsView?, tasks: [TaskView]?,
                unreadableTasks: Int, portrait: PortraitView?, pitches: [String: Int], absent: [Place] = []) {
        (self.readAt, self.sessions, self.unknownWhy, self.limits) = (readAt, sessions, unknownWhy, limits)
        (self.tasks, self.unreadableTasks, self.portrait, self.pitches) = (tasks, unreadableTasks, portrait, pitches)
        self.absent = absent
    }
}

// The scene to the shell: `webkit.messageHandlers.bivouac.postMessage({ kind, ... })`
//   { kind: "ready" }
//   { kind: "open", session: "<session id>" }          go to its terminal
//   { kind: "task", id: "<task id>", done: true|false }
//   { kind: "start", task: "<task id>" }               a new session on this task, in its folder
//   { kind: "documents", words: "..." }                answered by `window.bivouac.documents(DocumentsView)`
//   { kind: "memory", words: "..." }                   answered by `window.bivouac.memory(MemoryView)`
//   { kind: "read", document: "<id>", again: true }    answered by `window.bivouac.page(DocumentPage)`; `again`: the page holds the remarks already
//   { kind: "seen", plan: "<id>", modifiedAt: 1.5 }    this version of the plan was shown
//   { kind: "remarks", plan: "<id>", turn: 1, remarks: [Remark] }
//                                                      all those of the plan; answered by `window.bivouac.kept(Kept)`
//   { kind: "reveal", document: "<id>" }               its file, in the Finder
//   { kind: "copy", id: 1, text: "..." }              to the clipboard; answered by `window.bivouac.copied(id, ok)`
//   { kind: "answer", request: "<id>", replies: [{ picks: ["<label>"], own: "..." | null }] }
//   { kind: "decide", request: "<id>", allow: true|false }
//                                                      both answered by `window.bivouac.answered(id, "sent" | "tooLate" | "unsure" | "unfit")`
//   { kind: "pitches", pitches: { "<session id>": 3 } }
//   { kind: "shape", message: "..." }                   a part had the wrong form, and is drawn as unknown
//   { kind: "error", message: "..." }                   a script error: the shell shows « inconnu »
// The shell answers "open" with `window.bivouac.said(sessionId, text)` when it cannot go there, and "start" the same way with the task's id.
// `window.bivouac.plans(PlansView)` comes by itself, every few seconds; `window.bivouac.leave()` is asked before the window closes: what is being written is sent at once.
// `window.bivouac.ask(sessionId)` opens the request of that session.
