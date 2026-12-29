import Foundation
import Testing
@testable import BivouacCore

func said(_ text: String) -> String { String(decoding: json(["type": "assistant", "message": ["content": [["type": "text", "text": text]]]]), as: UTF8.self) + "\n" }
func asked(_ id: String, _ questions: String...) -> String {
    String(decoding: json(["type": "assistant", "message": ["content": [["type": "tool_use", "id": id, "name": "AskUserQuestion", "input": ["questions": questions.map { ["question": $0] }]]]]]), as: UTF8.self) + "\n"
}
func answered(_ id: String) -> String { String(decoding: json(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]]), as: UTF8.self) + "\n" }
func typed(_ text: String, meta: Bool = false) -> String { String(decoding: json(["type": "user", "isMeta": meta, "message": ["content": text]]), as: UTF8.self) + "\n" }

private func hear(_ text: String) -> Heard {
    var h = Held(path: "/t", inode: 1)
    h.feed(Data(text.utf8), at: 0)
    return h.heard
}

@Suite struct Questions {
    @Test func theLastSentenceThatAsks() {
        #expect(questionIn("Done.\n\nIt works. **Shall I push it?** Take your time.") == "Shall I push it?")
        #expect(questionIn("Je fusionne `a.swift` ou b.swift ?") == "Je fusionne a.swift ou b.swift ?")
        #expect(questionIn("First? Yes.\n\nSecond one?\n\nThe end.") == "Second one?")
    }

    @Test func aStatementIsNotAQuestion() {
        for text in ["All done.", "", "See https://x.test/?a=1 for more.", "```\nwhy?\n```\nDone."] { #expect(questionIn(text) == nil) }
    }

    @Test func endingWithAQuestionIsAboutTheVeryEnd() {
        for yes in ["Ready. Shall I go?", "Ready.\n\n**On y va ?**", "Il a dit « on y va ? »", "- one\n- two?", "Go (or not?)"] { #expect(endsWithQuestion(yes)) }
        for no in ["Shall I go? I will wait.", "Why?\n\nBecause.", "", "Done."] { #expect(!endsWithQuestion(no)) }
    }

    // Regression: the time grew with the square of a run's length, 11 s for 6,000 dots, at every read.
    @Test func aLongRunOfOneCharacterIsReadInNoTime() {
        for (run, length) in ["[": 20_000, "[a](": 20_000, ".": 5_000, "?": 5_000, "?.": 5_000, ").": 5_000, "` ": 5_000, "a. ": 5_000, "\n ": 5_000, "\n#": 5_000] {
            let text = String(repeating: run, count: length / run.count) + "x"
            let took = ContinuousClock().measure { _ = (endsWithQuestion(text), questionIn(text)) }
            #expect(took < .seconds(4), "\(run.debugDescription)")
        }
        #expect(endsWithQuestion("Really" + String(repeating: "?", count: 20_000)))
    }

    // Regression: an answer holding half an emoji was skipped, and its question stayed.
    @Test func anAnswerHoldingHalfAnEmojiIsAnAnswer() {
        #expect(hear(asked("q1", "Which one?") + answered("q1").replacing("ok", with: #"\ud83d"#)).pending == nil)
        #expect(hear(said("cut").replacing("cut", with: #"Go \ud83d?"#)).prose == "Go \u{FFFD}?")
    }

    @Test func aQuestionOfTheToolStandsUntilItsAnswer() {
        #expect(hear(asked("q1", "Which one?", "And when?")).pending == "Which one? And when?")
        #expect(hear(asked("q1", "Which one?") + answered("other")).pending == "Which one?")
        #expect(hear(asked("q1", "Which one?") + answered("q1")).pending == nil)
        #expect(hear(asked("q1", "Which one?") + typed("never mind")).pending == nil)
    }

    @Test func oncePersonSpeaksTheOldQuestionIsOver() {
        #expect(hear(said("Shall I go?")).prose == "Shall I go?")
        #expect(hear(said("Shall I go?") + typed("yes")).prose == nil)
        #expect(hear(said("Shall I go?") + typed("<task-notification>x</task-notification>")).prose == "Shall I go?")
        #expect(hear(said("Shall I go?") + typed("a note", meta: true)).prose == "Shall I go?")
    }

    @Test func aSubagentsLineAndBrokenLinesAreSkipped() {
        let side = #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"Mine?"}]}}"# + "\n"
        #expect(hear(side).isRead == false)
        #expect(hear("\"cut\": 1}\n" + said("Whole?") + #"{"type":"assistant","mess"#).prose == "Whole?")
        #expect(hear("").isRead == false)
    }
}

@Suite struct ReadingFromTheEnd {
    private let files = FakeFiles()

    @Test func onlyWhatWasAddedIsRead() throws {
        files.put("/t", said("One?"))
        let first = try readTranscript("/t", held: nil, files: files)
        let size = files.data("/t")!.count
        files.reads = []
        #expect(try readTranscript("/t", held: first, files: files).heard.prose == "One?")
        #expect(files.reads.isEmpty)
        files.put("/t", said("One?") + said("Two?"))
        #expect(try readTranscript("/t", held: first, files: files).heard.prose == "Two?")
        #expect(files.reads.map(\.from) == [size])
    }

    @Test func aLineCutInTheMiddleIsReadOnceItIsWhole() throws {
        let line = Data(said("Et après, on déploie ?").utf8)
        for cut in 1..<line.count {
            files.put("/t", Data(said("Before.").utf8) + line.prefix(cut))
            let half = try readTranscript("/t", held: nil, files: files)
            // Complete but for its end of line: already readable.
            #expect(half.heard.prose == (cut >= line.count - 1 ? "Et après, on déploie ?" : "Before."))
            files.put("/t", Data(said("Before.").utf8) + line)
            #expect(try readTranscript("/t", held: half, files: files).heard.prose == "Et après, on déploie ?")
        }
    }

    @Test func aLongTranscriptIsReadFromItsEndWithinTheBound() throws {
        let filler = String(repeating: typed(String(repeating: "x", count: 1_000)), count: 5_000)
        files.put("/t", filler + asked("q", "The end?"))
        let held = try readTranscript("/t", held: nil, files: files)
        #expect(held.heard.pending == "The end?" && held.size == files.data("/t")!.count)
        #expect(files.reads.reduce(0) { $0 + $1.count } <= TAILS[0])
    }

    @Test func aHugeLastLineIsLookedBehindOnceAndNoFurther() throws {
        let huge = #"{"type":"blob","x":""# + String(repeating: "x", count: 1_000_000) + "\"}\n"
        files.put("/t", said("Behind?") + huge)
        #expect(try readTranscript("/t", held: nil, files: files).heard.prose == "Behind?")
        files.reads = []
        files.put("/u", said("Too far?") + String(repeating: huge, count: 5))
        #expect(try readTranscript("/u", held: nil, files: files).heard.isRead == false)
        #expect(files.reads.reduce(0) { $0 + $1.count } <= TAILS.reduce(0, +))
    }

    @Test func aRewrittenOrReplacedFileIsReadAgain() throws {
        files.put("/t", said("A longer question, no?"), inode: 7)
        let held = try readTranscript("/t", held: nil, files: files)
        files.put("/t", said("Short?"), inode: 7)
        #expect(try readTranscript("/t", held: held, files: files).heard.prose == "Short?")
        files.put("/t", said("Another file of any length?"), inode: 8)
        #expect(try readTranscript("/t", held: held, files: files).heard.prose == "Another file of any length?")
        files.remove("/t")
        #expect(throws: FileError.missing) { try readTranscript("/t", held: held, files: files) }
    }

    @Test func afterABigJumpNothingOldIsKept() throws {
        files.put("/t", asked("q", "Old?"))
        let held = try readTranscript("/t", held: nil, files: files)
        files.put("/t", asked("q", "Old?") + answered("q") + String(repeating: #"{"type":"blob"}"# + "\n", count: 300_000))
        #expect(try readTranscript("/t", held: held, files: files).heard.pending == nil)
    }
}
