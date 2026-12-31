import Foundation

private actor PlaybackProbe {
    var owners: [String] = []
    var requests: [URLRequest] = []
    let failure: Int?

    init(_ failure: Int? = nil) { self.failure = failure }

    func access(_ owner: String) -> String {
        owners.append(owner)
        return "fixture-\(owner)-\(owners.count)"
    }

    func fetch(_ request: URLRequest) throws -> Data {
        requests.append(request)
        if let failure { throw HTTPFailure(status: failure) }
        let formats: [JSON] = [
            ["itag": 136, "height": 720, "mimeType": "video/mp4; codecs=\"avc1.example\""],
            ["itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\""]
        ]
        let media: JSON = ["adaptiveFormats": formats, "serverAbrStreamingUrl": "https://fixture.googlevideo.com/movie"]
        let config = ["videoPlaybackUstreamerConfig": "AQ=="]
        let response: JSON = [
            "streamingData": media,
            "playerConfig": ["mediaCommonConfig": ["mediaUstreamerRequestConfig": config]],
            "playabilityStatus": ["status": "OK"],
            "videoDetails": ["videoId": "public-test", "lengthSeconds": "300"],
            "responseContext": ["mainAppWebResponseContext": ["loggedOut": false]]
        ]
        return try response.data()
    }

    nonisolated var account: PlaybackAccount {
        PlaybackAccount(token: { await self.access($0) }, fetch: { try await self.fetch($0) })
    }
}

extension Checks {
    static func playbackAccountChecks() async throws {
        let probe = PlaybackProbe()
        let first = YouTube(owner: "one", playbackAccount: probe.account)
        let second = YouTube(owner: "two", playbackAccount: probe.account)
        let movie = try await first.player("public-test")
        _ = try await first.watchNext("public-test")
        _ = try await first.player("public-test")
        _ = try await second.player("public-test")
        let calls = await probe.requests
        let owners = await probe.owners
        require(owners == ["one", "one", "one", "two"] && calls.count == 4,
                "each playback operation resolves only the selected account")
        for (i, req) in calls.enumerated() {
            let path = i == 1 ? "next" : "player"
            require(req.url?.absoluteString == "https://www.youtube.com/youtubei/v1/\(path)?prettyPrint=false" &&
                    req.httpMethod == "POST" && !req.httpShouldHandleCookies &&
                    req.cachePolicy == .reloadIgnoringLocalCacheData, "account requests are fixed, uncached and isolated")
            require(req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-\(owners[i])-\(i+1)" &&
                    req.value(forHTTPHeaderField: "X-Goog-Visitor-Id") == nil &&
                    req.httpBody?.json.str("videoId") == "public-test" &&
                    req.httpBody?.string.contains("fixture-") == false &&
                    req.httpBody?.string.contains("visitorData") == false,
                    "fresh authorization on the request only, no anonymous fallback")
        }
        let media = DirectStreamRelay.Entry(target: URL(string: "https://media.googlevideo.com/media")!,
                                           userAgent: "test").request(range: "bytes=1024-4095")
        require(media.value(forHTTPHeaderField: "Authorization") == nil, "media never receives account credentials")
        print("PASS signed player and chapter requests, refreshed access, switched owner and media credential isolation")

        let source = try movie.stream(height: 720, audio: nil, service: first)
        defer { source.stop() }
        let spec = source.store.spec
        require(spec.client.userAgent == movie.userAgent && movie.userAgent == YouTube.tvAgent,
                "account player and segment request use the same client")
        let body = try Fields(spec.encode(position: 15_000, cookie: nil))
        let envelope = try Fields(body.data[19]!)
        let client = try Fields(envelope.data[1]!)
        require(client.number[16] == 7 && client.data[17]?.string == YouTube.tvVersion &&
                client.data[13] == nil && client.data[18] == nil, "no unrelated device in signed segments")
        require(movie.renewal(for: spec, service: second) == nil &&
                movie.renewal(for: spec, service: YouTube()) == nil, "reject cross-account and guest renewal")
        guard let renewal = movie.renewal(for: spec, service: first) else {
            fatalError("expected a same-account renewal")
        }
        let session = try await renewal.replacement(previous: Data([0]))
        let updated = await probe.requests
        require(session.configuration == Data([1]) && updated.count == 5 &&
                updated.last?.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-one-5",
                "renewal reads the current token of the original owner")
        _ = try await first.next("public-test", continuation: "page")
        let page = await probe.requests.last!
        require(page.httpBody?.json.str("continuation") == "page" && page.httpBody?.json["videoId"] == nil &&
                page.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-one-6", "signed comment paging")
        print("PASS same-account media context, playback renewal, chapter and comment continuity")

        for code in [401,403,429] {
            let denied = PlaybackProbe(code)
            do {
                _ = try await YouTube(owner: "one", playbackAccount: denied.account).player("public-test")
                require(false, "decline cannot turn into playback")
            } catch let failure as HTTPFailure {
                let count = await denied.requests.count
                require(failure.status == code && count == 1, "terminal decline without guest retry")
            }
        }
        for invalid in ["","bad\r\nvalue"] {
            let account = PlaybackAccount(token: { _ in invalid }, fetch: { _ in fatalError("invalid token sent") })
            do {
                _ = try await YouTube(owner: "one", playbackAccount: account).player("public-test")
                require(false, "missing credentials must not fall back to public playback")
            } catch is VerbaError {}
        }
        let rejected = PlaybackAccount(token: { _ in "fixture-only" }, fetch: { _ in
            Data(#"{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}},"playabilityStatus":{"status":"OK"},"videoDetails":{"videoId":"public-test"}}"#.utf8)
        })
        do {
            _ = try await YouTube(owner: "one", playbackAccount: rejected).player("public-test")
            require(false, "service reported logged out")
        } catch is VerbaError {}
        require(PlaybackAccount.recognized([:]) == nil, "absence of an acknowledgement is not a positive login")
        let unknown = PlaybackAccount(token: { _ in "fixture-only" }, fetch: { _ in
            Data(#"{"playabilityStatus":{"status":"OK"},"videoDetails":{"videoId":"public-test"}}"#.utf8)
        })
        do {
            _ = try await YouTube(owner: "one", playbackAccount: unknown).player("public-test")
            require(false, "unacknowledged account may not start public playback")
        } catch is VerbaError {}
        do {
            _ = try movie.stream(height: 720, audio: nil, service: second)
            require(false, "wrong owner cannot open the media session")
        } catch is VerbaError {}
        print("PASS signed playback stops on invalid credentials, explicit logout, 401, 403 and 429")
    }
}
