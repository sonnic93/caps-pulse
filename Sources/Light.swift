import Foundation
import IOKit.hidsystem

// Exported by IOKit but missing from the public headers. Type 2 is a passive
// client: it can set keyboard properties and cannot read keystrokes.
@_silgen_name("IOHIDEventSystemClientCreateWithType")
private func createPassiveHIDClient(
    _ allocator: CFAllocator?, _ clientType: UInt32, _ attributes: CFDictionary?
) -> IOHIDEventSystemClient?

/// The Caps Lock light of the built-in keyboard. Never touches Caps Lock itself.
final class CapsLight {
    enum Mode: String { case on = "On", off = "Off", auto = "Auto" }

    private let client: IOHIDEventSystemClient?
    private var keyboards: [IOHIDServiceClient] = []

    init() {
        client = createPassiveHIDClient(kCFAllocatorDefault, 2, nil)
        refresh()
    }

    /// Finds the keyboards again. macOS can replace the service when the
    /// keyboard goes to sleep or comes back, so the list is renewed before use.
    func refresh() {
        keyboards = []
        guard let client = client,
              let services = IOHIDEventSystemClientCopyServices(client) else { return }
        for i in 0..<CFArrayGetCount(services) {
            guard let raw = CFArrayGetValueAtIndex(services, i) else { continue }
            let service = unsafeBitCast(raw, to: IOHIDServiceClient.self)
            guard IOHIDServiceClientConformsTo(service, 0x01, 0x06) != 0,
                  let builtIn = IOHIDServiceClientCopyProperty(service, "Built-In" as CFString),
                  (builtIn as? NSNumber)?.boolValue == true else { continue }
            keyboards.append(service)
        }
    }

    func set(_ mode: Mode) {
        let value = mode.rawValue as NSString
        for keyboard in keyboards {
            _ = IOHIDServiceClientSetProperty(keyboard, "HIDCapsLockLED" as CFString, value)
        }
    }

    /// Returns once the keyboard has handled every earlier `set`.
    func waitUntilHandled() {
        for keyboard in keyboards {
            _ = IOHIDServiceClientCopyProperty(keyboard, "HIDCapsLockLED" as CFString)
        }
    }
}

/// Drives the light. The light only knows "on" and "off", so blinking is a
/// pattern of short flashes, and "steady" simply leaves it on.
///
/// The light is set up on the first call and stays "auto" (under macOS control)
/// when nothing is shown, so Caps Lock behaves as usual.
final class Light {
    private let light = CapsLight()
    private let lock = NSCondition()
    private var mode: LightMode = .off
    private var running = false

    /// One blink: on for this long, then off for the same time.
    private let blinkOn = 0.18
    /// How long to wait after a pair of blinks before the next pair.
    private let pairPause = 1.1

    init() {
        light.set(.auto)        // also clears anything left by a crash
    }

    func set(_ new: LightMode) {
        lock.lock()
        defer { lock.unlock() }
        if new == mode && running { return }
        mode = new
        guard new != .off else { return }
        guard !running else { return }
        running = true
        let thread = Thread { [self] in loop() }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func current() -> LightMode {
        lock.lock(); defer { lock.unlock() }
        return mode
    }

    /// Stops and waits until the light is back under macOS control.
    func shutDown() {
        lock.lock()
        mode = .off
        let deadline = Date().addingTimeInterval(1)
        while running { if !lock.wait(until: deadline) { break } }
        lock.unlock()
        light.set(.auto)
    }

    private func loop() {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Showing the Codex limit on the Caps Lock light")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        Self.makeThreadPunctual()

        while true {
            light.refresh()
            var lit = false
            func write(_ on: Bool) {
                guard lit != on else { return }
                light.set(on ? .on : .off)
                lit = on
            }

            var playing = current()
            // Blinks run on a fixed cycle: the time tells which part of the
            // pattern is due, so drifting never builds up.
            var cycle = Self.now()
            while playing != .off {
                switch playing {
                case .off:
                    write(false)
                case .steady:
                    write(true)
                    Self.sleep(until: Self.now() + 0.05)
                case .blinking:
                    let period = 2 * blinkOn + pairPause + 2 * blinkOn + pairPause
                    let t = (Self.now() - cycle).truncatingRemainder(dividingBy: period)
                    // Two short blinks, a pause, two more, a long pause.
                    let inPair = (t < blinkOn) || (t >= 2 * blinkOn + pairPause && t < 3 * blinkOn + pairPause)
                    write(inPair)
                    Self.sleep(until: Self.now() + 0.008)
                }
                let wanted = current()
                if wanted != playing {
                    playing = wanted
                    cycle = Self.now()
                }
            }

            write(false)
            light.set(.auto)
            lock.lock()
            if mode == .off {
                running = false
                lock.broadcast()
                lock.unlock()
                return
            }
            lock.unlock()       // asked to start again in the meantime
        }
    }

    /// Uneven timing would show up as shimmer, so ask for precise wake-ups.
    private static func makeThreadPunctual() {
        func ticks(_ seconds: Double) -> UInt32 { UInt32(seconds / timebase) }
        var policy = thread_time_constraint_policy_data_t(
            period: 0, computation: ticks(0.0005), constraint: ticks(0.001), preemptible: 1)
        let count = MemoryLayout<thread_time_constraint_policy_data_t>.size
            / MemoryLayout<integer_t>.size
        withUnsafeMutablePointer(to: &policy) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: count) {
                _ = thread_policy_set(pthread_mach_thread_np(pthread_self()),
                                      thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY),
                                      $0, mach_msg_type_number_t(count))
            }
        }
    }

    private static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()

    private static func now() -> Double { Double(mach_absolute_time()) * timebase }

    private static func sleep(until time: Double) {
        mach_wait_until(UInt64(time / timebase))
    }
}
