// The two small surfaces of the icon's process: the bubble under the tent and the alert under the notch.
// Neither activates the app: whatever the owner was typing in keeps the focus.
import AppKit
import SwiftUI
import BivouacCore

/// Never activates the app. `takesKeys`: for the bubble, so that Escape and a click elsewhere close it.
private final class FloatingPanel: NSPanel {
    var takesKeys = false, onCancel: () -> Void = {}
    override var canBecomeKey: Bool { takesKeys }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    // The menu bar is no limit: the alert covers it.
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }

    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // The app is hidden to give the focus back when the window closes.
        canHide = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
}

/// The first click counts, though the app is not active.
private final class Hosting<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: Tokens (DESIGN.md)

struct Ink {
    let page: Color, ink: Color, ink2: Color, hair: Color, gold: Color, button: Color, onButton: Color
    static func hex(_ v: Int) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    static let night = Ink(page: hex(0x1C1C1C), ink: hex(0xF3F2EF), ink2: hex(0xBCBBB7), hair: .white.opacity(0.14), gold: hex(0xECC68B), button: hex(0xEFEEEA), onButton: hex(0x161615))
    static let day = Ink(page: hex(0xDCDCDC), ink: hex(0x0C0C0C), ink2: hex(0x2C2C2B), hair: .black.opacity(0.16), gold: hex(0x5A3400), button: hex(0x161615), onButton: hex(0xF3F2EF))
}

private struct Plain: ButtonStyle {
    let ink: Ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.onButton)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(ink.button.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// A line that leads to its terminal.
private struct Row: ButtonStyle {
    let ink: Ink
    // `@State` is a macro that only Xcode carries.
    private let isOver = State<Bool>(initialValue: false)
    init(ink: Ink) { self.ink = ink }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 5).fill(ink.hair.opacity(isOver.wrappedValue ? 0.7 : 0)).padding(.horizontal, -8).padding(.vertical, 1))
            .onHover { isOver.wrappedValue = $0 }
    }
}

// MARK: Bubble

struct BubbleView: View {
    static let width: CGFloat = 340, arrow: CGFloat = 7
    let summary: Summary, arrowX: CGFloat, key: String?
    let go: (String) -> Void, open: () -> Void, settings: () -> Void
    /// The session whose request is laid out: the one asked for, else the first that can be answered here.
    var asked: String? = nil
    var answer: (_ request: String, Answer) async -> Sent = { _, _ in .unfit }
    /// Lay it out here, or in the window when it is too long.
    var unfold: (SessionView.ID, _ inWindow: Bool) -> Void = { _, _ in }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = scheme == .dark ? Ink.night : Ink.day
        VStack(alignment: .leading, spacing: 0) {
            sessions(ink)
            if !summary.absent.contains(.limits) {
                rule(ink)
                if let limits = summary.limits {
                    HStack(alignment: .top, spacing: 28) { ForEach(limits, id: \.label) { limit($0, ink) } }
                } else { Text("Lecture des limites…").foregroundStyle(ink.ink2) }
            }
            if !summary.absent.contains(.tasks) {
                rule(ink)
                HStack(alignment: .firstTextBaseline) {
                    Text(summary.tasks ?? "Lecture des tâches…").foregroundStyle(summary.tasks == nil ? ink.ink2 : ink.ink)
                    Spacer(minLength: 12)
                    if let next = summary.nextTask { Text(next).foregroundStyle(ink.ink2).lineLimit(1) }
                }
            }
            HStack {
                Button("Afficher Bivouac", action: open).buttonStyle(Plain(ink: ink))
                if let key { Text(key).foregroundStyle(ink.ink2).padding(.leading, 4) }
                Spacer()
                Button(action: settings) { Image(systemName: "gearshape").font(.system(size: 15)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(Row(ink: ink)).padding(.trailing, -6).help("Réglages").accessibilityLabel("Réglages")
            }.padding(.top, 16)
        }
        .font(.system(size: 13)).foregroundStyle(ink.ink)
        .padding(.horizontal, 18).padding(.top, 14 + Self.arrow).padding(.bottom, 16)
        .frame(width: Self.width, alignment: .leading)
        .background { BubbleShape(arrowX: arrowX, arrow: Self.arrow).fill(ink.page).overlay(BubbleShape(arrowX: arrowX, arrow: Self.arrow).strokeBorder(ink.hair)) }
        .coordinateSpace(.named(PANEL))
    }

    @ViewBuilder private func sessions(_ ink: Ink) -> some View {
        if let why = summary.unknownWhy {
            Text("Inconnu").fontWeight(.semibold)
            Text(why).foregroundStyle(ink.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        }
        let laidOut = (summary.waiting.first { $0.id == asked && $0.request != nil } ?? summary.waiting.first { $0.request != nil })?.id
        ForEach(summary.waiting) { line in
            Button { go(line.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.name).fontWeight(.semibold).foregroundStyle(ink.gold).lineLimit(1)
                        Spacer(minLength: 12)
                        Text(line.note).foregroundStyle(ink.ink2).fixedSize()
                    }
                    // A question answered here is read whole.
                    if let ask = line.ask { Text(ask).lineLimit(line.id == laidOut && line.request?.fitsBubble == true ? nil : 3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                }.padding(.vertical, 5)
            }.buttonStyle(Row(ink: ink)).accessibilityHint("Aller au terminal")
            if let request = line.request {
                if line.id == laidOut, request.fitsBubble { AnswerForm(request: request, ink: ink) { await answer(request.id, $0) }.padding(.top, 3).padding(.bottom, 8) } else {
                    Button(request.fitsBubble ? "Répondre" : request.tool != nil ? "Lire et répondre" : request.questions.count > 1 ? "Répondre aux \(request.questions.count) questions" : "Répondre") { unfold(line.id, !request.fitsBubble) }
                        .buttonStyle(Plain(ink: ink)).padding(.top, 3).padding(.bottom, 8)
                }
            }
        }
        if !summary.waiting.isEmpty, !summary.others.isEmpty || summary.rest != nil { rule(ink) }
        ForEach(summary.others) { line in
            Button { go(line.id) } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(line.name).lineLimit(1)
                    Spacer(minLength: 12)
                    Text(line.note).foregroundStyle(ink.ink2).fixedSize()
                }.padding(.vertical, 5)
            }.buttonStyle(Row(ink: ink)).accessibilityHint("Aller au terminal")
        }
        if let rest = summary.rest { Text(rest).foregroundStyle(ink.ink2).padding(.vertical, 5) }
    }

    private func limit(_ limit: Summary.Limit, _ ink: Ink) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(limit.figure).font(.system(size: limit.figure == "inconnu" ? 20 : 30, weight: .light)).monospacedDigit().frame(height: 36, alignment: .bottom)
            Text(limit.label).font(.system(size: 11)).foregroundStyle(ink.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rule(_ ink: Ink) -> some View { ink.hair.frame(height: 1).padding(.vertical, 10) }
}

private struct BubbleShape: InsettableShape {
    let arrowX: CGFloat, arrow: CGFloat
    var inset: CGFloat = 0
    func inset(by amount: CGFloat) -> BubbleShape { var s = self; s.inset += amount; return s }
    func path(in rect: CGRect) -> Path {
        let r = CGRect(x: rect.minX, y: rect.minY + arrow, width: rect.width, height: rect.height - arrow).insetBy(dx: inset, dy: inset)
        var tip = Path()
        tip.addLines([CGPoint(x: arrowX - arrow, y: r.minY), CGPoint(x: arrowX, y: r.minY - arrow), CGPoint(x: arrowX + arrow, y: r.minY)])
        tip.closeSubpath()
        return Path(roundedRect: r, cornerRadius: 12).union(tip)
    }
}

@MainActor
final class Bubble: NSObject, NSWindowDelegate {
    var onToggle: () -> Void = {}
    private lazy var panel: FloatingPanel = {
        let p = FloatingPanel(level: .popUpMenu)
        (p.takesKeys, p.hasShadow, p.delegate) = (true, true, self)
        p.onCancel = { [weak self] in self?.close() }
        return p
    }()
    private(set) var isShown = false
    var look = Look.system { didSet { panel.appearance = look.appearance } }
    private var closedAt = Date.distantPast, anchor = NSRect.zero

    /// The click that closes it by taking the keys away is also the click on the tent: it must not open it again.
    var hasJustClosed: Bool { Date().timeIntervalSince(closedAt) < 0.2 }

    func show(under button: NSStatusBarButton, _ make: (_ arrowX: CGFloat) -> BubbleView) {
        guard let window = button.window else { return }
        anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        isShown = true
        // Built anew at each opening: buttons under the eyes for the first time have their first moment again.
        panel.contentView = nil
        update(make)
        NSApp.unhideWithoutActivation()
        panel.makeKeyAndOrderFront(nil)
        onToggle()
    }

    func update(_ make: (_ arrowX: CGFloat) -> BubbleView) {
        guard isShown else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) }?.frame ?? anchor
        let x = min(max(anchor.midX - BubbleView.width + 84, screen.minX + 8), screen.maxX - BubbleView.width - 8)
        let view = make(anchor.midX - x)
        if let host = panel.contentView as? Hosting<BubbleView> { host.rootView = view } else { panel.contentView = Hosting(rootView: view) }
        let height = panel.contentView!.fittingSize.height
        panel.setFrame(NSRect(x: x, y: anchor.minY - height - 2, width: BubbleView.width, height: height), display: true)
        panel.invalidateShadow()
    }

    func close() {
        guard isShown else { return }
        isShown = false
        closedAt = Date()
        panel.orderOut(nil)
        onToggle()
    }

    func windowDidResignKey(_ notification: Notification) { close() }
}

// MARK: Notch

struct NotchView: View {
    static let width: CGFloat = 460
    let session: SessionView, top: CGFloat
    let go: () -> Void
    var answer: (_ request: String, Answer) async -> Sent = { _, _ in .unfit }
    /// Only for one that would not go by itself.
    var putAway: (() -> Void)?

    var body: some View {
        let ink = Ink.night
        let request = session.request.flatMap { $0.fitsAlert ? $0 : nil }
        HStack(alignment: request == nil ? .center : .top, spacing: 14) {
            Image(nsImage: TentIcon.image(.waits)).renderingMode(.template).resizable().frame(width: 24, height: 24).foregroundStyle(ink.gold).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(session.name).fontWeight(.semibold)) \(Text(session.reason ?? "attend").foregroundStyle(ink.ink2))").lineLimit(1)
                if let ask = session.request?.questions.first?.text ?? session.ask { Text(ask).lineLimit(request == nil ? 2 : nil).fixedSize(horizontal: false, vertical: true) }
                if let request { AnswerForm(request: request, ink: ink, isBrief: true) { await answer(request.id, $0) }.padding(.top, 6) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(request == nil ? "Répondre" : "Voir", action: go).buttonStyle(Plain(ink: ink)).fixedSize()
            if let putAway { Button(action: putAway) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.ink2).frame(width: 24, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).padding(.leading, -8).accessibilityLabel("Fermer l’alerte") }
        }
        .font(.system(size: 13)).foregroundStyle(ink.ink)
        .padding(.horizontal, 22).padding(.top, top + 10).padding(.bottom, 16)
        .frame(width: Self.width)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
        .coordinateSpace(.named(PANEL))
    }
}

/// One alert at a time, for as long as was chosen, longer under the pointer.
@MainActor
final class Notch {
    static let heldMost = 60
    /// How long one stays without an answer; in turn, when others are due.
    static let shift = 8
    var time = AlertTime.usual { didSet { if time != oldValue, isUp, let current { draw(current) } } }
    var onGo: (SessionView) -> Void = { _ in }
    var onAnswer: (_ request: String, Answer) async -> Sent = { _, _ in .unfit }
    /// Its terminal is the one in front. Asked when the alert is due, not when it is queued.
    var isSeen: (String) async -> Bool = { _ in false }
    private lazy var panel: FloatingPanel = {
        let p = FloatingPanel(level: NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 3))
        // Only for its field, once clicked: the alert never takes the keys by itself.
        (p.takesKeys, p.becomesKeyOnlyIfNeeded) = (true, true)
        p.onCancel = { [weak self] in self?.next() }
        return p
    }()
    private var queue: [SessionView] = [], current: SessionView?
    /// `current` is on view, no longer only being looked at.
    /// Session id → the reading in which it was first missing.
    private var missing: [String: Double] = [:]
    private var isUp = false, turn: Task<Void, Never>?

    func add(_ session: SessionView) {
        missing[session.id] = nil
        // A second question of the same session takes the place of the first.
        if current?.id == session.id { return begin(session) }
        if let i = queue.firstIndex(where: { $0.id == session.id }) { queue[i] = session } else { queue.append(session) }
        if current == nil { next() }
    }

    /// What no longer waits is not announced, and an alert already answered goes. A reading that failed, a session in an unknown
    /// state or missing once say nothing of that: it would not come back.
    func keep(_ sessions: [SessionView]?, readAt: Double) {
        guard let sessions else { return }
        /// As it is now, as it was when that is not known, nil when it is over.
        func still(_ s: SessionView) -> SessionView? {
            guard let now = sessions.first(where: { $0.id == s.id }) else {
                if let first = missing[s.id], first != readAt { return nil }
                missing[s.id] = readAt
                return s
            }
            missing[s.id] = nil
            return now.state == .waits ? now : now.state == .unknown ? s : nil
        }
        queue = queue.compactMap(still)
        guard let current else { return missing = missing.filter { m in queue.contains { $0.id == m.key } } }
        guard let now = still(current) else { return next() }
        missing = missing.filter { m in m.key == current.id || queue.contains { $0.id == m.key } }
        let isOther = now.ask != current.ask || now.reason != current.reason || now.request != current.request
        self.current = now
        if isUp, isOther { draw(now) }
    }

    func clear() { queue = []; if current != nil { next() } }

    /// The quiet hours begin: one under the pointer or being typed in stays.
    func hush() { queue = []; if current != nil, !(isUp && isHeld) { next() } }

    private func next() {
        if queue.isEmpty { leave() } else { begin(queue.removeFirst()) }
    }

    private func begin(_ session: SessionView) {
        turn?.cancel()
        (current, isUp) = (session, false)
        turn = Task { [weak self] in
            let isSeen = await self?.isSeen(session.id) ?? true
            guard !Task.isCancelled, let self, let current else { return }
            if isSeen { return next() }
            present(current)
            await stay()
        }
    }

    private var isHeld: Bool { panel.frame.contains(NSEvent.mouseLocation) || panel.isKeyWindow }

    /// For as long as was chosen, a minute more under the pointer. Or until it is answered, put away, or its terminal comes in front:
    /// others that are due then take turns with it.
    private func stay() async {
        var shown = 0
        while true {
            // Asked of the pointer itself: a panel that goes or changes under it sends no word of it.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let current else { return }
            shown += 1
            if let seconds = time.seconds {
                if shown >= seconds + (isHeld ? Self.heldMost : 0) { return next() }
                continue
            }
            guard shown % Self.shift == 0, !isHeld else { continue }
            let isSeen = await isSeen(current.id)
            guard !Task.isCancelled else { return }
            if isSeen { return next() }
            if !queue.isEmpty, !isHeld, let now = self.current { queue.append(now); return next() }
        }
    }

    private func present(_ session: SessionView) {
        isUp = true
        panel.contentView = nil
        draw(session)
        NSApp.unhideWithoutActivation()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        fade(to: 1)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(session.name) \(session.reason ?? "attend"). \(session.ask ?? "")", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func leave() {
        turn?.cancel()
        (current, isUp) = (nil, false)
        fade(to: 0) { [weak self] in if let self, !isUp { panel.orderOut(nil) } }
    }

    private func fade(to alpha: CGFloat, _ done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = alpha } completionHandler: { MainActor.assumeIsolated { done() } }
    }

    private func draw(_ session: SessionView) {
        // The screen with a notch, else the one with the menu bar.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        let top = screen.safeAreaInsets.top
        let middle = if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, top > 0 { (left.maxX + right.minX) / 2 } else { screen.frame.midX }
        let view = NotchView(session: session, top: top, go: { [weak self] in self?.next(); self?.onGo(session) },
                             answer: { [weak self] in self?.next(); return await self?.onAnswer($0, $1) ?? .unfit },
                             putAway: time.seconds == nil ? { [weak self] in self?.next() } : nil)
        if let host = panel.contentView as? Hosting<NotchView> { host.rootView = view } else {
            let host = Hosting(rootView: view)
            // The notch is already counted in `top`.
            host.safeAreaRegions = []
            panel.contentView = host
        }
        let height = panel.contentView!.fittingSize.height
        panel.setFrame(NSRect(x: (middle - NotchView.width / 2).rounded(), y: screen.frame.maxY - height, width: NotchView.width, height: height), display: true)
    }
}
