// The answer itself, in the bubble and in the alert. What does not fit here is read and answered in the window.
import SwiftUI
import BivouacCore

/// Where a form stands in its panel. Not `.global`: that one moves while the panel takes its new height.
let PANEL = "panel"

/// An option, or a word that decides: the whole line is the button.
struct Choice: ButtonStyle {
    let ink: Ink
    var isStrong = false
    private let isOver = State<Bool>(initialValue: false)
    init(ink: Ink, isStrong: Bool = false) { (self.ink, self.isStrong) = (ink, isStrong) }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isStrong ? ink.onButton : ink.ink)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isStrong ? ink.button : ink.hair.opacity(isOver.wrappedValue ? 1.6 : 0.9), in: RoundedRectangle(cornerRadius: 5))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { isOver.wrappedValue = $0 }
    }
}

/// One request, in short. A new request is a new view, with its own first moment and its own words.
struct AnswerForm: View {
    let request: RequestView, ink: Ink
    var isBrief = false
    let send: (Answer) async -> Sent
    var body: some View { AnswerFields(request: request, ink: ink, isBrief: isBrief, send: send).id(request.id) }
}

/// Words typed and not sent, by request: the same in the alert and in the bubble, and kept when a form goes for a while.
@MainActor private final class Typed: ObservableObject {
    static let all = Typed()
    @Published private var kept: [String: String] = [:]
    subscript(id: String) -> String {
        get { kept[id] ?? "" }
        set { kept[id] = newValue.isEmpty ? nil : newValue }
    }
}

private struct AnswerFields: View {
    let request: RequestView, ink: Ink
    /// The alert shows the labels alone; the bubble says what each means.
    var isBrief = false
    let send: (Answer) async -> Sent
    @ObservedObject private var typed = Typed.all
    // A request may take the place of another under the pointer: nothing is taken in its first moment, nor just after it has moved.
    private let shownAt = State<Date>(initialValue: Date()), isSent = State<Bool>(initialValue: false)

    init(request: RequestView, ink: Ink, isBrief: Bool = false, send: @escaping (Answer) async -> Sent) {
        (self.request, self.ink, self.isBrief, self.send) = (request, ink, isBrief, send)
    }

    private func give(_ answer: Answer) {
        guard !isSent.wrappedValue, Date().timeIntervalSince(shownAt.wrappedValue) > 0.6 else { return }
        isSent.wrappedValue = true
        Task {
            let how = await send(answer)
            if how == .sent || how == .tooLate { typed[request.id] = "" }
            // Tried again only when nothing left, and never in the alert, which is on its way out.
            else if !isBrief { isSent.wrappedValue = false }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if request.tool != nil {
                // By place, never by name: two fields may bear the same one.
                ForEach(Array((request.fields + [AskField(name: "dossier", value: request.folder)]).enumerated()), id: \.offset) { _, field in
                    Text(field.name).font(.system(size: 11)).foregroundStyle(ink.ink2)
                    Text(field.value).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Button { give(.allow) } label: { Text("Autoriser").fontWeight(.semibold).frame(maxWidth: .infinity) }.buttonStyle(Choice(ink: ink, isStrong: true))
                    Button { give(.refuse) } label: { Text("Refuser").fontWeight(.semibold).frame(maxWidth: .infinity) }.buttonStyle(Choice(ink: ink))
                }.padding(.top, 5)
            } else if let question = request.questions.first {
                ForEach(question.options, id: \.label) { option in
                    Button { give(.replies([AskReply(picks: [option.label])])) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.label).fontWeight(.medium)
                            if !isBrief, let detail = option.detail { Text(detail).font(.system(size: 12)).foregroundStyle(ink.ink2) }
                        }
                    }.buttonStyle(Choice(ink: ink)).help(option.detail ?? "")
                }
                TextField("Autre réponse", text: $typed[request.id]).textFieldStyle(.plain)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(ink.hair))
                    .onSubmit { if !typed[request.id].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { give(.replies([AskReply(own: typed[request.id])])) } }
            }
        }.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(PANEL)).minY } action: { _ in shownAt.wrappedValue = Date() }
    }
}
