import Foundation

extension Checks {
    static func playbackSessionState() throws {
        typealias State = PlaybackSessionState
        func update(_ type: Int, _ data: Data, send: Int = 1, policy: Int = 1, scope: Int = 1) -> Data {
            field(1, type) + field(2, scope) + field(3, data) + field(4, send) + field(5, policy)
        }
        func outgoing(_ type: Int, _ data: Data) -> Data {
            field(5, field(1, type) + field(2, data))
        }
        func packet(_ id: Int, _ data: Data) throws -> State.Mutation {
            guard let mutation = try State.parse(id, data) else { fatalError("Expected session mutation") }
            return mutation
        }
        let a = Data([21, 0, 64])
        let b = Data([63])
        var state = State()
        let add = try packet(57, update(9, a))
        state.apply([add, try packet(57, update(9, b, policy: 2))])
        require(state.encoded == outgoing(9, a), "KEEP_EXISTING preserves a playback context")
        require(State().encoded.isEmpty, "separate playback instances never share state")
        state.apply([try packet(57, update(9, b))])
        require(state.encoded == outgoing(9, b), "overwrite replaces an active playback value")
        state.apply([try packet(59, field(2, 9))])
        require(state.encoded.isEmpty, "stop immediately suppresses an active type")
        state.apply([try packet(59, field(1, 9))])
        require(state.encoded == outgoing(9, b), "start restores the stopped value")
        state.apply([try packet(59, field(3, 9))])
        require(state.encoded.isEmpty, "discard forgets both active value and request")
        state.apply([try packet(59, field(1, 9))])
        require(state.encoded == field(6, Data([9])), "previously discarded value cannot be replayed")
        state.apply([try packet(57, update(9, a, send: 0, policy: 2))])
        require(state.encoded == outgoing(9, a), "start before first value survives send_by_default=false")

        state = State()
        state.apply([add, try packet(57, update(9, b, send: 0))])
        require(state.encoded.isEmpty, "replacement takes its own default when there is no explicit policy")
        state.apply([add])
        require(state.encoded == outgoing(9, a), "replacement can enable the default again")
        state.apply([try packet(59, field(2, 9)), try packet(57, update(9, b))])
        require(state.encoded.isEmpty, "explicit stop overrides a replacement default")
        state.apply([try packet(59, field(1, 9))])
        require(state.encoded == outgoing(9, b), "resume uses the value updated while stopped")

        state = State()
        state.apply([try packet(57, update(5, a, send: 0)), try packet(57, update(4, b, send: 0))])
        require(state.encoded.isEmpty, "false means off even when present on wire")
        let starts = field(1, Data([5, 4, 172, 2])) + field(1, 127) + field(1, 5)
        state.apply([try packet(59, starts)])
        let unsent = field(6, Data([127, 172, 2]))
        require(state.encoded == outgoing(4, b) + outgoing(5, a) + unsent,
                "mixed repeated and packed types encode in stable order without duplicates")
        let mixed = field(3, 4) + field(2, Data([5, 127])) + field(1, 4) + field(3, Data([172, 2]))
        state.apply([try packet(59, mixed)])
        require(state.encoded.isEmpty, "discard outranks start, stop removes pending types")
        state.apply([try packet(59, field(1, Data([4, 5])))])
        require(state.encoded == outgoing(5, a) + field(6, Data([4])), "discard and stop have different effects")

        let valid = update(1, a)
        for id in [20, 35, 43, 44, 46, 58, 60] {
            require(try State.parse(id, valid) == nil, "only playback update and policy UMP IDs")
        }
        for scope in [0, 2, 3, 4, 5] {
            require(try State.parse(57, update(2, a, scope: scope)) == nil,
                    "a playback instance cannot replay request, endpoint or content/ad scopes")
        }
        for invalid in [
            field(1, 1) + field(3, a) + field(5, 1), field(1, 1) + field(2, 1) + field(3, a),
            field(1, 1) + field(2, 1) + field(5, 1), update(0, a), update(Int(Int32.max) + 1, a),
            update(1, a, policy: 0), update(1, a, policy: 3), update(1, a, send: 2),
            update(1, Data(count: 8193)), Data(count: 16384)
        ] {
            require(try State.parse(57, invalid) == nil, "reject invalid fields or oversized updates")
        }
        for (id, invalid) in [(57, Data([26, 4, 1])), (59, Data([10, 1, 128])), (59, Data([8, 128]))] {
            require((try? State.parse(id, invalid)) == nil, "truncated packets produce no mutation")
        }
        for invalid in [field(1, 0), field(2, Int(Int32.max) + 1), field(3, Data(1...33)), Data(count: 1025)] {
            require(try State.parse(59, invalid) == nil, "ignore invalid policy ids and oversized lists")
        }
        let extra = field(23, 1) + field(24, Data([88]))
        state = State()
        state.apply([try packet(57, valid + extra)])
        require(state.encoded == outgoing(1, a), "unknown fields never escape into outgoing context")

        let start = ContinuousClock.now
        state = State()
        state.apply([add, try packet(59, field(1, 3))], at: start)
        state.apply([try packet(57, update(9, b, policy: 2))], at: start + .seconds(899))
        require(state.encoded(at: start + .seconds(899)) == outgoing(9, a) + field(6, Data([3])),
                "unexpired records survive reads")
        require(state.encoded(at: start + .seconds(900)).isEmpty, "keep and read cannot extend a stale record")
        state.apply([try packet(57, update(9, b, policy: 2))], at: start + .seconds(901))
        require(state.encoded(at: start + .seconds(901)) == outgoing(9, b), "expire before KEEP_EXISTING")
        state.apply([try packet(59, field(1, 9))], at: start + .seconds(1800))
        require(state.encoded(at: start + .seconds(1801)).isEmpty, "policy cannot prolong payload lifetime")

        state = State()
        let value = Data(count: 8192)
        var expected = Data()
        for type in 1...5 {
            state.apply([try packet(57, update(type, value))])
            if type <= 4 { expected += outgoing(type, value) }
        }
        require(state.encoded == expected, "32 KiB total retained payload ceiling")
        state.apply([try packet(59, field(3, 4)), try packet(57, update(5, value))])
        require(state.encoded == expected.dropLast(outgoing(4, value).count) + outgoing(5, value),
                "discard releases the capacity for another value")
        state = State()
        for type in 1...40 { state.apply([try packet(59, field(1, type))]) }
        require(state.encoded == field(6, Data(1...32)), "pending types are subject to the same 32-record limit")
        print("PASS playback-only session updates, sending policy, isolation, expiry and memory ceilings")
    }
}
