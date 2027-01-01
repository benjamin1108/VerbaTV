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

    private(set) var mediaCount = 0
    func refuseMedia(_ request: URLRequest) throws -> Data {
        mediaCount += 1
        let body = try Fields(request.httpBody ?? Data())
        guard request.value(forHTTPHeaderField: "Authorization") == nil,
              request.httpMethod == "POST", body.data[5] == Data([1]),
              request.httpShouldHandleCookies == false,
              request.cachePolicy == .reloadIgnoringLocalCacheData else {
            throw StreamFault.invalidConfig
        }
        throw HTTPFailure(status: 403)
    }

    nonisolated var account: PlaybackAccount {
        PlaybackAccount(token: { await self.access($0) }, fetch: { try await self.fetch($0) })
    }
}

extension Checks {
    static func playbackAccountChecks() async throws {
        try compareVODResolutions()
        let unused = PlaybackAccount(token: { _ in fatalError("guest token lookup") },
                                    fetch: { _ in fatalError("guest endpoint access") })
        for owner in ["guest", ""] {
            let unsigned = YouTube(owner: owner, playbackAccount: unused)
            do {
                _ = try await unsigned.player("public-test")
                require(false, "no anonymous VOD resolution")
            } catch is VerbaError {}
            do {
                _ = try await unsigned.next("public-test")
                require(false, "no anonymous VOD continuation")
            } catch is VerbaError {}
        }
        print("PASS guest and missing profile stop before VOD and related lookups")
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
            let client = req.httpBody?.json.path("context", "client") ?? [:]
            require(req.url?.absoluteString == "https://www.youtube.com/youtubei/v1/\(path)?prettyPrint=false" &&
                    req.httpMethod == "POST" && !req.httpShouldHandleCookies &&
                    req.cachePolicy == .reloadIgnoringLocalCacheData, "account requests are fixed, uncached and isolated")
            require(client.str("clientName") == "TVHTML5" &&
                    client.str("clientVersion") == (i == 1 ? YouTube.tvVersion : YouTube.tvPlayerVersion) &&
                    req.value(forHTTPHeaderField: "X-Youtube-Client-Name") == "7",
                    "signed VOD and watch-next requests always use TVHTML5, never WEB or VISIONOS")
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

        try movie.requireAccount(first, videoID: "public-test")
        for (service, id) in [(second, "public-test"), (first, "different"), (YouTube(), "public-test")] {
            do {
                try movie.requireAccount(service, videoID: id)
                require(false, "VOD cannot change video or owner")
            } catch is VerbaError {}
        }
        let listing: JSON = ["playabilityStatus": ["status": "OK"], "videoDetails": ["videoId": "public-test"]]
        for unbound in [try Movie(listing), try Movie(listing, playbackOwner: "one")] {
            do {
                try unbound.requireAccount(first, videoID: "public-test")
                require(false, "a replay cannot inherit a visitor or unconfirmed grant")
            } catch is VerbaError {}
        }
        require(!media.httpShouldHandleCookies && media.cachePolicy == .reloadIgnoringLocalCacheData,
                "direct media uses only the selected response without cached credentials")
        let pair = DirectMediaPair(video: media.url!, audio: nil, userAgent: "test",
                                   height: 2160, hdr: true, fps: 30)
        require(pair.useTVFastFilters, "4K30 HDR uses the sustained output settings")
        func filters(_ height: Int, _ fps: Int, _ hdr: Bool) -> Bool {
            DirectMediaPair(video: media.url!, audio: nil, userAgent: "", height: height,
                            hdr: hdr, fps: fps).useTVFastFilters
        }
        require(filters(2160, 60, false) && filters(2160, 50, true) && !filters(1080, 60, true)
                && !filters(2160, 30, false), "preserve fast 4K60 path, avoid changing unrelated modes")
        print("PASS account-bound VOD startup, replay checks and tvOS 4K filter selection")
        let source = try movie.stream(height: 720, audio: nil, service: first)
        defer { source.stop() }
        let spec = source.store.spec
        require(spec.client.userAgent == movie.userAgent && movie.userAgent == YouTube.tvPlayerAgent,
                "account player and segment request use the same client")
        let body = try Fields(spec.encode(position: 15_000, cookie: nil))
        let envelope = try Fields(body.data[19]!)
        let client = try Fields(envelope.data[1]!)
        require(client.number[16] == 7 && client.data[17]?.string == YouTube.tvPlayerVersion &&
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

        // Reproduce a confirmed player response followed by a denied first
        // media request. No server traffic and no re-resolution on the denial.
        let initial = PlaybackProbe()
        let service = YouTube(owner: "one", playbackAccount: initial.account)
        let accepted = try await service.player("public-test")
        let relay = try accepted.stream(height: 0, audio: nil, service: service,
                                        fetch: { try await initial.refuseMedia($0) })
        defer { relay.stop() }
        for _ in 0..<2 {
            do { try await relay.store.prepare(); fatalError("denied startup succeeded") }
            catch let error as HTTPFailure {
                require(error.status == 403 && !error.playbackAuthorization, "media verdict retained after player OK")
            }
        }
        let issued = await initial.mediaCount
        let resolutions = await initial.requests.count
        require(issued == 1 && resolutions == 1, "no repeat, alternate identity or guest fallback after a first 403")
        print("PASS same-account successful metadata and terminal first media refusal, with no re-resolution")
        for code in [401,403,429] {
            let denied = PlaybackProbe(code)
            do {
                _ = try await YouTube(owner: "one", playbackAccount: denied.account).player("public-test")
                require(false, "decline cannot turn into playback")
            } catch let failure as HTTPFailure {
                let count = await denied.requests.count
                require(failure.status == code && count == 1, "terminal decline without guest retry")
                require(failure.playbackAuthorization == (code != 429), "account and segment refusals are distinguishable")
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

        try await verifyTVPlayerChallenge()
    }

    private static func verifyTVPlayerChallenge() async throws {
        let prepared = try TVPlayerChallenge.Prepared(
            playerPath: "/s/player/fixture01/tv-player-es6.vflset/tv-player-es6.js",
            signatureTimestamp: 20802,
            preprocessed: #"""
                _result.n = function(v) { return "tvn_" + v.split("").reverse().join(""); };
                _result.sig = function(v) { return "tvs_" + v; };
            """#)
        actor RequestBox {
            var items = [URLRequest]()
            func append(_ req: URLRequest) { items.append(req) }
        }
        let box = RequestBox()
        let signedAccount = PlaybackAccount(
            token: { "token-\($0)" },
            fetch: { req in
                await box.append(req)
                if req.url?.path.hasSuffix("/next") == true {
                    return try ([
                        "responseContext": ["mainAppWebResponseContext": ["loggedOut": false]],
                        "currentVideoEndpoint": ["watchEndpoint": ["videoId": "iDEarfzu7PU"]],
                    ] as JSON).data()
                }
                let formats: [JSON] = [
                    [
                        "itag": 337, "height": 2160, "width": 3840, "fps": 30, "bitrate": 24_090_204,
                        "contentLength": "2400000000",
                        "mimeType": "video/webm; codecs=\"vp9.2\"",
                        "url": "https://rr1---sn-test.googlevideo.com/videoplayback?itag=337&n=rawVideoN&sparams=itag",
                    ],
                    [
                        "itag": 140, "bitrate": 129_487, "contentLength": "12000000",
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "signatureCipher": "s=rawAudioS&sp=sig&url=https%3A%2F%2Frr1---sn-test.googlevideo.com%2Fvideoplayback%3Fitag%3D140%26n%3DrawAudioN",
                    ],
                    [
                        "itag": 299, "height": 1080, "width": 1920, "fps": 60, "bitrate": 5_000_000,
                        "mimeType": "video/mp4; codecs=\"avc1.64002a\"",
                        "signatureCipher": "s=badHost&sp=sig&url=https%3A%2F%2Fevil.example.com%2Fvideo%3Fn%3DrawBad",
                    ],
                ]
                return try ([
                    "playabilityStatus": ["status": "OK"],
                    "videoDetails": ["videoId": "iDEarfzu7PU", "lengthSeconds": "7622"],
                    "responseContext": ["mainAppWebResponseContext": ["loggedOut": false]],
                    "playerConfig": ["mediaCommonConfig": ["mediaUstreamerRequestConfig": ["videoPlaybackUstreamerConfig": "AQ=="]]],
                    "streamingData": [
                        "adaptiveFormats": formats,
                        "serverAbrStreamingUrl": "https://rr1---sn-test.googlevideo.com/videoplayback?sabr=1&n=rawSabrN",
                    ],
                ] as JSON).data()
            },
            challenge: { prepared }
        )
        let yt = YouTube(owner: "tv-user", playbackAccount: signedAccount)
        let resolved = try await yt.player("iDEarfzu7PU")
        _ = try await yt.watchNext("iDEarfzu7PU")
        let captured = await box.items
        require(captured.count == 2, "one signed player and one signed next request")
        let playerBody = captured[0].httpBody?.json ?? [:]
        require(playerBody.path("playbackContext", "contentPlaybackContext").num("signatureTimestamp") == 20802 &&
                playerBody.path("playbackContext", "devicePlaybackCapabilities")["supportXhr"] as? Bool == false &&
                playerBody.path("playbackContext", "devicePlaybackCapabilities")["supportsVp9Encoding"] as? Bool == true &&
                captured[1].httpBody?.json["playbackContext"] == nil,
                "signed player carries matching signatureTimestamp and supportXhr=false; next stays clean")
        require(resolved.accountConfirmed && resolved.directFormats.count == 2,
                "decipheredgooglevideo tracks admitted while non-googlevideo cipher host is rejected")
        require(resolved.remote?.absoluteString.contains("n=tvn_NrbaSwar") == true,
                "SABR endpoint n-parameter transformed with the same TV player script")
        guard case let .file(pair, heights, _, _) = try resolved.source(height: 0, audio: nil) else {
            fatalError("expected 4K HDR direct file route after TV n/sig deciphering")
        }
        require(pair.height == 2160 && pair.hdr && heights.first == 2160 &&
                pair.video.absoluteString.contains("n=tvn_NoediVwar") &&
                pair.audio?.absoluteString.contains("n=tvn_NoiduAwar") == true &&
                pair.audio?.absoluteString.contains("sig=tvs_rawAudioS") == true &&
                pair.userAgent == YouTube.tvPlayerAgent,
                "4K HDR VP9 video and ciphered AAC audio deciphered for DirectStreamRelay + MPV")
        print("PASS TV player signatureTimestamp, n/sig challenge solving, 4K HDR selection and host isolation")
    }
}
