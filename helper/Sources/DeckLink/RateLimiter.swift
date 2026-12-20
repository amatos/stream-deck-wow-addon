/// Counts failed handshakes per address. After `maxFailures` within `window` seconds, the
/// address is blocked for `blockFor` seconds (docs/deck-protocol-v2.md §7).
struct RateLimiter {
    var maxFailures = 5
    var window = 60.0
    var blockFor = 60.0

    private var failures: [String: [Double]] = [:]
    private var blockedUntil: [String: Double] = [:]

    func isBlocked(_ address: String, at now: Double) -> Bool {
        (blockedUntil[address] ?? -.infinity) > now
    }

    /// Records a failure. Returns true when it blocks the address.
    @discardableResult
    mutating func recordFailure(_ address: String, at now: Double) -> Bool {
        var recent = (failures[address] ?? []).filter { now - $0 < window }
        recent.append(now)
        // Forget old failures and finished blocks, so the tables don't grow.
        failures = failures.filter { $0.value.contains { now - $0 < window } }
        blockedUntil = blockedUntil.filter { $0.value > now }
        guard recent.count >= maxFailures else {
            failures[address] = recent
            return false
        }
        failures[address] = nil
        blockedUntil[address] = now + blockFor
        return true
    }
}
