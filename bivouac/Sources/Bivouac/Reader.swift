// When to read, and how old the last reading is. Knows nothing of what is read.
import AppKit
import CoreServices
import BivouacCore

@MainActor
final class Reader {
    static let period: TimeInterval = 15, tooOld: Duration = .seconds(60)
    /// Between two reads asked by the folder: a chatty folder must not run `claude` in a loop.
    static let eventGap: Duration = .seconds(2)

    /// `isNew`: a reading has just come in. Otherwise only time has passed.
    var onChange: (_ isNew: Bool) -> Void = { _ in }
    var isFull = false
    /// Asked at each reading: a choice counts from the next one.
    var preferences: () -> Preferences = { Preferences() }
    private(set) var last: Reading?

    private let source: any SessionSource
    // Continuous: it counts sleep, and a clock set back cannot make a reading young again.
    private let clock = ContinuousClock()
    private var lastAt: ContinuousClock.Instant?, goodAt: ContinuousClock.Instant?, startedAt: ContinuousClock.Instant?
    private var isReading = false, isAskedAgain = false, isDebouncing = false
    private var timers: [any DispatchSourceTimer] = [], stream: FSEventStreamRef?, activity: (any NSObjectProtocol)?

    init(_ source: any SessionSource) { self.source = source }

    /// The sessions were read less than a minute ago: the scene too still shows them.
    var isFresh: Bool { goodAt.map { clock.now - $0 <= Self.tooOld } ?? false }

    /// How long ago `last` came in, sleep included, whether or not the sessions could be read.
    var age: Duration { lastAt.map { clock.now - $0 } ?? .zero }

    /// What the icon says now.
    var overall: Overall { isFresh ? last?.overall ?? .unknown : .unknown }

    /// Why it is unknown, in words.
    var why: String? {
        guard overall == .unknown else { return nil }
        guard let last else { return "aucune lecture pour l’instant" }
        if let why = last.scene.unknownWhy { return why }
        if !isFresh { return "dernière lecture il y a plus d’une minute" }
        return "une session au moins n’est pas comprise"
    }

    func start(watching folder: URL?) {
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Lecture des sessions")
        every(Self.period) { [weak self] in self?.read() }
        // The icon ages on its own, whatever the reads do.
        every(5) { [weak self] in self?.onChange(false) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange(false); self?.read() }
        }
        if let folder { watch(folder) }
        read()
    }

    /// At most one read runs; one asked meanwhile starts right after.
    func read() {
        guard !isReading else { isAskedAgain = true; return }
        isReading = true
        let began = clock.now, full = isFull
        startedAt = began
        Task {
            await source.use(preferences())
            let reading = await source.read(full: full)
            isReading = false
            (last, lastAt) = (reading, clock.now)
            if reading.scene.sessions != nil { goodAt = began }
            onChange(true)
            if isAskedAgain { isAskedAgain = false; read() }
        }
    }

    func setTask(id: String, done: Bool) {
        Task { await source.setTask(id: id, done: done); read() }
    }

    // A choice made during a reading counts for a click all the same.
    func claude() async -> String? { await source.use(preferences()); return await source.claude() }
    func target(for session: String) async -> Target { await source.target(for: session) }
    func start(_ task: String, in folder: String?) async -> Start { await source.use(preferences()); return await source.start(task, in: folder) }
    func asNow(_ session: String) async -> (session: SessionView, readAt: Double)? { await source.asNow(session) }
    func pretend(answered request: String) async { await source.pretend(answered: request); read() }

    private func every(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + seconds, repeating: seconds, leeway: .milliseconds(500))
        timer.setEventHandler { MainActor.assumeIsolated(body) }
        timer.resume()
        timers.append(timer)
    }

    private func watch(_ folder: URL) {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let reader = Unmanaged<Reader>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { reader.folderChanged() }
        }
        // The app keeps its reader for life, so the stream is never torn down.
        guard let stream = FSEventStreamCreate(nil, callback, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func folderChanged() {
        guard !isDebouncing else { return }
        isDebouncing = true
        var delay: Duration = .milliseconds(500)
        if let startedAt { delay = max(delay, Self.eventGap - (clock.now - startedAt)) }
        Task {
            try? await Task.sleep(for: delay)
            isDebouncing = false
            read()
        }
    }
}
