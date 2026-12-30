import Foundation

/// What the light should be doing right now.
enum LightMode: Equatable {
    case off
    case blinking      // the five-hour Codex limit is used up
    case steady        // the same, as a constant light
}

/// Asks Codex for the limits and remembers the last state.
///
/// Everything happens on one private queue: the read blocks for a few seconds
/// while `codex app-server` starts, so the main thread never waits for it.
final class LimitMonitor: @unchecked Sendable {
    /// How often to ask. The numbers can change at any moment while Codex is
    /// used, so ask often while the window is used up and less often while
    /// there is room.
    static let exhaustedInterval: TimeInterval = 30
    static let normalInterval: TimeInterval = 60

    private(set) var mode: LightMode = .off
    private(set) var snapshot: CodexLimit.Snapshot?
    private(set) var lastError: String?
    private(set) var lastChecked: Date?

    /// Called on the main queue when the state changes.
    var changed: ((LightMode) -> Void)?

    private let queue = DispatchQueue(label: "caps-pulse.limit", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var checking = false

    /// Starts polling: first read right away, then at the current interval.
    func start() {
        queue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(200))
            timer.setEventHandler { [self] in tick() }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    /// A read right now, for example when the menu is opened.
    func refreshNow() {
        queue.async { [self] in tick(force: true) }
    }

    private func tick(force: Bool = false) {
        guard !checking else { return }
        let now = Date()
        if !force, let last = lastChecked {
            let interval = mode == .off ? Self.normalInterval : Self.exhaustedInterval
            guard now.timeIntervalSince(last) >= interval else { return }
        }
        checking = true
        let result = CodexLimit.read()
        checking = false
        let old = mode
        lastChecked = now
        switch result {
        case .limit(let snapshot):
            mode = .blinking
            self.snapshot = snapshot
            lastError = nil
        case .normal:
            mode = .off
            snapshot = nil
            lastError = nil
        case .unknown(let reason):
            // A failed read says nothing about the limit, so the last known
            // state stays on the light.
            lastError = reason
        }
        if mode != old {
            DispatchQueue.main.async { [self] in changed?(mode) }
        }
    }
}
