import Foundation

public enum DialFinger: String, CaseIterable, Sendable {
    case index, middle
}

struct PinchDial {
    /// Neither press of a double tap should arm the dial.
    static let armDelay = 0.18

    private(set) var engaged: DialFinger?
    private var pressedAt: [DialFinger: Double] = [:]
    private var candidate: DialFinger?
    private var lastGyroAt: Double?
    private var lastDeviceTime: UInt64?
    private var bias = SIMD3<Double>.zero
    private var integral = SIMD3<Double>.zero
    private var axis: Int?

    mutating func tick(now: Double) {
        if let lastGyroAt, now - lastGyroAt >= 0.35 {
            pressedAt.removeAll()
            release()
        }
        for (finger, time) in pressedAt where now - time >= 10 {
            pressedAt.removeValue(forKey: finger)
            if finger == candidate { release() }
        }
        if engaged == nil, let candidate, let pressed = pressedAt[candidate],
           now - pressed >= Self.armDelay {
            engaged = candidate
        }
    }

    mutating func gesture(_ gesture: BandGesture, now: Double) {
        tick(now: now)
        guard !gesture.synthetic, let finger = DialFinger(rawValue: gesture.finger) else { return }
        if gesture.isRelease {
            pressedAt.removeValue(forKey: finger)
            if finger == candidate { release() }
        } else if gesture.isPress, pressedAt[finger] == nil {
            pressedAt[finger] = now
            // Never hand off between overlapping pinches or arm from a stale press.
            guard pressedAt.count == 1, let lastGyroAt, now - lastGyroAt < 0.35 else {
                release()
                return
            }
            candidate = finger
        }
    }

    mutating func gyro(timestamp: UInt64, values: SIMD3<Double>, now: Double) -> Double? {
        tick(now: now)
        let previous = lastDeviceTime
        lastDeviceTime = timestamp
        lastGyroAt = now
        guard let previous else { return nil }
        guard timestamp > previous, timestamp - previous <= 50_000 else {
            pressedAt.removeAll()
            release()
            return nil
        }
        let dt = Double(timestamp - previous) / 1e6
        if pressedAt.isEmpty, (0..<3).allSatisfy({ abs(values[$0] - bias[$0]) < 45 }) {
            bias += (values - bias) * (1 - exp(-dt / 2))
        }
        guard let engaged else { return nil }
        // Observed 0.07 gyro scale; this remains a relative, experimental estimate.
        let delta = (values - bias) * (0.07 * dt)
        if let axis { return delta[axis] }
        integral += delta
        // Leave room for small movements during a stationary middle hold.
        let threshold = engaged == .middle ? 2.0 : 0.25
        guard let dominant = (0..<3).max(by: { abs(integral[$0]) < abs(integral[$1]) }),
              abs(integral[dominant]) >= threshold else { return nil }
        axis = dominant
        return integral[dominant]
    }

    private mutating func release() {
        candidate = nil
        engaged = nil
        integral = .zero
        axis = nil
    }
}

public extension BandGesture {
    var isPress: Bool {
        derivedAction == "buttonPress" || (action == "press" && derivedAction == "unknown")
    }
    var isRelease: Bool {
        action == "release" || derivedAction == "buttonRelease" || derivedAction == "buttonHoldRelease"
    }
}

/// When a pinch has both a hold and a dial, wait for a real release before
/// committing the hold. A timeout or lost gyro stream must never fire it.
public struct PinchActions: Sendable {
    private var pending: (tap: TapGesture, since: Double)?
    private var turned: DialFinger?
    private var suppressedUntil: [DialFinger: Double] = [:]

    public init() {}

    public mutating func turn(_ finger: DialFinger) {
        pending = nil
        turned = finger
    }

    public mutating func end(at now: Double) {
        if let turned { suppressedUntil[turned] = now + 0.7 }
        turned = nil
        pending = nil
    }

    public mutating func resolve(_ gesture: RecognizedGesture?, message: BandGesture,
                                 dialEnabled: Bool, now: Double) -> RecognizedGesture? {
        guard !message.synthetic else { return nil }
        guard let finger = DialFinger(rawValue: message.finger) else { return gesture }
        if message.isPress && gesture == nil { pending = nil }
        guard turned != finger, now > suppressedUntil[finger, default: -.infinity] else { return nil }
        if message.isRelease, let hold = pending, hold.tap.finger == message.finger {
            pending = nil
            guard now - hold.since < 10 else { return nil }
            suppressedUntil[finger] = now + 0.35
            return .tap(hold.tap)
        }
        if dialEnabled, case .tap(let tap) = gesture, tap.action == "hold", !message.isRelease {
            pending = (tap, now)
            return nil
        }
        return gesture
    }
}
