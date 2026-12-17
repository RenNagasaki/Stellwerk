import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import Synchronization
import Testing

/// Real files, but every scan waits in `names(in:)` until the gate opens; counts scans and how many ran at once.
final class GatedTranscriptFiles: TranscriptFiles {
    private struct State {
        var scans = 0
        var inFlight = 0
        var maxInFlight = 0
    }

    private let state = Mutex(State())
    private let gate = NSCondition()
    nonisolated(unsafe) private var isOpen: Bool
    private let real = LocalTranscriptFiles()

    init(open: Bool) {
        isOpen = open
    }

    var scans: Int { state.withLock { $0.scans } }
    var inFlight: Int { state.withLock { $0.inFlight } }
    var maxInFlight: Int { state.withLock { $0.maxInFlight } }

    func open() {
        gate.lock()
        isOpen = true
        gate.broadcast()
        gate.unlock()
    }

    func identity(of path: String) -> TranscriptFileIdentity? { real.identity(of: path) }

    func read(_ path: String, identity: TranscriptFileIdentity, from offset: UInt64, maxBytes: Int) -> Data? {
        real.read(path, identity: identity, from: offset, maxBytes: maxBytes)
    }

    func names(in directory: String) -> [String] {
        state.withLock { state in
            state.scans += 1
            state.inFlight += 1
            state.maxInFlight = max(state.maxInFlight, state.inFlight)
        }
        gate.lock()
        while !isOpen {
            gate.wait()
        }
        gate.unlock()
        state.withLock { $0.inFlight -= 1 }
        return real.names(in: directory)
    }
}

/// A conversation's transcript folder: `<name>.jsonl` and `<name>/subagents/`.
struct TranscriptFolder {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("stw-usage-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func main(_ name: String = "conv") -> String { root.appendingPathComponent(name + ".jsonl").path }

    func write(_ path: String, _ text: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    func append(_ path: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    func subagent(_ id: String, of name: String = "conv") -> String {
        root.appendingPathComponent("\(name)/subagents/agent-\(id).jsonl").path
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    static func line(_ id: String, input: Int = 0, output: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0) -> String {
        "{\"type\":\"assistant\",\"message\":{\"id\":\"\(id)\",\"usage\":{\"input_tokens\":\(input),"
            + "\"cache_creation_input_tokens\":\(cacheWrite),\"cache_read_input_tokens\":\(cacheRead),"
            + "\"output_tokens\":\(output)}}}\n"
    }
}

@Suite("Usage service: coalescing, concurrency, tick")
@MainActor
struct UsageServiceTests {
    @Test("three triggers during one scan leave exactly one follow-up scan")
    func coalescesTriggers() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("a", input: 5))
        let files = GatedTranscriptFiles(open: false)
        let service = UsageService(makeScanner: { TranscriptScanner(files: files) }, sleep: ManualSleeper().sleep, targets: { [] })
        service.trigger("s", transcriptPath: folder.main())
        try await waitUntil("first scan running") { files.inFlight == 1 }
        for _ in 0..<3 {
            service.trigger("s", transcriptPath: folder.main())
        }
        files.open()
        try await waitUntil("scans done") { service.running.isEmpty && service.queued.isEmpty && files.scans == 2 }
        #expect(files.scans == 2)
        #expect(service.usages["s"]?.combined == TokenUsage(input: 5, output: 0, cacheWrite: 0, cacheRead: 0))
    }

    @Test("three sessions: at most two scans run at once, the third waits in the queue")
    func limitsConcurrency() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        for name in ["a", "b", "c"] {
            try folder.write(folder.main(name), TranscriptFolder.line(name, output: 3))
        }
        let files = GatedTranscriptFiles(open: false)
        let service = UsageService(makeScanner: { TranscriptScanner(files: files) }, sleep: ManualSleeper().sleep, targets: { [] })
        for name in ["a", "b", "c"] {
            service.trigger(name, transcriptPath: folder.main(name))
        }
        try await waitUntil("two scans running") { files.inFlight == 2 }
        #expect(service.queued == ["c"])
        files.open()
        try await waitUntil("all scanned") { service.usages.count == 3 }
        #expect(files.maxInFlight == 2)
        #expect(service.usages["c"]?.combined.output == 3)
    }

    @Test("the tick rescans live targets: a subagent writing while the status line is quiet is counted")
    func tickCountsGrowingSubagent() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("m", input: 10, output: 2))
        let sleeper = ManualSleeper()
        let path = folder.main()
        let service = UsageService(
            makeScanner: { TranscriptScanner(files: LocalTranscriptFiles()) },
            sleep: sleeper.sleep,
            targets: { [UsageService.Target(token: "s", transcriptPath: path)] }
        )
        service.start()
        defer { service.stop() }
        service.trigger("s", transcriptPath: path)
        try await waitUntil("main counted") { service.usages["s"] != nil }
        try folder.write(folder.subagent("x1"), TranscriptFolder.line("x", output: 40, cacheRead: 700))
        try await waitUntil("tick waiting") { sleeper.waiting == 1 }
        sleeper.fire()
        try await waitUntil("subagent counted") { service.usages["s"]?.subagentCount == 1 }
        #expect(service.usages["s"] == ConversationUsage(
            main: TokenUsage(input: 10, output: 2, cacheWrite: 0, cacheRead: 0),
            subagents: TokenUsage(input: 0, output: 40, cacheWrite: 0, cacheRead: 700),
            subagentCount: 1
        ))
        #expect(service.usages["s"]?.combined.total == 752)
    }

    @Test("forget during a running scan drops its late result")
    func forgetDropsLateResult() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("a", input: 5))
        let files = GatedTranscriptFiles(open: false)
        let service = UsageService(makeScanner: { TranscriptScanner(files: files) }, sleep: ManualSleeper().sleep, targets: { [] })
        service.trigger("s", transcriptPath: folder.main())
        try await waitUntil("scan running") { files.inFlight == 1 }
        service.forget("s")
        files.open()
        try await waitUntil("scan finished") { service.running.isEmpty }
        #expect(service.usages["s"] == nil)
    }

    @Test("the same path continues incrementally; another path drops the figure at once")
    func pathChange() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("a", input: 5))
        let service = UsageService(
            makeScanner: { TranscriptScanner(files: LocalTranscriptFiles()) }, sleep: ManualSleeper().sleep, targets: { [] }
        )
        service.trigger("s", transcriptPath: folder.main())
        try await waitUntil("counted") { service.usages["s"] != nil }
        try folder.append(folder.main(), TranscriptFolder.line("b", input: 7))
        service.trigger("s", transcriptPath: folder.main())
        try await waitUntil("delta counted") { service.usages["s"]?.combined.input == 12 }
        service.trigger("s", transcriptPath: folder.main("cleared"))
        #expect(service.usages["s"] == nil)
        try await waitUntil("scan of the new path done") { service.running.isEmpty }
        #expect(service.usages["s"] == nil)
    }
}

@Suite("Session usage in the app")
@MainActor
struct UsageAppTests {
    private static let locale = Locale(identifier: "en_US")

    @Test("the summary counts main and subagent transcripts; the header help names the split")
    func summaryAndTooltip() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("m", input: 1200, output: 300, cacheWrite: 5000, cacheRead: 40000))
        try folder.write(folder.subagent("x1"), TranscriptFolder.line("x", input: 100, output: 900, cacheWrite: 2000, cacheRead: 0))
        try await withHarness(live: true) { h in
            let token = try await h.newSession("a")
            let before = h.model.summary(of: try #require(h.model.session(token)))
            #expect(before.tokens == nil)
            #expect(h.model.usageHelp(of: before) == nil)
            try h.routeTranscript(token, folder.main(), contextUsed: 13)
            let session = try #require(h.model.session(token))
            try await waitUntil("usage counted") { h.model.summary(of: session).tokens != nil }
            let summary = h.model.summary(of: session)
            #expect(summary.tokens == 49_500)
            #expect(summary.usage?.subagentCount == 1)
            #expect(h.model.usageHelp(of: summary) != nil)
            var settings = h.model.workspace.state.settings
            settings.showTokens = false
            h.model.saveSettings(settings)
            #expect(h.model.usageHelp(of: h.model.summary(of: session)) == nil)
            settings.showTokens = true
            h.model.saveSettings(settings)
            let help = L10n.$bundle.withValue(AccessibilityLabelTests.english) {
                UsagePresentation.tooltip(usage: summary.usage, contextUsedPercentage: summary.contextUsedPercentage, locale: Self.locale)
            }
            let format = { (count: Int) in MetricsFormat.tokens(count, locale: Self.locale) }
            #expect(help == [
                "Main conversation: \(format(46_500))",
                "Subagents (1): \(format(3_000))",
                "Input: \(format(1_300))",
                "Output: \(format(1_200))",
                "Cache write: \(format(7_000))",
                "Cache read: \(format(40_000))",
                "Context fill: 13%",
            ].joined(separator: "\n"))
        }
    }

    @Test("no figure and no help before the transcript has usage; the context line is left out at 0")
    func nothingBeforeUsage() {
        L10n.$bundle.withValue(AccessibilityLabelTests.english) {
            #expect(UsagePresentation.tooltip(usage: nil, contextUsedPercentage: nil, locale: Self.locale) == nil)
            #expect(UsagePresentation.tooltip(usage: nil, contextUsedPercentage: 0, locale: Self.locale) == nil)
            #expect(UsagePresentation.tooltip(usage: nil, contextUsedPercentage: 40, locale: Self.locale) == "Context fill: 40%")
        }
    }

    @Test("/clear switches the transcript: the figure restarts from the new file")
    func clearRestarts() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("m", input: 500))
        try await withHarness(live: true) { h in
            let token = try await h.newSession("a")
            let session = try #require(h.model.session(token))
            try h.routeTranscript(token, folder.main())
            try await waitUntil("counted") { h.model.summary(of: session).tokens == 500 }
            try h.routeTranscript(token, folder.main("cleared"))
            #expect(h.model.summary(of: session).tokens == nil)
            try folder.write(folder.main("cleared"), TranscriptFolder.line("n", output: 8))
            try h.routeTranscript(token, folder.main("cleared"))
            try await waitUntil("new conversation counted") { h.model.summary(of: session).tokens == 8 }
        }
    }

    @Test("a live tick counts appended lines, an exit gets one final scan, later ticks leave the ended session alone; the figure stays after the exit and through Resume until a new status line")
    func exitAndResume() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("m", input: 100))
        try await withHarness(live: true) { h in
            let (token, pid) = try await h.startPrompted("a")
            let session = try #require(h.model.session(token))
            try h.routeTranscript(token, folder.main())
            try await waitUntil("counted") { h.model.summary(of: session).tokens == 100 }
            try folder.append(folder.main(), TranscriptFolder.line("late", input: 20))
            try await waitUntil("tick waiting") { h.usageSleeper.waiting == 1 }
            h.usageSleeper.fire()
            try await waitUntil("live tick counted") { h.model.summary(of: session).tokens == 120 }
            try folder.append(folder.main(), TranscriptFolder.line("at-exit", input: 30))
            h.exitCleanly(pid)
            try await h.waitEnded(token)
            try await waitUntil("tick waiting") { h.usageSleeper.waiting == 1 }
            h.usageSleeper.fire()
            try await waitUntil("final scan") {
                h.model.summary(of: session).tokens == 150 && h.usageSleeper.waiting == 1
                    && h.model.usage.running.isEmpty && h.model.usage.queued.isEmpty
            }
            try folder.append(folder.main(), TranscriptFolder.line("after", input: 3))
            try await waitUntil("tick waiting") { h.usageSleeper.waiting == 1 }
            h.usageSleeper.fire()
            try await waitUntil("tick done") {
                h.usageSleeper.waiting == 1 && h.model.usage.running.isEmpty && h.model.usage.queued.isEmpty
            }
            #expect(h.model.summary(of: session).tokens == 150)
            #expect(session.resumeAction == .resume)
            h.model.resume(token)
            try await h.waitStarts("a", count: 2)
            #expect(h.model.summary(of: session).tokens != nil)
            try h.routeTranscript(token, folder.main())
            try await waitUntil("resumed conversation counted") { h.model.summary(of: session).tokens == 153 }
        }
    }

    @Test("Restart drops the figure at once")
    func restartClears() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("m", input: 100))
        try await withHarness(live: true) { h in
            let (token, pid) = try await h.startPrompted("a")
            let session = try #require(h.model.session(token))
            try h.routeTranscript(token, folder.main())
            try await waitUntil("counted") { h.model.summary(of: session).tokens == 100 }
            h.route(token, .sessionStart(source: "clear"), sessionID: "cleared-id")
            kill(pid, SIGKILL)
            try await h.waitEnded(token)
            #expect(session.resumeAction == .restart)
            h.model.resume(token)
            #expect(h.model.summary(of: session).tokens == nil)
            try await h.waitStarts("a", count: 2)
            try await h.waitSessionStart(token)
            try await waitUntil("usage idle") { h.model.usage.running.isEmpty && h.model.usage.queued.isEmpty }
            #expect(h.model.summary(of: session).tokens == nil)
        }
    }

    @Test("closing a session forgets its usage")
    func closeForgets() async throws {
        let folder = try TranscriptFolder()
        defer { folder.remove() }
        try folder.write(folder.main(), TranscriptFolder.line("m", input: 100))
        try await withHarness(live: true) { h in
            let token = try await h.newSession("a")
            let session = try #require(h.model.session(token))
            try h.routeTranscript(token, folder.main())
            try await waitUntil("counted") { h.model.summary(of: session).tokens == 100 }
            h.model.close(token)
            #expect(h.model.usage.usages[token] == nil)
        }
    }
}
