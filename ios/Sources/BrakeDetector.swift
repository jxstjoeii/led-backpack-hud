import Foundation

/// Decides when the brake light is on. A port of the web page's rules.
/// GPS speed is the main signal. The motion sensor only counts within eight
/// seconds of moving at 5 mph or more, so handling the bag does not set it off.
struct BrakeDetector {
    private var trail: [(time: TimeInterval, mph: Double)] = []
    private var braking = false
    private var holdUntil: TimeInterval = 0
    private var lastFast: TimeInterval = -.infinity
    private var shakeSince: TimeInterval?

    mutating func isOn(at now: TimeInterval) -> Bool {
        if braking && now >= holdUntil { braking = false }
        return braking
    }

    mutating func hold(at now: TimeInterval) {
        holdUntil = now + 2.5
        braking = true
    }

    mutating func addSpeed(_ mph: Double, at now: TimeInterval) {
        if mph >= 5 { lastFast = now }
        if isSlowing(mph, at: now) {
            hold(at: now)
        } else {
            braking = now < holdUntil
        }
    }

    /// Acceleration without gravity, in m/s².
    mutating func addMotion(_ magnitude: Double, at now: TimeInterval) {
        guard magnitude >= 3.5 else {
            shakeSince = nil
            return
        }
        let since = shakeSince ?? now
        shakeSince = since
        let held = now - since >= 0.25
        let spike = magnitude >= 6 && now - since >= 0.08
        if (held || spike) && now - lastFast < 8 { hold(at: now) }
    }

    /// Compares this speed with the fastest one in the last four seconds.
    private mutating func isSlowing(_ mph: Double, at now: TimeInterval) -> Bool {
        trail.append((now, mph))
        trail.removeAll { $0.time < now - 4 }
        guard trail.count >= 2 else { return braking }
        var peak = trail[0]
        for sample in trail.dropFirst().dropLast() where sample.mph > peak.mph { peak = sample }
        let elapsed = now - peak.time
        guard elapsed >= 0.4 else { return braking }
        let drop = peak.mph - mph
        let rate = drop / elapsed
        if peak.mph >= 6 && drop >= 4 && (mph <= 3 || rate >= 2) { return true }
        if rate <= 0.5 && drop < 2.5 { return false }
        return braking
    }
}
