// What a session last asked, from its transcript: whole JSON lines, fed in order.
import Foundation

private let ASK_MAX = 2_000

/// Markdown off, one line per paragraph.
private func paragraphs(_ text: String) -> [String] {
    let bare = text.replacingOccurrences(of: "```[\\s\\S]*?(```|$)", with: "\n\n", options: .regularExpression)
        // Bounded: a long run of `[` would otherwise be read again from each of them.
        .replacingOccurrences(of: "\\[([^\\[\\]\\n]{1,500})\\]\\([^)\\n]{0,500}\\)", with: "$1", options: .regularExpression)
        .replacingOccurrences(of: "(?m)^[ \\t]*(#+|>+|[-*])[ \\t]+", with: "", options: .regularExpression)
        .replacingOccurrences(of: "[*`]+", with: "", options: .regularExpression)
    return bare.replacingOccurrences(of: "\\n[ \\t]*\\n", with: "\u{0}", options: .regularExpression)
        .split(separator: "\u{0}").map { oneLine(String($0)) }.filter { !$0.isEmpty }
}

private let SENTENCE_END = try! NSRegularExpression(pattern: "(?<![.!?…])[.!?…]++(?: »|[)\\]\"'’”»]*+)(?=\\s|$)")

/// A sentence ends at . ! ? … followed by a space or the end: `a.swift` and `?x=1` do not cut.
private func sentences(_ paragraph: String) -> [String] {
    let text = paragraph as NSString
    // Only from the start of a run, and never back into it: thousands of dots must not hold the reader for seconds.
    let ends = SENTENCE_END.matches(in: paragraph, range: NSRange(location: 0, length: text.length)).map(\.range.upperBound)
    return zip([0] + ends, ends + [text.length]).map { text.substring(with: NSRange($0..<$1)).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

private func isQuestion(_ sentence: String) -> Bool {
    let words = sentence.unicodeScalars.reversed().drop { ")]\"'’”»".unicodeScalars.contains($0) || $0.properties.isWhitespace }
    return words.prefix { ".!?…".unicodeScalars.contains($0) }.contains("?")
}

/// The last sentence that asks something, or nil: a statement is not a question.
func questionIn(_ text: String) -> String? {
    paragraphs(text).lazy.reversed().compactMap { sentences($0).last(where: isQuestion) }.first.map { String($0.prefix(ASK_MAX)) }
}

func endsWithQuestion(_ text: String) -> Bool { paragraphs(text).last.flatMap { sentences($0).last }.map(isQuestion) ?? false }

struct Heard: Equatable, Sendable {
    /// A question of the question tool, still without its answer.
    var pending: String?
    var pendingId: String?
    /// The last thing it wrote, until the person speaks again.
    var prose: String?
    /// False until one line said something: nothing heard is not "no question".
    var isRead = false

    mutating func take(_ line: some DataProtocol) {
        let data = Data(line)
        // Most lines are neither, and some are very long: looked at before being parsed.
        guard data.first == UInt8(ascii: "{"), data.range(of: Data(#""assistant""#.utf8)) != nil || data.range(of: Data(#""user""#.utf8)) != nil,
              let d = jsonObject(data), !isTrue(d["isSidechain"]), let type = string(d["type"]), let message = d["message"] as? [String: Any] else { return }
        let blocks = message["content"] as? [[String: Any]] ?? string(message["content"]).map { [["type": "text", "text": $0]] } ?? []
        if type == "assistant" {
            for b in blocks {
                if string(b["type"]) == "text", let text = string(b["text"]) { (prose, isRead) = (text, true) }
                guard string(b["type"]) == "tool_use" else { continue }
                isRead = true
                guard string(b["name"]) == "AskUserQuestion" else { continue }
                let asked = ((b["input"] as? [String: Any])?["questions"] as? [Any] ?? []).compactMap { string(($0 as? [String: Any])?["question"]) }
                if !asked.isEmpty { (pending, pendingId) = (String(oneLine(asked.joined(separator: " ")).prefix(ASK_MAX)), string(b["id"])) }
            }
        } else if type == "user" {
            for b in blocks where string(b["type"]) == "tool_result" && string(b["tool_use_id"]) == pendingId { (pending, pendingId) = (nil, nil) }
            // Notes the engine writes in the person's name start with a tag.
            guard !isTrue(d["isMeta"]), blocks.contains(where: { b in
                string(b["type"]) == "image" || (string(b["type"]) == "text" && string(b["text"])?.hasPrefix("<") == false)
            }) else { return }
            (pending, pendingId, prose, isRead) = (nil, nil, nil, true)
        }
    }
}

/// How far one transcript was read. Only what was added since is read next time.
struct Held: Sendable {
    var path: String, inode: UInt64
    var size = 0
    /// Just after the last whole line.
    var offset = 0
    var whole = Heard()
    /// `whole`, plus the last line when it is complete but for its end of line.
    var heard = Heard()

    mutating func feed(_ data: Data, at start: Int) {
        size = start + data.count
        let end = data.lastIndex(of: 10).map { $0 + 1 } ?? data.startIndex
        for line in data[data.startIndex..<end].split(separator: 10) { whole.take(line) }
        offset = start + (end - data.startIndex)
        heard = whole
        if end < data.endIndex { heard.take(data[end...]) }
    }
}

/// The question is near the end; past the first span only a huge last line hides it.
let TAILS = [400_000, 3_200_000]

func readTranscript(_ path: String, held: Held?, files: any FileAccess) throws -> Held {
    let info = try files.info(path)
    if var next = held, next.path == path, next.inode == info.inode, info.size >= next.size {
        if info.size == next.size { return next }
        if info.size - next.offset <= TAILS[0] {
            next.feed(try files.read(path, from: next.offset, upTo: TAILS[0]), at: next.offset)
            return next
        }
    }
    var next = Held(path: path, inode: info.inode)
    for span in TAILS {
        next = Held(path: path, inode: info.inode)
        let start = max(0, info.size - span)
        var data = try files.read(path, from: start, upTo: span)
        var at = start
        if start > 0 {
            // The first line is cut: skipped.
            guard let cut = data.firstIndex(of: 10) else { next.offset = start + data.count; next.size = next.offset; continue }
            at += cut + 1 - data.startIndex
            data = Data(data[(cut + 1)...])
        }
        next.feed(data, at: at)
        if start == 0 || next.heard.isRead { break }
    }
    return next
}
