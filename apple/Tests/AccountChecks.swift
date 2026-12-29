import Foundation

extension Checks {
    static func authorization() throws {
        var fieldsTV: JSON = ["verification_url": "https://www.google.com/device", "user_code": "AbC-123",
                              "device_code": "example"]
        require(LoginCode(fieldsTV)?.complete == nil, "no invented Google parameters")
        fieldsTV["verification_uri_complete"] = "https://example.org/device"
        require(LoginCode(fieldsTV)?.complete == nil, "reject unrelated domain")
        fieldsTV["verification_uri_complete"] = "https://www.google.com/device?example=AbC-123"
        require(LoginCode(fieldsTV)?.complete?.absoluteString == fieldsTV.str("verification_uri_complete"),
                "use complete URI verbatim")
        let native = NativeAuthorization(clientID: "test.apps.googleusercontent.com")
        let query = URLComponents(url: native.url, resolvingAgainstBaseURL: false)!.queryItems!
        require(native.url.host == "accounts.google.com", "system authorization domain")
        require(query.contains(URLQueryItem(name: "code_challenge_method", value: "S256")), "S256")
        require(!native.url.absoluteString.contains(native.verifier), "verifier remains local")
        let callback = URL(string: native.redirect + "?state=" + native.state + "&code=example")!
        let fields = try native.exchange(callback)
        require(fields["code_verifier"] == native.verifier && fields["client_secret"] == nil, "installed app exchange")
        let another = NativeAuthorization(clientID: native.clientID)
        require((try? another.exchange(callback)) == nil, "reject callback from other attempt")
        for value in ["&code=twice", "&error=access_denied", "&state=wrong", "#untrusted"] {
            let altered = URL(string: callback.absoluteString + value)!
            require((try? native.exchange(altered)) == nil, "reject invalid return")
        }
        let foreign: JSON = [
            "installed": ["project_id": "unrelated", "client_id": native.clientID, "client_secret": "sample",
                          "token_uri": "https://oauth2.googleapis.com/token"],
        ]
        require((try? GoogleAuth.parseProject(foreign.data())) == nil, "foreign project is rejected")
        let row: JSON = ["snippet": ["title": "频道", "resourceId": ["channelId": "UC123"]] as JSON]
        let channels = GoogleAuth.parseCollection(["items": [row, row], "nextPageToken": "p"],
                                                  resource: "subscriptions", title: "订阅", cursor: nil)
        require(channels.items.map(\.id) == ["channel:UC123"] && channels.token == "p", "subscription id and cursor")
        let snippet: JSON = ["title": "视频", "channelId": "listOwner", "videoOwnerChannelId": "uploader",
                             "resourceId": ["videoId": "video"]]
        let clips = GoogleAuth.parseCollection(["items": [["snippet": snippet]], "nextPageToken": "p"],
                                              resource: "playlistItems", title: "视频", cursor: "p")
        require(clips.items.first?.channelID == "uploader" && clips.token == nil, "credit uploader and end pagination")
        let stamp = "2026-01-01T14:00:00Z"
        let upload: JSON = ["snippet": snippet, "contentDetails": ["videoPublishedAt": stamp]]
        let unpublished: JSON = ["snippet": snippet]
        let unavailable: JSON = ["snippet": ["title": "Unavailable"], "contentDetails": ["videoPublishedAt": stamp]]
        let updates = GoogleAuth.datedUploads(["items": [unpublished, upload, unavailable]])
        require(updates.count == 1 && updates.first?.0 == stamp && updates.first?.1.id == "video",
                "recent subscriptions omit unavailable clips and use the video publication date")
        print("PASS native OAuth callback, project isolation, channel collections and playlist ownership")
    }

    static func pairing() throws {
        let start = ContinuousClock.now
        let origin = "https://127.0.0.1:8443"
        var session = PairingSession(now: start)
        let other = PairingSession()
        require(session.ticket != other.ticket && session.ticket.count == 48, "one ticket per window")
        let get = Data("GET / HTTP/1.1\r\nHost: 127.0.0.1:8443\r\n\r\n".utf8)
        require(session.inspect(get, origin: origin) == .page, "GET")
        let post = "POST /submit HTTP/1.1\r\nHost: 127.0.0.1:8443\r\nOrigin: \(origin)\r\n"
            + "Content-Type: text/plain;charset=UTF-8\r\nContent-Length: 4\r\nX-Verba-Pair: \(session.ticket)\r\n\r\ntest"
        let invalid = [("Origin: ", "Origin: https://invalid/"), (session.ticket, other.ticket),
                       ("Content-Type:", "Content-Type: text/html\r\nContent-Type:"),
                       ("Content-Length:", "Transfer-Encoding: chunked\r\nContent-Length:"), ("test", "a b!")]
        for (old, new) in invalid {
            let data = Data(post.replacingOccurrences(of: old, with: new).utf8)
            guard case .failure = session.inspect(data, origin: origin) else { fatalError("accepted invalid input") }
        }
        let data = Data(post.utf8)
        require(session.attempts == 0, "invalid input never sent to provider")
        require(session.inspect(data.dropLast(), origin: origin) == .more, "partial body")
        var retry = session
        for _ in 0..<6 {
            require(retry.inspect(data, origin: origin) == .submit("test"), "retry within budget")
            require(retry.finish(422) == 422, "provider rejection")
        }
        require(retry.inspect(data, origin: origin) == .failure(429), "six attempts")
        require(session.inspect(data, origin: origin) == .submit("test"), "valid pairing")
        require(session.inspect(data, origin: origin) == .failure(409), "concurrent request")
        var expired = session
        require(expired.finish(200, now: start.advanced(by: .seconds(180))) == 410, "late validation")
        require(session.finish(200) == 200, "accepted")
        require(session.inspect(data, origin: origin) == .failure(409), "already consumed")
        require(!session.response(200).string.contains(session.ticket), "ticket absent from response")
        let local = try LocalIdentity(ip: "127.0.0.1")
        require(local.fingerprint.count == 64, "TLS identity")
        print("PASS local TLS identity, expiry, duplicate, malformed input, origin and six-attempt limit")
    }
}
