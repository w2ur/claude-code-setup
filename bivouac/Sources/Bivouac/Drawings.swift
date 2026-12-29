// Drawings made outside the app's life, by launch argument: the contact sheet and the app icon.
import AppKit
import SwiftUI
import BivouacCore

@MainActor
enum Drawings {
    /// Runs the drawing asked for, if any. Returns the exit code, or nil to start the app.
    static func run(_ args: [String]) -> Int32? {
        if let i = args.firstIndex(of: "--icones"), i + 1 < args.count { return save(sheet(), args[i + 1]) }
        if let i = args.firstIndex(of: "--panneaux"), i + 1 < args.count { return panels(args[i + 1]) }
        if let i = args.firstIndex(of: "--reglages"), i + 1 < args.count { return settings(args[i + 1]) }
        if let i = args.firstIndex(of: "--iconset"), i + 1 < args.count {
            let dir = args[i + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for pt in [16, 32, 128, 256, 512] {
                for scale in [1, 2] {
                    let code = save(appIcon(pt * scale), "\(dir)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png")
                    if code != 0 { return code }
                }
            }
            return 0
        }
        return nil
    }

    private static func save(_ rep: NSBitmapImageRep, _ path: String) -> Int32 {
        do {
            guard let data = rep.representation(using: .png, properties: [:]) else { return 2 }
            try data.write(to: URL(fileURLWithPath: path))
            return 0
        } catch { FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8)); return 2 }
    }

    private static func bitmap(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        body(g.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // MARK: Bubble and alert, on invented sessions

    private static func panels(_ dir: String) -> Int32 {
        let hour = 3_600_000.0, now = epochNow()
        func s(_ n: Int, _ name: String, _ state: SessionState, ask: String? = nil, request: RequestView? = nil) -> SessionView {
            var one = SessionView(id: "\(n)", name: name, folder: "atlas", state: state, sinceMs: 240_000, reason: state == .waits ? "attend une \(ask == nil ? "autorisation" : "réponse")" : nil, ask: ask)
            one.request = request
            return one
        }
        let short = [s(1, "Relire la traduction", .waits, ask: "Je garde le titre d’origine ?"), s(2, "Trier les photos", .works), s(3, "Plan du jardin", .works), s(4, "a", .rests), s(5, "b", .rests)]
        let long = [s(1, "Un nom de session vraiment très long, comme il en arrive parfois", .waits, ask: String(repeating: "Je garde les deux colonnes, ou je les réunis en une seule ? ", count: 4)),
                    s(2, "Grille", .waits), s(3, "Index", .waits), s(4, "Tri", .waits), s(5, "Service", .unknown)] + (6..<12).map { s($0, "Tâche \($0)", .works) }
        let choice = RequestView(id: "q", questions: [AskQuestion(text: "Je garde le titre d’origine ?", options: [AskOption(label: "Le garder (conseillé)", detail: "Le lecteur retrouve le livre."), AskOption(label: "Le traduire", detail: "Plus clair, mais il existe déjà une autre traduction.")])], folder: "/w")
        let run = RequestView(id: "p", tool: "Bash", fields: [AskField(name: "commande", value: "make cartes && ls sorties/"), AskField(name: "description", value: "Dessine les cartes")], folder: "/ailleurs/atlas")
        let several = RequestView(id: "s", questions: choice.questions + [AskQuestion(text: "Quel papier ?", options: [], isMulti: true)], folder: "/w")
        let asks = [s(1, "Relire la traduction", .waits, ask: "Je garde le titre d’origine ?", request: choice), s(2, "Grille", .waits, request: run), s(3, "Index", .waits, ask: "Quel papier ?", request: several), s(4, "Plan du jardin", .works)]
        func scene(_ all: [SessionView]?, absent: [Place]) -> SceneState {
            // On another Mac: neither the limits, nor the tasks.
            if !absent.isEmpty { return SceneState(readAt: now, sessions: all, unknownWhy: nil, limits: nil, tasks: nil, unreadableTasks: 0, portrait: nil, pitches: [:], absent: absent) }
            return SceneState(readAt: now, sessions: all, unknownWhy: nil, limits: all == nil ? nil : LimitsView(readMsAgo: 0, isOld: false, five: LimitView(percent: 42, resetsInMs: 2 * hour), week: LimitView(percent: 59, resetsInMs: 70 * hour)),
                       tasks: [TaskView(id: "a", text: "a", who: "toi", due: "23 déc.")], unreadableTasks: 0, portrait: nil, pitches: [:])
        }
        func draw(_ view: some View, _ name: String) -> Int32 {
            // Through a real view: ImageRenderer cannot draw a text field.
            let host = NSHostingView(rootView: view.padding(20).background(Color.gray))
            host.safeAreaRegions = []
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 2 }
            rep.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: rep)
            return save(rep, "\(dir)/\(name).png")
        }
        func bubble(_ all: [SessionView]?, full: Bool = true, asked: String? = nil, absent: [Place] = []) -> BubbleView {
            BubbleView(summary: Summary(scene(all, absent: absent), isFresh: true, isFull: full, why: "claude agents n’a pas répondu en 20 s", now: now), arrowX: 256, key: "⌃⌥B", go: { _ in }, open: {}, settings: {}, asked: asked)
        }
        let other: [Place] = [.limits, .tasks, .portrait]
        func notch(_ one: SessionView) -> NotchView { NotchView(session: one, top: 32, go: {}) }
        return [draw(bubble(short).environment(\.colorScheme, .dark), "bulle"), draw(bubble(short).environment(\.colorScheme, .light), "bulle-jour"),
                draw(bubble(long).environment(\.colorScheme, .dark), "bulle-pleine"), draw(bubble(nil, full: false).environment(\.colorScheme, .dark), "bulle-inconnu"),
                draw(notch(short[0]), "encoche"), draw(notch(long[0]), "encoche-longue"), draw(notch(long[1]), "encoche-autorisation"), draw(notch(asks[0]), "encoche-choix"), draw(notch(asks[1]), "encoche-permis"),
                draw(bubble(asks).environment(\.colorScheme, .dark), "bulle-choix"), draw(bubble(asks, asked: "2").environment(\.colorScheme, .light), "bulle-permis"),
                draw(bubble(short, absent: other).environment(\.colorScheme, .dark), "bulle-ailleurs"), draw(bubble(short, absent: other).environment(\.colorScheme, .light), "bulle-ailleurs-jour"),
                draw(bubble([], absent: other).environment(\.colorScheme, .dark), "bulle-ailleurs-premiere"), draw(bubble(nil, full: false, absent: other).environment(\.colorScheme, .dark), "bulle-ailleurs-inconnu")].max()!
    }

    // MARK: Réglages, as a demo sees them, in their real window, never on view

    private static func settings(_ dir: String) -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        var code: Int32 = 0
        for isLight in [false, true] {
            let choices = Settings(LaunchOptions(["", "--demo", "calme", "--apparence", isLight ? "clair" : "sombre"]))
            choices.look()
            let owner = SettingsWindow(choices), window = owner.make()
            defer { withExtendedLifetime(owner) {} } // the window only holds it weakly
            for (i, tab) in SettingsPane.Tab.allCases.enumerated() {
                (window.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = i
                RunLoop.main.run(until: Date() + 0.6)
                guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 2 }
                window.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
                code = max(code, save(rep, "\(dir)/reglages-\(tab)-\(isLight ? "clair" : "sombre").png"))
            }
        }
        return code
    }

    // MARK: Contact sheet

    private static func tinted(_ state: Overall, scale: Int, ink: NSColor) -> CGImage {
        let px = 18 * scale
        return bitmap(px, px) { ctx in
            let r = CGRect(x: 0, y: 0, width: px, height: px)
            TentIcon.image(state).draw(in: r)
            ctx.setBlendMode(.sourceIn)
            ctx.setFillColor(ink.cgColor)
            ctx.fill(r)
        }.cgImage!
    }

    static func sheet() -> NSBitmapImageRep {
        let states: [(Overall, String)] = [(.calm, "calme"), (.works, "travaille"), (.waits, "attend"), (.unknown, "inconnu")]
        let cell = 360, bar = 330, w = cell * 4 + 40, h = bar * 2
        return bitmap(w, h) { ctx in
            for (row, dark) in [true, false].enumerated() {
                let y = CGFloat(h - bar * (row + 1)), ink: NSColor = dark ? .white : NSColor(white: 0.08, alpha: 1)
                ctx.setFillColor(dark ? CGColor(gray: 0.13, alpha: 1) : CGColor(gray: 0.91, alpha: 1))
                ctx.fill(CGRect(x: 0, y: y, width: CGFloat(w), height: CGFloat(bar)))
                for (i, (state, name)) in states.enumerated() {
                    let x = CGFloat(i * cell + 30), one = tinted(state, scale: 1, ink: ink), two = tinted(state, scale: 2, ink: ink)
                    ctx.interpolationQuality = .none
                    ctx.draw(two, in: CGRect(x: x, y: y + 60, width: 180, height: 180))
                    ctx.draw(one, in: CGRect(x: x + 196, y: y + 60, width: 108, height: 108))
                    ctx.draw(two, in: CGRect(x: x + 196, y: y + 196, width: 36, height: 36))
                    ctx.draw(one, in: CGRect(x: x + 254, y: y + 205, width: 18, height: 18))
                    let at: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: ink]
                    (name as NSString).draw(at: NSPoint(x: x, y: y + 270), withAttributes: at)
                    let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: ink.withAlphaComponent(0.6)]
                    ("2x, ×5" as NSString).draw(at: NSPoint(x: x, y: y + 34), withAttributes: small)
                    ("1x, ×6" as NSString).draw(at: NSPoint(x: x + 196, y: y + 34), withAttributes: small)
                    ("2x et 1x, taille réelle" as NSString).draw(at: NSPoint(x: x + 196, y: y + 240), withAttributes: small)
                }
            }
        }
    }

    // MARK: App icon

    /// A lit tent in the dark: black, one gold light.
    static func appIcon(_ px: Int) -> NSBitmapImageRep {
        bitmap(px, px) { ctx in
            let k = CGFloat(px) / 1024
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: 0, y: 1024)
            ctx.scaleBy(x: 1, y: -1)
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            func c(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
                CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, a])!
            }
            func ramp(_ colors: [CGColor], _ at: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: at)! }
            func shape(_ p: [(CGFloat, CGFloat)]) -> CGPath {
                let path = CGMutablePath(); path.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); path.closeSubpath(); return path
            }
            func fill(_ path: CGPath, _ body: () -> Void) { ctx.saveGState(); ctx.addPath(path); ctx.clip(); body(); ctx.restoreGState() }
            let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

            let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
            fill(plate) {
                // Night, then the ground.
                ctx.drawLinearGradient(ramp([c(0x070707), c(0x2A2A29)], [0, 1]), start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 700), options: all)
                fill(CGPath(rect: CGRect(x: 100, y: 690, width: 824, height: 234), transform: nil)) {
                    ctx.drawLinearGradient(ramp([c(0x1B1A18), c(0x050505)], [0, 1]), start: CGPoint(x: 0, y: 690), end: CGPoint(x: 0, y: 924), options: all)
                }
                // The light falls out of the door, on the ground only.
                fill(CGPath(rect: CGRect(x: 100, y: 690, width: 824, height: 234), transform: nil)) {
                    ctx.translateBy(x: 400, y: 735)
                    ctx.scaleBy(x: 1, y: 0.42)
                    ctx.drawRadialGradient(ramp([c(0xECC68B, 0.75), c(0xB98A4A, 0.28), c(0xB98A4A, 0)], [0, 0.45, 1]), startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 330, options: [])
                }
                // The long side, lit through the cloth.
                let side = shape([(396, 292), (668, 318), (838, 690), (596, 752)])
                fill(side) {
                    ctx.drawLinearGradient(ramp([c(0x6B5434), c(0x2C2519), c(0x121110)], [0, 0.5, 1]), start: CGPoint(x: 430, y: 600), end: CGPoint(x: 800, y: 500), options: all)
                    ctx.drawRadialGradient(ramp([c(0xF4D49C, 0.55), c(0xE0B270, 0.2), c(0xE0B270, 0)], [0, 0.45, 1]), startCenter: CGPoint(x: 530, y: 640), startRadius: 0, endCenter: CGPoint(x: 530, y: 640), endRadius: 300, options: [])
                }
                // The front, darker, so that the open door is the only light.
                fill(shape([(396, 292), (596, 752), (186, 752)])) {
                    ctx.drawLinearGradient(ramp([c(0x3A3022), c(0x15120E)], [0, 1]), start: CGPoint(x: 400, y: 330), end: CGPoint(x: 380, y: 760), options: all)
                }
                let door = shape([(394, 430), (490, 752), (298, 752)])
                fill(door) {
                    ctx.drawRadialGradient(ramp([c(0xFFF3D6), c(0xF6D79C), c(0xD9A75C)], [0, 0.45, 1]), startCenter: CGPoint(x: 394, y: 690), startRadius: 0, endCenter: CGPoint(x: 394, y: 690), endRadius: 260, options: all)
                }
            }
        }
    }
}
