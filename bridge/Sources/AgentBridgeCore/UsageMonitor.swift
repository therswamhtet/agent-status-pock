import Foundation
import AgentBridgeModels
import Darwin

// MARK: - Monitor

/// Locked container so a background query can hand its result back safely.
private final class ValueBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: UsageInfo?

    func set(_ value: UsageInfo?) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    func get() -> UsageInfo? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// Keeps a Codex quota reading available for the Touch Bar.
///
/// Two independent sources:
///
/// 1. **Session snapshots** — every Codex run records the official
///    `rate_limits` payload into `~/.codex/sessions/<Y>/<M>/<D>/*.jsonl`.
///    Compare the latest observations in recently modified session files.
/// 2. **Live account query** — `codex app-server --stdio` plus the
///    `account/rateLimits/read` JSON-RPC method. Authoritative and current,
///    but needs network access to the account backend, so it is attempted
///    at a slower cadence and always falls back to (1) on failure.
public final class UsageMonitor: @unchecked Sendable {

    private let preferences: UserDefaults
    var enabled: Bool {
        preferences.object(forKey: "usageEnabled") == nil || preferences.bool(forKey: "usageEnabled")
    }

    public init(preferences: UserDefaults = UserDefaults(suiteName: "com.touchbar.agentstatus") ?? .standard) {
        self.preferences = preferences
    }

    private let lock = NSLock()
    private var cached: UsageInfo?

    private let stateQueue = DispatchQueue(label: "com.touchbar.agentbridge.usage")
    private var timer: DispatchSourceTimer?
    private var lastLiveAttempt: TimeInterval?

    /// How often the local snapshot is re-read.
    private let scanInterval: TimeInterval = 120
    /// Minimum spacing between authoritative live queries.
    private let liveInterval: TimeInterval = 600
    /// Hard ceiling for one live query.
    private let liveTimeout: TimeInterval = 12
    /// A reading older than this is reported as stale (the widget dims it).
    private let staleAfter: TimeInterval = 180

    private var codexBinaryPath: String?
    private var didResolveBinary = false
    /// Invoked after a new reading is stored. Must not re-enter UsageMonitor.
    public var onStateChange: (() -> Void)?

    // MARK: Lifecycle

    public func start() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.refresh()
            let timer = DispatchSource.makeTimerSource(queue: self.stateQueue)
            timer.schedule(
                deadline: .now() + self.scanInterval,
                repeating: self.scanInterval,
                leeway: .seconds(5)
            )
            timer.setEventHandler { [weak self] in self?.refresh() }
            timer.resume()
            self.timer = timer
        }
    }

    public func snapshot() -> UsageInfo? {
        guard enabled else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let cached else { return nil }
        let now = Date().timeIntervalSince1970
        var info = cached.rolledOver(now: now)
        info.stale = now - info.fetchedAt > staleAfter
        return info
    }

    // MARK: Refresh

    func beginLiveAttempt(at now: TimeInterval) -> Bool {
        guard enabled else { return false }
        if let lastLiveAttempt, now - lastLiveAttempt < liveInterval { return false }
        lastLiveAttempt = now
        return true
    }

    private func refresh() {
        guard enabled else {
            lock.lock()
            cached = nil
            lock.unlock()
            return
        }
        let now = Date().timeIntervalSince1970

        if beginLiveAttempt(at: now), let live = queryLive() {
            store(live)
            return
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        if enabled, let recorded = readSessionSnapshot(in: root, now: Date()) {
            store(recorded)
        }
    }

    /// Keeps the reading that describes the most recent observation. The
    /// latest local snapshot is usually fresher than the last live query
    /// while Codex is in use, and vice versa while it is idle, so the two
    /// sources are ordered by when their number was observed rather than by
    /// which one produced it.
    private func store(_ info: UsageInfo) {
        lock.lock()
        let accepted: Bool
        if let existing = cached, existing.fetchedAt >= info.fetchedAt {
            accepted = false
        } else {
            cached = info
            accepted = true
        }
        lock.unlock()
        if accepted {
            onStateChange?()
        }
    }

    // MARK: Live query

    private func queryLive() -> UsageInfo? {
        guard let binary = resolvedCodexBinary() else { return nil }
        let box = ValueBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            box.set(self?.performRateLimitQuery(binary: binary))
            done.signal()
        }
        // The worker enforces its own timeout by killing the child, which
        // closes the pipe and lets the read loop finish, so this wait is
        // only a second safety net.
        if done.wait(timeout: .now() + liveTimeout + 5) == .timedOut { return nil }
        return box.get()
    }

    private func performRateLimitQuery(binary: String) -> UsageInfo? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server", "--stdio"]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        // Discard stderr: leaving an unread pipe here would fill its buffer
        // and stall the child mid-handshake.
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        // Watchdog: terminating the child closes stdout, ending the read loop.
        DispatchQueue.global().asyncAfter(deadline: .now() + liveTimeout) {
            self.terminate(process)
        }

        let output = stdoutPipe.fileHandleForReading
        let input = stdinPipe.fileHandleForWriting

        func send(_ payload: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
            var line = data
            line.append(0x0A)
            try? input.write(contentsOf: line)
        }

        send([
            "method": "initialize",
            "id": 0,
            "params": [
                "clientInfo": [
                    "name": "agentbridge",
                    "title": "AgentBridge",
                    "version": "1.0.0",
                ],
            ],
        ])

        var buffer = Data()
        var result: UsageInfo?
        var finished = false

        while !finished {
            let chunk = output.availableData
            if chunk.isEmpty { break }  // EOF
            buffer.append(chunk)

            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)

                guard let object = try? JSONSerialization.jsonObject(with: lineData),
                      let message = object as? [String: Any],
                      let id = message["id"] as? Int
                else { continue }

                if id == 0 {
                    guard message["error"] == nil else {
                        finished = true
                        break
                    }
                    send(["method": "initialized", "params": [:]])
                    send(["method": "account/rateLimits/read", "id": 1])
                } else if id == 1 {
                    if let payload = message["result"] as? [String: Any] {
                        result = usage(fromLive: payload)
                    }
                    finished = true
                    break
                }
            }
        }

        terminate(process)
        return result
    }

    private func terminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    func usage(fromLive payload: [String: Any]) -> UsageInfo? {
        let byID = payload["rateLimitsByLimitId"] as? [String: Any]
        let limit = (byID?["codex"] as? [String: Any]) ?? (payload["rateLimits"] as? [String: Any])
        guard let limit else { return nil }
        return weekly(limit, live: true, fetchedAt: Date().timeIntervalSince1970)
    }

    // MARK: Session snapshot

    func readSessionSnapshot(in root: URL, now: Date) -> UsageInfo? {
        let calendar = Calendar(identifier: .gregorian)
        let manager = FileManager.default
        var files: [(url: URL, modified: Date)] = []
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else { continue }
            let directory = root
                .appendingPathComponent(String(format: "%04d", year))
                .appendingPathComponent(String(format: "%02d", month))
                .appendingPathComponent(String(format: "%02d", dayOfMonth))

            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            guard let urls = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { continue }
            for url in urls where url.pathExtension == "jsonl" {
                guard let attrs = try? url.resourceValues(forKeys: keys), attrs.isRegularFile == true,
                      attrs.isSymbolicLink != true, let modified = attrs.contentModificationDate else { continue }
                files.append((url, modified))
            }
        }
        var newest: UsageInfo?
        for file in files.sorted(by: { $0.modified > $1.modified }).prefix(21) {
            let modified = file.modified.timeIntervalSince1970
            if let newest, modified < newest.fetchedAt { break }
            if let info = usageFromSessionFile(file.url, fallbackObservedAt: modified),
               info.fetchedAt > (newest?.fetchedAt ?? 0) {
                newest = info
            }
        }
        return newest
    }

    private func usageFromSessionFile(_ url: URL, fallbackObservedAt: TimeInterval) -> UsageInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // The quota payload is appended as sessions progress, so the tail is
        // where the freshest reading lives.
        let maxBytes: UInt64 = 512 * 1024
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > maxBytes ? size - maxBytes : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }

        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        for line in lines.reversed() {
            guard let text = String(data: line, encoding: .utf8),
                  text.contains("\"rate_limits\"") else { continue }
            guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
                  let limits = findRateLimits(in: object) else { continue }
            let observedAt = Self.observedAt(from: object, fallback: fallbackObservedAt)
            if let info = weekly(limits, live: false, fetchedAt: observedAt) { return info }
        }
        return nil
    }

    /// Reads the recording's own timestamp so readings from the two sources
    /// can be compared by age. Formatters are built per call: they are not
    /// Sendable, and this runs a handful of times per refresh at most.
    private static func observedAt(from object: Any, fallback: TimeInterval) -> TimeInterval {
        guard let text = (object as? [String: Any])?["timestamp"] as? String else { return fallback }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) {
            return date.timeIntervalSince1970
        }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)?.timeIntervalSince1970 ?? fallback
    }

    private func findRateLimits(in object: Any) -> [String: Any]? {
        if let dictionary = object as? [String: Any] {
            if let limits = dictionary["rate_limits"] as? [String: Any] { return limits }
            for value in dictionary.values {
                if let found = findRateLimits(in: value) { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = findRateLimits(in: value) { return found }
            }
        }
        return nil
    }

    private func weekly(_ limits: [String: Any], live: Bool, fetchedAt: TimeInterval) -> UsageInfo? {
        if let limitID = limits[live ? "limitId" : "limit_id"] as? String, limitID != "codex" { return nil }
        let minutes = live ? "windowDurationMins" : "window_minutes"
        let windows = ["primary", "secondary"].compactMap { limits[$0] as? [String: Any] }
        guard let window = windows.first(where: { number($0[minutes]) == 10_080 }),
              let used = number(window[live ? "usedPercent" : "used_percent"]),
              (0...100).contains(used) else { return nil }
        let credits = limits["credits"] as? [String: Any]
        let unlimited = (credits?["unlimited"] as? Bool) ?? false
        return UsageInfo(
            remainingPercent: unlimited ? 100 : Int((100 - used).rounded()),
            usedPercent: Int(used.rounded()),
            windowMinutes: 10_080,
            resetsAt: number(window[live ? "resetsAt" : "resets_at"]),
            planType: limits[live ? "planType" : "plan_type"] as? String,
            unlimited: unlimited,
            stale: false,
            source: live ? "live" : "session",
            fetchedAt: fetchedAt
        ).rolledOver(now: Date().timeIntervalSince1970)
    }

    private func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }

    private func resolvedCodexBinary() -> String? {
        if didResolveBinary { return codexBinaryPath }
        didResolveBinary = true

        let candidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            NSHomeDirectory() + "/.local/bin/codex",
        ]
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            codexBinaryPath = candidate
            break
        }
        return codexBinaryPath
    }
}
