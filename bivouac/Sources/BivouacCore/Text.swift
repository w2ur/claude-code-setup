// Small text and JSON helpers shared by the rules. All text here comes from outside.
import Foundation

/// Control characters, line separators and direction overrides become one space.
func plainOf(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    var wasBad = false
    for c in text.unicodeScalars {
        let isBad = switch c.value {
        case 0...0x1F, 0x7F...0x9F, 0x2028...0x202E, 0x2066...0x2069: true
        default: false
        }
        if !isBad { out.append(c) } else if !wasBad { out.append(" ") }
        wasBad = isBad
    }
    return String(out)
}

/// One line, no double spaces.
func oneLine(_ text: String) -> String { plainOf(text).split(whereSeparator: \.isWhitespace).joined(separator: " ") }

/// JavaScript that cuts a text inside an emoji writes half of it, `\ud83d`, and JSONSerialization
/// then refuses everything around it: such a half becomes U+FFFD.
func jsonValue(_ data: Data) -> Any? { (try? JSONSerialization.jsonObject(with: data)) ?? withoutHalves(data).flatMap { try? JSONSerialization.jsonObject(with: $0) } }

/// nil when there was no half to replace.
private func withoutHalves(_ data: Data) -> Data? {
    var bytes = [UInt8](data), i = 0, isChanged = false
    func unit(_ at: Int) -> UInt16? {
        guard at + 6 <= bytes.count, bytes[at] == UInt8(ascii: "\\"), bytes[at + 1] == UInt8(ascii: "u") else { return nil }
        return UInt16(String(decoding: bytes[at + 2..<at + 6], as: UTF8.self), radix: 16)
    }
    while i < bytes.count {
        guard bytes[i] == UInt8(ascii: "\\") else { i += 1; continue }
        // Any other escape is two bytes long at least: `\\ud83d` is a backslash and plain letters.
        guard let u = unit(i), (0xD800...0xDFFF).contains(u) else { i += 2; continue }
        if u < 0xDC00, let low = unit(i + 6), (0xDC00...0xDFFF).contains(low) { i += 12; continue }
        bytes.replaceSubrange(i..<i + 6, with: #"\ufffd"#.utf8)
        (i, isChanged) = (i + 6, true)
    }
    return isChanged ? Data(bytes) : nil
}

func jsonObject(_ data: Data) -> [String: Any]? { jsonValue(data) as? [String: Any] }

/// For a file another program must accept too. Apple's reader lets two things pass that change what is read:
/// a comma before a closing bracket, which others refuse, and a key written twice, of which it keeps the first and others the last.
func strictJSONObject(_ data: Data) -> [String: Any]? {
    guard let object = jsonObject(data) else { return nil }
    let bytes = [UInt8](data)
    // One set of keys per open bracket: nil in an array.
    var open: [Set<String>?] = [], last = UInt8(0), text: Range<Int>?, i = 0
    while i < bytes.count {
        let c = bytes[i], start = i
        i += 1
        switch c {
        case 0: return nil
        case 9, 10, 13, 32: continue
        case UInt8(ascii: "\""):
            while i < bytes.count, bytes[i] != c { i += bytes[i] == UInt8(ascii: "\\") ? 2 : 1 }
            i += 1
            guard i <= bytes.count else { return nil }
            text = start..<i
        case UInt8(ascii: "{"): open.append([])
        case UInt8(ascii: "["): open.append(Set<String>?.none)
        case UInt8(ascii: "}"), UInt8(ascii: "]"):
            if last == UInt8(ascii: ",") || open.popLast() == nil { return nil }
        case UInt8(ascii: ":"):
            // Read as a text: `\u0068ooks` is `hooks`.
            guard let text, let key = (jsonValue(Data("[".utf8) + data.dropFirst(text.lowerBound).prefix(text.count) + Data("]".utf8)) as? [String])?.first,
                  !open.isEmpty, open[open.count - 1]?.insert(key).inserted == true else { return nil }
        default: break
        }
        last = c
    }
    return object
}

func string(_ any: Any?) -> String? {
    guard let s = any as? String, !s.isEmpty else { return nil }
    return s
}

/// JSON booleans are NSNumber too: they are not numbers here.
func number(_ any: Any?) -> Double? {
    guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

func isTrue(_ any: Any?) -> Bool {
    guard let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return false }
    return n.boolValue
}

/// Epoch ms, from a number or an ISO 8601 text.
func instant(_ any: Any?) -> Double? {
    if let n = number(any) { return n }
    guard let s = string(any) else { return nil }
    let date = (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    return date.map { $0.timeIntervalSince1970 * 1000 }
}

/// Safe as one component of a path.
func isSafeName(_ text: String) -> Bool {
    !text.isEmpty && text.utf8.count <= 128 && text.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
}
