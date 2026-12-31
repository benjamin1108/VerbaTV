import Foundation

/// Ephemeral data for one SABR playback. The owner creates a fresh instance for
/// every playback session. See sabr_context_{update,sending_policy}.proto.
struct PlaybackSessionState: Sendable {
    private static let maximumTypes = 32
    private static let maximumValueBytes = 8 * 1024
    private static let maximumTotalBytes = 32 * 1024
    // No expiry is specified on the wire. Bound reuse locally, including time asleep.
    private static let lifetime: Duration = .seconds(900)

    private struct Entry: Sendable {
        let value: Data?
        let sendByDefault: Bool
        var explicitPolicy: Bool?
        let expires: ContinuousClock.Instant
        var sending: Bool { explicitPolicy ?? sendByDefault }
    }
    private var entries = [Int: Entry]()

    struct Mutation: Sendable {
        fileprivate enum Action: Sendable {
            case update(type: Int, value: Data, sendByDefault: Bool, keepExisting: Bool)
            case policy(start: [Int], stop: [Int], discard: [Int])
        }
        fileprivate let action: Action
    }

    /// Only the two playback fields in streamer_context.proto. A type requested
    /// before its value arrives is advertised in the packed list of missing types.
    var encoded: Data { encoded(at: .now) }

    func encoded(at now: ContinuousClock.Instant) -> Data {
        var result = Data()
        var missing = Data()
        for type in entries.keys.sorted() {
            guard let entry = entries[type], entry.sending, now < entry.expires else { continue }
            let id = field(1, type)
            if let value = entry.value {
                result += field(5, id + field(2, value))
            } else {
                missing.append(contentsOf: id.dropFirst()) // Omit the one-byte type tag in packed int32.
            }
        }
        if !missing.isEmpty { result += field(6, missing) }
        return result
    }

    mutating func apply(_ mutations: [Mutation]) {
        apply(mutations, at: .now)
    }

    mutating func apply(_ mutations: [Mutation], at now: ContinuousClock.Instant) {
        entries = entries.filter { now < $0.value.expires }
        let expires = now + Self.lifetime
        for mutation in mutations {
            switch mutation.action {
            case let .update(type, value, sendByDefault, keepExisting):
                let previous = entries[type]
                if keepExisting && previous?.value != nil { continue }
                guard previous != nil || entries.count < Self.maximumTypes else { continue }
                let used = entries.values.reduce(0) { $0 + ($1.value?.count ?? 0) }
                guard used - (previous?.value?.count ?? 0) + value.count <= Self.maximumTotalBytes else {
                    // Do not send a stale value after receiving a replacement we cannot keep.
                    entries.removeValue(forKey: type)
                    continue
                }
                entries[type] = Entry(value: value, sendByDefault: sendByDefault,
                                      explicitPolicy: previous?.explicitPolicy, expires: expires)
            case let .policy(start, stop, discard):
                // Releasing slots first also permits a full table to replace an ID in one packet.
                for type in discard { entries.removeValue(forKey: type) }
                for type in stop {
                    if entries[type]?.value == nil { entries.removeValue(forKey: type) }
                    else { entries[type]?.explicitPolicy = false }
                }
                for type in start where !discard.contains(type) && !stop.contains(type) {
                    if entries[type] != nil {
                        entries[type]?.explicitPolicy = true
                    } else if entries.count < Self.maximumTypes {
                        entries[type] = Entry(value: nil, sendByDefault: false, explicitPolicy: true, expires: expires)
                    }
                }
            }
        }
    }

    static func parse(_ id: Int, _ packet: Data) throws -> Mutation? {
        switch id {
        case 57:
            guard packet.count <= maximumValueBytes + 256 else { return nil }
            let fields = try Fields(packet)
            // Only explicitly PLAYBACK-scoped data can be retained between requests.
            guard fields.number[2] == 1,
                  let type = fields.number[1], validType(type),
                  let value = fields.data[3], value.count <= maximumValueBytes,
                  let write = fields.number[5], write == 1 || write == 2 else { return nil }
            let send = fields.number[4] ?? 0
            guard send == 0 || send == 1 else { return nil }
            return Mutation(action: .update(type: type, value: value, sendByDefault: send == 1, keepExisting: write == 2))
        case 59:
            return try policy(packet)
        default:
            return nil
        }
    }

    private static func validType(_ type: Int) -> Bool {
        (1...Int(Int32.max)).contains(type)
    }

    // Repeated int32 may be packed, unpacked, or split across several fields.
    // Fields alone would only return the last occurrence of each tag.
    private static func policy(_ packet: Data) throws -> Mutation? {
        guard packet.count <= 1024 else { return nil }
        var lists = [[Int]](repeating: [], count: 3)
        var reader = WireReader(packet)
        while reader.available > 0 {
            let tag = try reader.varint()
            let index = tag >> 3
            guard index > 0 else { throw StreamFault.truncated }
            switch tag & 7 {
            case 0:
                let type = try reader.varint()
                if index > 3 { continue }
                guard validType(type), lists[index - 1].count < maximumTypes else { return nil }
                lists[index - 1].append(type)
            case 2:
                let size = try reader.varint()
                var packed = WireReader(try reader.take(size))
                if index > 3 { continue }
                while packed.available > 0 {
                    let type = try packed.varint()
                    guard validType(type), lists[index - 1].count < maximumTypes else { return nil }
                    lists[index - 1].append(type)
                }
            case 1: _ = try reader.take(8)
            case 5: _ = try reader.take(4)
            default: throw StreamFault.truncated
            }
        }
        guard lists.contains(where: { !$0.isEmpty }) else { return nil }
        return Mutation(action: .policy(start: lists[0], stop: lists[1], discard: lists[2]))
    }
}
