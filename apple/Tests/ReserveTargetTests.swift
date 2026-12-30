import Foundation

extension Checks {
    static func dynamicWindow() {
        let mb = 1024 * 1024
        let room = MemoryAllowance(physical: 4_096 * mb, remaining: 800 * mb, retained: 0)
        let small = MemoryAllowance(physical: 1_024 * mb, remaining: 300 * mb, retained: 0)
        let low = MemoryAllowance(physical: 3_072 * mb, remaining: 22 * mb, retained: 0)
        require(room.maximum == 40 * mb && small.maximum == 16 * mb, "respect memory tier")
        require(low.prefetch == 0, "no speculative fetch on critical headroom")
        var net = PlaybackDelivery()
        for _ in 0..<3 { net.observe(bytes: 250_000, milliseconds: 400) }
        func target(_ speed: Double, _ demand: Int, _ allowance: MemoryAllowance) -> ReserveTarget {
            ReserveTarget(network: net, speed: speed, bitsPerSecond: demand, memory: allowance)
        }
        let stable = target(1, 1_000_000, room)
        require(stable.high >= 42 && stable.high - stable.resume <= 4, "top up near the safe limit")
        var policy = ReservePolicy()
        require(policy.fill(seconds: 0, target: stable), "immediate refill")
        require(!policy.fill(seconds: stable.high, target: stable), "stop at high water")
        require(!policy.fill(seconds: stable.high - 0.25, target: stable), "no tiny oscillations")
        require(policy.fill(seconds: stable.high - 4, target: stable), "one fragment triggers refill")
        require(!policy.fill(seconds: 0, target: target(1, 1_000_000, low)), "stop before pressure")
        require(target(2, 1_000_000, room).high > stable.high, "faster playback")
        require(target(1, 8_000_000, small).high < stable.high, "safe bound for costly tracks")
        net.observe(bytes: 250_000, milliseconds: 20500)
        require(target(1, 1_000_000, room).high >= stable.high + 25, "tail raises next reserve early")
        for _ in 0..<24 { net.observe(bytes: 50_000, milliseconds: 400) }
        let constrained = target(1, 1_000_000, room)
        require(constrained.high > stable.high, "slower steady link needs more headroom")
        for _ in 0..<24 { net.observe(bytes: 250_000, milliseconds: 400) }
        require(target(1, 1_000_000, room).high == stable.high, "no permanent inflation after a spike")
        var media = MediaCache(limit: 10)
        media.insert("older", data: Data(count: 3), end: 2)
        media.insert("playing", data: Data(count: 5), end: 5)
        media.trimPlayed(through: 3, budget: 4)
        require(media.size == 5 && media["playing"] != nil, "memory pressure evicts played bytes only")
        require(!media.insert("later", data: Data(count: 2), end: 8, consumed: 3,
                              speculative: true, prefetchBudget: 6), "dynamic cap on speculation")
        print("PASS early VOD refill, response tail, throughput, speed and memory tiers")
    }
}
