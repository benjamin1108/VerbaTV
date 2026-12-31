import Foundation

/// One recorder per playback. Only the journal queue accesses the playback ordinal.
/// The caller cannot pass text, identifiers, network objects or media metadata.
final class PlaybackDiagnostics: @unchecked Sendable {
    enum Stage: String, Encodable, Sendable {
        case accountRequest, accountConfirmed, accountUnconfirmed, accountDeclined
        case request, response, direct, indexed, sabr, segment, segmentResponse, redirect, pendingWait, renewal, backoff
        case hdPair, hlsAbsent, hlsRejected, hlsAvailable, nativeHLS, vodHLS, sabrHTTP
        case checkUnknown, proofOK, proofNotRequired, proofPending, proofPendingMissing, proofInvalid, proofMissing
        case attached, firstFrame, playing, paused, waiting, stall, seek, refusedPayload
        case preflight, preflightReady, seekApplied, seekRestored, retry, failure, cancelled, stopped
    }

    func recordManifest(_ availability: Movie.ManifestAvailability) {
        switch availability {
        case .absent: record(.hlsAbsent)
        case .rejected: record(.hlsRejected)
        case .available: record(.hlsAvailable)
        }
    }

    func recordVerification(status: Int, attached: Bool?, at seconds: Double) {
        let stage: Stage
        switch PlaybackVerification.Result(status: status, attached: attached) {
        case .ok: stage = .proofOK
        case .notRequired: stage = .proofNotRequired
        case .pending: stage = .proofPending
        case .pendingMissing: stage = .proofPendingMissing
        case .invalid: stage = .proofInvalid
        case .missing: stage = .proofMissing
        case .unknown: stage = .checkUnknown
        }
        record(stage, position: seconds, sabr: status)
    }

    fileprivate enum Fault: String, Encodable, Sendable {
        case http, truncated, missing, expired, invalidHost, invalidConfig, refused, live, sabrError, verificationPending
        case timeout, offline, cancelled, network, avFoundation, coreMedia, osStatus, other

        init(_ error: Error) {
            switch error {
            case is CancellationError: self = .cancelled
            case is HTTPFailure: self = .http
            case let stream as StreamFault:
                switch stream {
                case .truncated: self = .truncated
                case .missing: self = .missing
                case .expired: self = .expired
                case .invalidHost: self = .invalidHost
                case .invalidConfig: self = .invalidConfig
                case .refused: self = .refused
                case .live: self = .live
                case .sabrError: self = .sabrError
                case .verificationPending: self = .verificationPending
                }
            case let network as URLError:
                switch network.code {
                case .timedOut: self = .timeout
                case .cancelled: self = .cancelled
                case .notConnectedToInternet: self = .offline
                default: self = .network
                }
            default:
                switch (error as NSError).domain {
                case "AVFoundationErrorDomain": self = .avFoundation
                case "CoreMediaErrorDomain": self = .coreMedia
                case NSOSStatusErrorDomain: self = .osStatus
                default: self = .other
                }
            }
        }
    }

    fileprivate struct Event: Encodable, Sendable {
        let date: Int
        var play = 0
        let stage: Stage
        let signedIn: Bool?
        let positionMS, bufferedMS, status, sabr, bytes, elapsedMS: Int?
        let error: Fault?
    }

    private let journal: Journal
    private var ordinal = 0

    init() { journal = .shared }

    #if os(macOS)
    init(journal: Journal) { self.journal = journal }
    #endif

    func record(_ stage: Stage, signedIn: Bool? = nil, position: Double? = nil, buffered: Double? = nil,
                status: Int? = nil, sabr: Int? = nil, bytes: Int? = nil, elapsedMS: Int? = nil,
                error: Error? = nil) {
        func number(_ value: Int?, _ range: ClosedRange<Int>) -> Int? {
            guard let value, range.contains(value) else { return nil }
            return value
        }
        func milliseconds(_ value: Double?, _ maximum: Double) -> Int? {
            guard let value, value.isFinite, (0...maximum).contains(value) else { return nil }
            return Int((value * 1000).rounded())
        }
        let now = Date()
        let event = Event(
            date: Int(now.timeIntervalSince1970 * 1000), stage: stage, signedIn: signedIn,
            positionMS: milliseconds(position, 172800), bufferedMS: milliseconds(buffered, 3600),
            status: number(status ?? (error as? HTTPFailure)?.status, 100...599),
            sabr: number(sabr, 0...255), bytes: number(bytes, 0...(512 * 1024 * 1024)),
            elapsedMS: number(elapsedMS, 0...3600000), error: error.map(Fault.init))
        journal.submit(event, emitted: now, playback: self)
    }

    /// A short-lived private marker contains a UTC Unix expiry in seconds, with optional newline.
    /// All file access and all mutable state below are confined to one serial utility queue.
    final class Journal: @unchecked Sendable {
        fileprivate static let shared = Journal()
        private let queue = DispatchQueue(label: "verba.playback.diagnostics", qos: .utility)
        private let slots = DispatchSemaphore(value: 512)
        private var next = 0
        private var events = [Event]()
        private var pending = false
        private var marker: Marker?
        private var checked = false
        private var directory: URL?
        private var root: URL { directory ?? .cachesDirectory }
        private var output: URL { root.appendingPathComponent("verba-playback-events.json") }
        private struct Marker: Equatable {
            let issued, expires: Date
        }

        private init() {}

        #if os(macOS)
        init(directory: URL) { self.directory = directory }
        func flush() async {
            await withCheckedContinuation { done in
                queue.async {
                    self.write()
                    done.resume()
                }
            }
        }
        #endif

        private func readMarker(at now: Date) -> Marker? {
            let url = root.appendingPathComponent("verba-playback-enable")
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let size = attrs[.size] as? Int, (10...11).contains(size),
                  let issued = attrs[.modificationDate] as? Date,
                  (0...900).contains(now.timeIntervalSince(issued)),
                  let data = try? Data(contentsOf: url), data.count == size,
                  size == 10 || data.last == 10, data.prefix(10).allSatisfy({ (48...57).contains($0) }),
                  let seconds = Int(String(decoding: data.prefix(10), as: UTF8.self)) else { return nil }
            let expiry = Date(timeIntervalSince1970: Double(seconds))
            guard expiry > now, expiry.timeIntervalSince(issued) <= 900 else { return nil }
            return Marker(issued: issued, expires: expiry)
        }

        private func refresh() -> Marker? {
            let active = readMarker(at: Date())
            guard !checked || marker != active else { return active }
            checked = true
            marker = active
            events.removeAll(keepingCapacity: true)
            pending = false
            let files = FileManager.default
            if let attrs = try? files.attributesOfItem(atPath: output.path),
               attrs[.type] as? FileAttributeType == .typeRegular {
                try? files.removeItem(at: output)
            }
            if let active {
                queue.asyncAfter(wallDeadline: .now() + max(0, active.expires.timeIntervalSinceNow)) { [weak self] in
                    guard let self, self.marker == active else { return }
                    _ = self.refresh()
                }
            }
            return active
        }

        fileprivate func submit(_ event: Event, emitted: Date, playback: PlaybackDiagnostics) {
            guard slots.wait(timeout: .now()) == .success else { return }
            queue.async { [self] in
                defer { slots.signal() }
                guard let active = refresh(), emitted >= active.issued, emitted < active.expires else { return }
                if playback.ordinal == 0 {
                    next += 1
                    playback.ordinal = next
                }
                var entry = event
                entry.play = playback.ordinal
                if events.count == 256 { events.removeFirst() }
                events.append(entry)
                if event.stage == .failure || event.stage == .stopped {
                    write()
                } else if !pending {
                    pending = true
                    queue.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
                        guard let self, self.pending else { return }
                        self.write()
                    }
                }
            }
        }

        private func write() {
            pending = false
            guard refresh() != nil, !events.isEmpty, let data = try? JSONEncoder().encode(events) else { return }
            try? data.write(to: output, options: .atomic)
        }
    }
}
