import Foundation

/// Reads the Codex usage limits. The only source is the local `codex app-server`,
/// which asks OpenAI for the same numbers the Codex app shows in its own menu.
/// Nothing is guessed from percentages: only `resetsAt` decides when the window
/// is used up.
enum CodexLimit {
    /// What the last successful read said.
    struct Snapshot: Equatable {
        /// Share of the five-hour window already used, 0...100.
        var usedPercent: Int
        /// When the current five-hour window resets.
        var resetsAt: Date
    }

    enum Result {
        case limit(Snapshot)      // the window is used up
        case normal               // there is room
        case unknown(String)      // nothing readable, with a reason for the log
    }

    /// A five-hour window is 300 minutes. A window with another length (for
    /// example a plan that only reports the weekly one) is not ours to judge.
    private static let windowMinutes = 300

    /// Where the Codex command line usually lives. The desktop app ships its
    /// own copy inside ChatGPT.app, which is where this Mac has it.
    static let candidates: [String] = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex",
    ]

    static var binary: String? {
        // A test build can point at a script that answers instead of Codex.
        if let override = ProcessInfo.processInfo.environment["CAPS_PULSE_CODEX"], !override.isEmpty {
            return override
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Asks the app-server for the limits. Blocking: call it off the main thread.
    static func read(binary path: String? = nil) -> Result {
        guard let binary = path ?? binary else { return .unknown("codex binary not found") }
        let session = Session(binary: binary)
        defer { session.close() }
        guard let result = session.call("account/rateLimits/read", params: [:]) else {
            return .unknown("no answer from codex app-server")
        }
        guard let rateLimits = result["rateLimits"] as? [String: Any],
              let primary = rateLimits["primary"] as? [String: Any],
              let used = primary["usedPercent"] as? Int,
              let minutes = primary["windowDurationMins"] as? Int,
              let resets = primary["resetsAt"] as? Int else {
            return .unknown("no rate limits in the answer")
        }
        guard minutes == windowMinutes else {
            return .unknown("primary window is \(minutes) minutes, not \(windowMinutes)")
        }
        let snapshot = Snapshot(usedPercent: used,
                                resetsAt: Date(timeIntervalSince1970: TimeInterval(resets)))
        return snapshot.usedPercent >= 100 ? .limit(snapshot) : .normal
    }

    // MARK: - One short-lived app-server

    /// A private `codex app-server --listen stdio://` used for a single call.
    /// It is closed right after, so no daemon is left behind.
    private final class Session {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private let lock = NSCondition()
        private var buffer = Data()
        private var replies: [Int: [String: Any]] = [:]
        private var ended = false

        init(binary: String) {
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["app-server", "--listen", "stdio://"]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            process.environment = environment
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                self?.received(handle.availableData)
            }
            do {
                try process.run()
            } catch {
                markEnded()
            }
        }

        private func markEnded() {
            lock.lock()
            ended = true
            lock.broadcast()
            lock.unlock()
        }

        /// Collects the JSON-RPC lines the app-server writes.
        private func received(_ data: Data) {
            guard !data.isEmpty else {
                markEnded()
                return
            }
            lock.lock()
            defer { lock.unlock() }
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let id = object["id"] as? Int else { continue }
                replies[id] = object["result"] as? [String: Any]
                lock.broadcast()
            }
        }

        func close() {
            output.fileHandleForReading.readabilityHandler = nil
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        private func send(_ object: [String: Any]) {
            guard let line = try? JSONSerialization.data(withJSONObject: object),
                  var text = String(data: line, encoding: .utf8) else { return }
            text += "\n"
            input.fileHandleForWriting.write(Data(text.utf8))
        }

        private func wait(for id: Int, timeout: TimeInterval) -> [String: Any]? {
            let deadline = Date().addingTimeInterval(timeout)
            lock.lock()
            defer { lock.unlock() }
            while replies[id] == nil && !ended {
                if !lock.wait(until: deadline) { break }
            }
            return replies[id]
        }

        /// Sends the initialize handshake and one request, then waits for its answer.
        func call(_ method: String, params: [String: Any]) -> [String: Any]? {
            send(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                  "params": ["clientInfo": ["name": "caps-pulse-limit", "version": "1.0"]]])
            guard wait(for: 1, timeout: 15) != nil else { return nil }
            send(["jsonrpc": "2.0", "id": 2, "method": method, "params": params])
            return wait(for: 2, timeout: 25)
        }
    }
}
