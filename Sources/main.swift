import AppKit

if CommandLine.arguments.contains("--self-test") {
    CodexSelfTest.run()
    exit(0)
}

// The program starts on the main thread, so this is safe to assume.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }   // app.delegate is a weak reference
}

/// Checks the parts that need no window. Run with `CapsPulse --self-test`.
enum CodexSelfTest {
    static func run() {
        // Optional fake binary, to check both states without waiting for a reset.
        var binary = CodexLimit.binary
        if let flag = CommandLine.arguments.firstIndex(of: "--binary"), flag + 1 < CommandLine.arguments.count {
            binary = CommandLine.arguments[flag + 1]
        }
        print("codex binary: \(binary ?? "not found")")
        let started = Date()
        let result = CodexLimit.read(binary: binary)
        print(String(format: "read took %.1f s", Date().timeIntervalSince(started)))
        switch result {
        case .limit(let snapshot):
            print("limit: used \(snapshot.usedPercent)%, resets \(snapshot.resetsAt)")
        case .normal:
            print("normal: there is room in the five-hour window")
        case .unknown(let reason):
            print("unknown: \(reason)")
        }

        // Updates: the address the app reads, and the real answer (if any).
        print("updates source: \(Updates.sourceAddress)")
        if let release = waitFor({ await Updates.load(from: URL(string: Updates.sourceAddress)!) }) {
            print("latest release: \(release.version), newer than \(Updates.present): "
                + "\(Updates.isNewer(release.version))")
        } else {
            print("latest release: none readable")
        }
    }

    private static func waitFor(_ work: @escaping () async -> Release?) -> Release? {
        let semaphore = DispatchSemaphore(value: 0)
        var release: Release?
        Task {
            release = await work()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 15)
        return release
    }
}
