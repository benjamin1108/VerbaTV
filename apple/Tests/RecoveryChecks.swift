import Foundation

extension Checks {
    static func playbackRecovery() {
        func action(_ error: Error, initial: Bool = false, retries: Int = 0) -> Double? {
            PlaybackRecovery.resume(for: error, attempted: retries, position: 20, start: 600, initial: initial)
        }
        let timeout = URLError(.timedOut)
        require(action(timeout) == 20, "backward seek must not jump to the previous resume bookmark")
        require(action(timeout, initial: true) == 600, "retain pending initial seek")
        require(action(timeout, retries: 1) == nil, "only one transient restart")
        require(action(StreamFault.expired) == 20 && action(StreamFault.invalidConfig) == 20, "one config renewal")
        require(action(HTTPFailure(status: 503)) == 20, "transient HTTP failure")
        for code in [400,401,403,404,429] {
            require(action(HTTPFailure(status: code)) == nil, "don't retry denied or throttled HTTP")
        }
        let terminal: [Error] = [URLError(.cancelled), URLError(.serverCertificateUntrusted), StreamFault.refused,
                                 StreamFault.verificationPending, StreamFault.sabrError, StreamFault.invalidHost]
        for error in terminal {
            require(action(error) == nil, "never restart authorization, validation, or unknown service failures")
        }
        var jump = ChapterNavigation()
        let unready = jump.begin(370, from: 4, duration: 800, kind: .manual)
        require(jump.moving(by: 10, at: 5) == 380, "repeat seek uses pending thumb, not old AV clock")
        jump.cancel()
        require(jump.moving(by: 10, at: 5) == 15, "a rejected seek leaves the actual clock intact")
        let chapter = jump.begin(515, from: 5, duration: 800)
        require(jump.moving(by: 10, at: 5) == 15, "an unconfirmed chapter must not move the seek anchor")
        if let unready { require(!jump.finish(unready) && jump.pending == chapter, "late seek cannot win") }
        else { fatalError("missing manual request") }
        print("PASS Apple media renewal after backward seek, retry budget and access boundaries")
    }
}
