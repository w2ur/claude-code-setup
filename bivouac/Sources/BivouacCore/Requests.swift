// What a session asks through its hook, and the answer to give back. Pure: the socket is in `Inbox.swift`.
// The rule: what is shown is all there is to allow. What cannot be shown whole, or not understood, is answered in the terminal.
import Foundation

public struct AskOption: Codable, Sendable, Equatable {
    public var label: String, detail: String?
    /// A mock-up or a piece of code to compare: only the window has the room.
    public var preview: String?
    public init(label: String, detail: String? = nil, preview: String? = nil) { (self.label, self.detail, self.preview) = (label, detail, preview) }
}

public struct AskQuestion: Codable, Sendable, Equatable {
    public var text: String, options: [AskOption], isMulti: Bool
    public init(text: String, options: [AskOption], isMulti: Bool = false) { (self.text, self.options, self.isMulti) = (text, options, isMulti) }
}

/// One field of what a tool is about to be given, whole.
public struct AskField: Codable, Sendable, Equatable {
    public var name: String, value: String
    public init(name: String, value: String) { (self.name, self.value) = (name, value) }
}

/// A request as the bubble, the alert and the scene show it: questions, or a tool that wants to run.
public struct RequestView: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Empty for a permission.
    public var questions: [AskQuestion]
    /// nil for questions.
    public var tool: String?
    public var fields: [AskField]
    /// Where it would run, whole.
    public var folder: String
    public init(id: String, questions: [AskQuestion] = [], tool: String? = nil, fields: [AskField] = [], folder: String) {
        (self.id, self.questions, self.tool, self.fields, self.folder) = (id, questions, tool, fields, folder)
    }
    /// One question, one choice: a single click answers it.
    public var isSimple: Bool { questions.count == 1 && !questions[0].isMulti }
    private var hasPreview: Bool { questions.contains { $0.options.contains { $0.preview != nil } } }
    /// Short enough to be read whole in the bubble. Otherwise the window.
    public var fitsBubble: Bool {
        if tool != nil {
            let all = fields.map(\.value) + [folder]
            return !all.contains(where: turns) && fields.count <= 4 && all.reduce(0) { $0 + $1.count } <= 500 && all.reduce(0) { $0 + $1.split(separator: "\n", omittingEmptySubsequences: false).count } <= 12
        }
        return isSimple && !hasPreview && questions[0].options.count <= 5 && questions[0].text.count + questions[0].options.reduce(0) { $0 + $1.label.count + ($1.detail?.count ?? 0) } <= 900
    }
    /// And in the alert, where a permission is never given.
    public var fitsAlert: Bool { isSimple && !hasPreview && questions[0].options.count <= 4 && questions[0].text.count <= 160 && questions[0].options.allSatisfy { $0.label.count <= 55 } }
}

/// What the owner said to one question: options, or their own words.
public struct AskReply: Codable, Sendable, Equatable {
    public var picks: [String], own: String?
    public init(picks: [String] = [], own: String? = nil) { (self.picks, self.own) = (picks, own) }
}

public enum Answer: Codable, Sendable, Equatable { case replies([AskReply]), allow, refuse }

public struct Request: Sendable, Equatable {
    public var sessionId: String, view: RequestView, arrivedAt: Double
    /// The tool's input as it came: given back untouched with the answers.
    var input: Data
}

/// Longer than this is read in the terminal.
let SHOWN_MAX = 20_000
private let OWN_MAX = 10_000

/// nil: not a request that can be answered here. The hook then says nothing, and the terminal goes on alone.
public func requestOf(_ payload: Data, id: String, now: Double) -> Request? {
    // Half a letter would be replaced in what is shown and not in what runs: only strict JSON here.
    guard let d = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], string(d["hook_event_name"]) == "PermissionRequest",
          let session = string(d["session_id"]), let tool = string(d["tool_name"]), let input = d["tool_input"] as? [String: Any],
          !hasTwins((d as NSDictionary)["tool_input"] as Any), let raw = try? JSONSerialization.data(withJSONObject: input) else { return nil }
    let folder = shown(string(d["cwd"]) ?? "?")
    var view = RequestView(id: id, folder: folder)
    switch tool {
    // A plan is read before it is accepted, and its answer has more than two sides.
    case "ExitPlanMode": return nil
    case "AskUserQuestion":
        guard let list = input["questions"] as? [Any], !list.isEmpty else { return nil }
        for one in list {
            guard let q = one as? [String: Any], let text = string(q["question"]), let options = q["options"] as? [Any] else { return nil }
            let all = options.compactMap { o -> AskOption? in
                guard let o = o as? [String: Any], let label = string(o["label"]) else { return nil }
                return AskOption(label: label, detail: string(o["description"]), preview: string(o["preview"]))
            }
            guard all.count == options.count, Set(all.map(\.label)).count == all.count else { return nil }
            view.questions.append(AskQuestion(text: text, options: all, isMulti: isTrue(q["multiSelect"])))
        }
        // Answers are given by the question's text: two alike could not be told apart.
        guard Set(view.questions.map(\.text)).count == view.questions.count else { return nil }
    default:
        view.tool = shown(tool)
        view.fields = fields(input)
        guard view.fields.reduce(0, { $0 + $1.value.count + $1.name.count }) <= SHOWN_MAX else { return nil }
    }
    return Request(sessionId: session, view: view, arrivedAt: now, input: raw)
}

private let NAMES = ["command": "commande", "file_path": "fichier", "content": "contenu", "old_string": "remplacer", "new_string": "par", "url": "adresse"]
/// Words of this app: a field that bears one of them by itself is quoted, so that the two are told apart.
private let OURS = Set(NAMES.values).union(["dossier"])

/// Two keys written differently with the same letters are one for Swift: one of the two would go unseen.
private func hasTwins(_ value: Any) -> Bool {
    if let all = value as? NSDictionary { return (all as? [String: Any])?.count != all.count || all.allValues.contains(where: hasTwins) }
    return (value as? NSArray)?.contains(where: hasTwins) ?? false
}

/// The session a payload speaks of, whether or not it can be answered here: its earlier request is over.
public func sessionOf(_ payload: Data) -> String? { string(jsonObject(payload)?["session_id"]) }

/// All of it, the part that acts first. Nothing is left out: a field nobody knows is shown by its name.
private func fields(_ input: [String: Any]) -> [AskField] {
    let first = ["command", "file_path", "notebook_path", "url", "path"]
    func rank(_ k: String) -> Int { first.firstIndex(of: k) ?? (k == "description" ? 99 : 50) }
    return input.keys.sorted { (rank($0), $0) < (rank($1), $1) }.map { key in
        let value = input[key]!
        let text = value as? String ?? (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
        return AskField(name: NAMES[key] ?? (OURS.contains(key) ? "\"\(key)\"" : shown(key)), value: shown(text))
    }
}

/// Letters written from right to left: the bubble would paint the parts of a command in another order than they run.
private func turns(_ text: String) -> Bool {
    text.unicodeScalars.contains { (0x590...0x8FF).contains($0.value) || (0xFB1D...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) || (0x10800...0x10FFF).contains($0.value) || (0x1E800...0x1EFFF).contains($0.value) }
}

/// What cannot be seen is written out: a line may otherwise read as another than the one that runs.
func shown(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for c in text.unicodeScalars {
        let isHidden = switch c.properties.generalCategory {
        case .control: c != "\n" && c != "\t"
        case .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: true
        case .spaceSeparator: c != " "
        // An empty braille cell has no ink.
        default: c.properties.isDefaultIgnorableCodePoint || c.value == 0x2800
        }
        if isHidden { out.append(contentsOf: "⟨U+\(String(c.value, radix: 16, uppercase: true))⟩".unicodeScalars) } else { out.append(c) }
    }
    return String(out)
}

/// What the hook prints. nil: this answer does not fit this request, and nothing is sent.
public func output(_ request: Request, _ answer: Answer) -> Data? {
    var decision: [String: Any]
    switch answer {
    case .allow, .refuse:
        guard request.view.tool != nil else { return nil }
        // As « No » in the terminal: the session stops and waits.
        decision = answer == .allow ? ["behavior": "allow"] : ["behavior": "deny", "message": "The user refused this from Bivouac.", "interrupt": true]
    case .replies(let replies):
        let questions = request.view.questions
        guard !questions.isEmpty, replies.count == questions.count, var input = jsonObject(request.input) else { return nil }
        var answers: [String: String] = [:]
        for (q, r) in zip(questions, replies) {
            let own = r.own?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard own.count <= OWN_MAX, r.picks.allSatisfy({ p in q.options.contains { $0.label == p } }), Set(r.picks).count == r.picks.count else { return nil }
            let all = r.picks + (own.isEmpty ? [] : [own])
            guard !all.isEmpty, q.isMulti || all.count == 1 else { return nil }
            // In the order of the options, whatever the order of the clicks.
            answers[q.text] = (q.options.map(\.label).filter(r.picks.contains) + (own.isEmpty ? [] : [own])).joined(separator: ", ")
        }
        input["answers"] = answers
        decision = ["behavior": "allow", "updatedInput": input]
    }
    return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]])
}

/// Answered from here, and no reading has shown what came of it. After ten seconds in the same wait, it waits again.
public func isStillAnswered(at: Double, session: SessionView?, readAt: Double) -> Bool {
    guard let session, session.state == .waits, readAt - at < 10_000 else { return readAt <= at }
    return session.sinceMs.map { readAt - $0 <= at } ?? true
}

/// What became of an answer. `unsure`: the session's own state could not be read, so nothing was sent.
public enum Sent: String, Codable, Sendable { case sent, tooLate, unsure, unfit }

/// Asked just before sending. The hook is not told when the terminal has answered, and writing to it then succeeds for nothing.
public func canSend(_ request: Request, session: SessionView?, readAt: Double) -> Sent {
    guard let session else { return .unsure }
    return session.state == .waits && !isOver(request, session: session, readAt: readAt) ? .sent : session.state == .unknown ? .unsure : .tooLate
}

/// The hook runs just after its dialog is dated: a wait dated later than this is another one.
let SAME_WAIT_MS = 1_500.0
/// A session seen elsewhere than waiting, without a date: believed only this long after the request.
let UNDATED_MS = 15_000.0

/// Answered elsewhere, or gone. Nobody tells the hook: only the session's own state does. `readAt`: when `session` was read.
public func isOver(_ request: Request, session: SessionView?, readAt: Double) -> Bool {
    guard readAt > request.arrivedAt else { return false }
    let isLate = readAt - request.arrivedAt > UNDATED_MS
    guard let session else { return isLate }
    // One reading that was not understood ends nothing.
    if session.state == .unknown { return false }
    guard let since = session.sinceMs else { return session.state != .waits && isLate }
    let changedAt = readAt - since
    return session.state == .waits ? changedAt > request.arrivedAt + SAME_WAIT_MS : changedAt > request.arrivedAt || isLate
}
