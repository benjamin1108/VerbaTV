import Foundation

extension Checks {
    static func playbackDiagnostics() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("verba-playback-enable")
        let output = directory.appendingPathComponent("verba-playback-events.json")
        let journal = PlaybackDiagnostics.Journal(directory: directory)
        let first = PlaybackDiagnostics(journal: journal)
        let second = PlaybackDiagnostics(journal: journal)
        func markerText(_ text: String) throws { try Data(text.utf8).write(to: marker, options: .atomic) }
        func rows() throws -> [[String: Any]] {
            try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [[String: Any]] ?? []
        }
        func absent() -> Bool { !files.fileExists(atPath: output.path) }
        let now = Int(Date().timeIntervalSince1970)
        first.record(.request)
        await journal.flush()
        require(absent(), "playback diagnostics default off")
        for value in ["", "on", "\(now - 1)", "\(now + 901)", "\(now + 60) bad", String(repeating: "0", count: 4096)] {
            try markerText(value)
            try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(now))],
                                    ofItemAtPath: marker.path)
            first.record(.request)
            await journal.flush()
            require(absent(), "invalid or expired playback marker")
        }
        try markerText("\(now + 600)")
        try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -910)], ofItemAtPath: marker.path)
        first.record(.request)
        await journal.flush()
        require(absent(), "stale marker cannot enable capture")
        let substitute = directory.appendingPathComponent("substitute")
        try markerText("\(now + 600)")
        try files.moveItem(at: marker, to: substitute)
        try files.createSymbolicLink(at: marker, withDestinationURL: substitute)
        first.record(.request)
        await journal.flush()
        require(absent(), "do not follow a symlink to an unrelated file")
        try files.removeItem(at: marker)
        try markerText("\(now + 600)\n")
        let privateText = "private-example-token https://example.invalid/stream?video=fake-session-id"
        let privateError = NSError(domain: privateText, code: 99881,
                                   userInfo: [NSLocalizedDescriptionKey: privateText, NSFilePathErrorKey: privateText])
        first.record(.request, signedIn: true, position: 12.5, buffered: 1.25)
        first.record(.response, bytes: 1200, elapsedMS: 185, error: HTTPFailure(status: 403))
        second.record(.segment, status: 206, sabr: 3, error: StreamFault.refused)
        let url = URL(string: "https://example.invalid/private-example-token")!
        first.record(.preflight, error: URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: url]))
        second.record(.failure, signedIn: false, position: .nan, buffered: .infinity, status: -99,
                      sabr: 9999, bytes: -8, elapsedMS: Int.max, error: privateError)
        await journal.flush()
        let items = try rows()
        require(items.count == 5, "ordered playback events")
        let keys: Set<String> = ["date", "play", "stage", "signedIn", "positionMS", "bufferedMS",
                                 "status", "sabr", "bytes", "elapsedMS", "error"]
        for row in items {
            require(Set(row.keys).isSubset(of: keys), "only approved playback fields")
            require(row["date"] as? Int != nil && row["play"] as? Int != nil, "integer clock and playback ordinal")
            for (key, value) in row where key != "error" && key != "stage" {
                require(value is NSNumber, "no free text metadata")
            }
        }
        require(items.compactMap { $0["stage"] as? String } == ["request", "response", "segment", "preflight", "failure"],
                "typed phases in emission order")
        require(items.compactMap { $0["error"] as? String } == ["http", "refused", "timeout", "other"],
                "typed failures only")
        require(items[0]["play"] as? Int == items[3]["play"] as? Int &&
                items[0]["play"] as? Int != items[2]["play"] as? Int, "distinct playback ordinals")
        require(items[0]["signedIn"] as? Bool == true && items[4]["signedIn"] as? Bool == false,
                "only account selection boolean")
        require(items[0]["positionMS"] as? Int == 12500 && items[0]["bufferedMS"] as? Int == 1250,
                "finite position and contiguous buffer in milliseconds")
        require(items[1]["status"] as? Int == 403 && items[1]["elapsedMS"] as? Int == 185 &&
                items[1]["bytes"] as? Int == 1200 && items[2]["sabr"] as? Int == 3, "bounded metrics")
        require(Set(items[4].keys) == ["date", "play", "stage", "signedIn", "error"], "ignore malformed numbers")
        for fault in [StreamFault.sabrError, .verificationPending, .invalidConfig, .expired] {
            second.record(.segmentResponse, error: fault)
        }
        first.record(.failure, error: NSError(domain: "AVFoundationErrorDomain", code: -99999,
                                              userInfo: [NSLocalizedDescriptionKey: privateText]))
        await journal.flush()
        let categories = try rows().suffix(5).compactMap { $0["error"] as? String }
        require(categories == ["sabrError", "verificationPending", "invalidConfig", "expired", "avFoundation"],
                "SABR and player faults stay distinguishable without storing error details")
        for attachment in [false, true, nil] as [Bool?] {
            for code in 1...3 { first.recordVerification(status: code, attached: attachment, at: 64.682) }
        }
        await journal.flush()
        let protection = try rows().suffix(9)
        let expected = ["proofNotRequired", "proofPendingMissing", "proofMissing",
                        "proofOK", "proofPending", "proofInvalid", "checkUnknown", "checkUnknown", "checkUnknown"]
        require(protection.compactMap { $0["stage"] as? String } == expected, "verification evidence categories")
        require(protection.allSatisfy { Set($0.keys) == ["date", "play", "stage", "positionMS", "sabr"] },
                "record only the verdict and numeric timing, never credentials or message bodies")
        first.recordManifest(.absent)
        first.recordManifest(.rejected)
        first.recordManifest(.available)
        let endpoint = URL(string: "https://fixture.googlevideo.com/path?private=doNotRecord")!
        for code in [200, 206, 403] {
            let response = HTTPURLResponse(url: endpoint, statusCode: code, httpVersion: nil, headerFields: nil)!
            do {
                try SegmentStore.validateResponse(response, diagnostics: first)
                require(code != 403, "HTTP denial must be handled before UMP parsing")
            } catch let http as HTTPFailure {
                require(http.status == 403 && code == 403, "preserve the service HTTP status")
            }
        }
        await journal.flush()
        let transport = try rows().suffix(6)
        require(transport.compactMap { $0["stage"] as? String } ==
                ["hlsAbsent", "hlsRejected", "hlsAvailable", "sabrHTTP", "sabrHTTP", "sabrHTTP"],
                "manifest availability and transport status are independent")
        require(transport.compactMap { $0["status"] as? Int } == [200, 206, 403] &&
                transport.allSatisfy { Set($0.keys).isSubset(of: ["date", "play", "stage", "status"]) },
                "transport journal contains no URL, query, headers or UMP verdict")
        for n in 0..<300 { first.record(.segmentResponse, bytes: n) }
        await journal.flush()
        let bounded = try rows()
        require(bounded.count == 256 && bounded.first?["bytes"] as? Int == 44 &&
                bounded.last?["bytes"] as? Int == 299, "retain latest 256 events only")
        try markerText("\(now + 240)")
        second.record(.firstFrame)
        await journal.flush()
        let fresh = try rows()
        require(fresh.count == 1 && fresh.first?["stage"] as? String == "firstFrame", "new marker resets window")
        try files.removeItem(at: marker)
        first.record(.stopped)
        await journal.flush()
        require(absent(), "marker removal expires the playback file")
        print("PASS opt-in playback diagnostics, expiry, privacy, ordering and bounded retention")
    }
}
