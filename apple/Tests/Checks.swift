import Foundation

@main
struct Checks {
    static func require(_ condition: Bool, _ description: String) {
        guard condition else { fatalError("Failed: \(description)") }
    }
    static func parsing() throws {
        let json =
            #"{"events":[{"tStartMs":100,"dDurationMs":5200,"segs":[{"utf8":"It works."},{"utf8":" How?","tOffsetMs":2910}]}]}"#
        let cues = try CaptionParser.parse(json, asr: true)
        require(cues == [Cue(100, 3010, "It works."), Cue(3010, 5300, "How?")], "JSON3 timed words")
        let xml =
            #"<tt><body><p begin="00:00:02.100" end="4.2s">One<br/>two</p><p begin="5000ms" dur="500ms">Three</p></body></tt>"#
        require(
            try CaptionParser.parse(xml, asr: false) == [Cue(2100, 4200, "One\ntwo"), Cue(5000, 5500, "Three")],
            "TTML")
        let legacy = #"<transcript><text start="9" dur="1.25">A &amp;amp; B</text></transcript>"#
        require(try CaptionParser.parse(legacy, asr: false) == [Cue(9000, 10250, "A & B")], "legacy XML")
        let srv = #"<timedtext><body><p t="120" d="300"><s>word</s></p></body></timedtext>"#
        require(try CaptionParser.parse(srv, asr: true) == [Cue(120, 420, "word")], "srv3")
        let vtt = "WEBVTT\n\n00:00.000 --> 00:05.000\nI am here.<00:02.120><c> Are</c> you?\n"
        require(
            try CaptionParser.parse(vtt, asr: true) == [Cue(0, 2120, "I am here."), Cue(2120, 5000, "Are you?")],
            "VTT words")
        require((try? CaptionParser.parse("<!DOCTYPE tt><tt/>", asr: false)) == nil, "reject DTD")
        let prefix = "https://www.youtube.com/api/timedtext?"
        func source(_ address: String) -> CaptionSource? { CaptionSource(["baseUrl": address, "vssId": "a.en-US"]) }
        require(source(prefix + "sig=x%2By")?.url.absoluteString == prefix + "sig=x%2By&fmt=json3", "preserve source")
        require(source(prefix + "fmt=srv3")?.asr == true, "vss")
        for url in [
            prefix + "lang=zh", prefix + "%74lang=zh", "https://notyoutube.com/api/timedtext",
            "https://a@youtube.com/api/timedtext", prefix + "#x",
        ] {
            require(source(url) == nil, "reject invalid source")
        }
        print("PASS 5 timed formats, word clocks and track selection")
    }

    static func speech() {
        let input = [
            Cue(100, 1000, "When Dr. Lee"), Cue(1000, 2200, "arrived,\nI was"), Cue(2200, 3000, "already there."),
            Cue(3000, 5800, "What happened? We left."), Cue(6900, 7600, "[Music]"), Cue(8000, 9500, "a moment"),
            Cue(11100, 12600, "later"),
        ]
        let phrases = Speech.group(input)
        require(
            phrases.count == 6 && phrases[0] == Cue(100, 3000, "When Dr. Lee arrived, I was already there."),
            "titles and pause")
        require(phrases[1].end == phrases[2].start && phrases[1].text == "What happened?", "split")
        let rolling = Speech.group([
            Cue(0, 1200, "We will"), Cue(1200, 2100, "We will\nfinish"), Cue(2100, 2700, "it ."),
        ])
        require(rolling == [Cue(0, 2700, "We will finish it.")], "rolling")
        require(Speech.prepare(input, asr: false).first == input.first, "manual timing")
        let text =
            "When the audience arrived at the lighthouse the sky had cleared, but the boat was still too far from shore to be seen."
        let long = Speech.group([Cue(0, 8900, text)])
        require(long.allSatisfy { $0.text.utf16.count <= 78 && $0.end - $0.start <= 6200 }, "limits")
        require(long.map(\.text).joined(separator: " ") == text, "no truncation")
        require(Speech.display("[Music] Hi! [Applause]") == "Hi!" && Speech.display("（掌声）你好。") == "你好", "filter")
        require(Speech.display("U.S.") == "U.S." && Speech.display("(for real)...") == "(for real)...", "preserve")
        require("繁體電視".simplified("zh-CN") == "繁体电视" && "繁體の".simplified("zh-CN") == "繁體の", "display localization")
        print("PASS ASR grouping, manual timing, long sentence preservation and display")
    }

    static func batch() throws {
        let cues = [Cue(0, 500, "First"), Cue(550, 900, "second."), Cue(2000, 3500, "Enough?")]
        let review = TranslationBatch(cues: cues, first: 0, count: 3, review: true, drafts: cues.map { Phrase(text: $0.text) })
        let fast = TranslationBatch(cues: cues, first: 0, count: 3, review: false)
        require(review.targets.map(review.maxLast) == [1, 1, 2], "merge limits")
        func reply(_ rows: [[Any]]) throws -> JSON {
            let text = try (["cues": rows] as JSON).data().string
            return ["choices": [["message": ["content": text]]]]
        }
        let joined: [Any] = [0, 1, "整句"]
        let tail: [Any] = [2, 2, "够了吗？"]
        let complete = try review.decode(reply([joined, tail]))
        require(complete.map { $0?.width } == [2, 0, 1], "joined timeline")
        require((try? fast.decode(reply([joined, tail]))) == nil, "no preview join")
        let time = Timeline(cues)
        require(time.frame(530, lines: complete, joined: true) == ("First second.", "整句"), "proof gap")
        require(time.frame(530, lines: nil, joined: false) == ("", ""), "preview gap")
        require(time.frame(900, lines: complete, joined: true) == ("", ""), "exclusive end")
        require(Timeline([Cue(0, 5000, "long"), Cue(100, 300, "other")]).lookup(310).visible == 0, "overlap clock")
        do {
            _ = try review.decode(reply([joined, [1, 1, "竞争项"], tail]))
            fatalError("overlapping rows accepted")
        } catch let invalid as InvalidReply {
            require(invalid.partial == [nil, nil, Phrase(text: "够了吗？")], "partial retention")
        }
        require((try? review.decode(reply([[true, 0, "not ID"], tail]))) == nil, "strict number")
        let gem: JSON = [
            "candidates": [
                [
                    "content": [
                        "parts": [
                            ["text": "discard", "thought": true] as JSON,
                            ["text": #"{"cues":[[0,"甲"],[1,"乙"],[2,"丙"]]}"#],
                        ]
                    ]
                ]
            ]
        ]
        require(try fast.decode(gem).compactMap { $0?.text } == ["甲", "乙", "丙"], "gemini")
        print("PASS ambiguous batches, bounds, partial repair and bilingual intervals")
    }

    @MainActor static func jobs() async throws {
        var p = Profile(owner: UUID().uuidString)
        p.key = "test-only"
        p.model = "fixture"
        p.provider = .gemini
        require(p.key.isEmpty && p.model.isEmpty, "provider isolation")
        p.model = "gemini-test"
        let names = try await ModelDirectory.list(p) { page, token in
            if page == 1 {
                return [
                    "models": [
                        ["name": "models/gemini-audio", "supportedGenerationMethods": ["generateContent"]] as JSON,
                        ["name": "models/gemini-text", "supportedGenerationMethods": ["generateContent"]] as JSON,
                    ], "nextPageToken": "next",
                ]
            }
            require(page == 2 && token == "next", "pagination")
            return [
                "models": [["name": "models/gemini-test", "supportedGenerationMethods": ["generateContent"]] as JSON]
            ]
        }
        require(names == ["gemini-test", "gemini-text"], "modalities and selection")
        p.provider = .beijing
        require(p.model == "fixture", "slot restoration")
        let video = UUID().uuidString
        let cues = [Cue(20, 500, "One"), Cue(510, 1000, "two")]
        let disk = CaptionDisk.shared
        let drafts: [Phrase?] = [Phrase(text: "初稿"), Phrase(text: "第二句")]
        let (fastLog, _) = await disk.open(video, "en", p, cues, review: false)
        defer { try? FileManager.default.removeItem(at: fastLog.url) }
        let (log, _) = await disk.open(video, "en", p, cues, review: true, drafts: drafts)
        defer { try? FileManager.default.removeItem(at: log.url) }
        let lines = [Phrase(text: "一起", width: 2), Phrase(text: "一起", width: 0)]
        await disk.append(log, first: 0, phrases: lines, drafts: drafts)
        require(await disk.open(video, "en", p, cues, review: true, drafts: drafts).1 == lines, "cache replay")
        require(
            await disk.open(video, "en", p, [cues[0], Cue(510, 1000, "changed")], review: true, drafts: drafts).1 == [nil, nil],
            "changed source")
        require(await disk.open(video, "en", p, cues, review: false).1 == [nil, nil], "proof isolation")
        let queue = TranslationQueue.shared
        // 暂停网络调度，分别模拟命中缓存和同一句播放中收到精翻。
        queue.cooldown = .distantFuture
        require(await disk.open(video, "en", p, cues, review: true, drafts: [drafts[0], Phrase(text:"改动")]).1 == [nil,nil],
                "changed draft invalidates entire group")
        require(await disk.open(video, "en", p, [cues[0], Cue(510,1001,"two")], review: true, drafts: drafts).1 == [nil,nil],
                "changed end invalidates entire group")
        let (draftJournal, _) = await disk.openDrafts(video, "en", p, cues)
        defer { try? FileManager.default.removeItem(at: draftJournal.url) }
        await disk.appendDraft(draftJournal, index: 0, translated: "初稿")
        await disk.appendDraft(draftJournal, index: 1, translated: "第二句")
        let plan = try CaptionPatch.create(cues: cues, drafts: ["初稿", "第二句"], language: p.language)
        let patchStore = PatchStore(video, "en", p, plan: plan)
        defer { try? FileManager.default.removeItem(at: patchStore.url) }
        let validatedPatch = try plan.validate(
            "{\"version\":\(CaptionJSON.quote(plan.version)),\"edits\":[[0,\"meaning\",\"精校一\"],[1,\"meaning\",\"精校二\"]]}")
        require(await disk.savePatch(patchStore, result: validatedPatch), "persist patch store")
        let original = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p))
        require(!original.reviewEnabled && original.model == "fixture", "legacy profile opt-in")
        let off = CaptionClock(cues)
        await off.begin(video, kind: "en", p: original)
        require(queue.queuedCount == 0 && off.read(100).1 == "初稿第二句" && off.debugInfo().progress == "已翻译 2/2 条　仅初翻",
                "off bypasses review and cached patch")
        off.leave()
        p.reviewEnabled = true
        require(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p)).reviewEnabled, "opt-in persists")
        let clock = CaptionClock(cues)
        await clock.begin(video, kind: "en", p: p)
        require(clock.read(100).1 == "精校一精校二"
                && clock.debugInfo() == CaptionDebugInfo("当前显示精校字幕 · 来自缓存", "全片精校完成",
                                                         progress: "已翻译 2/2 条　已核对 2 条　修订 2 条"),
                "cached sparse patch and progress")
        clock.leave()
        var separate = cues
        separate[0].text += "."  // Sentence break, no speaker change. The 10 ms gap can be bridged.
        let (sepJournal, _) = await disk.openDrafts(video, "preview", p, separate)
        defer { try? FileManager.default.removeItem(at: sepJournal.url) }
        await disk.appendDraft(sepJournal, index: 0, translated: "初稿")
        await disk.appendDraft(sepJournal, index: 1, translated: "第二句")
        let sepPlan = try CaptionPatch.create(cues: separate, drafts: ["初稿", "第二句"], language: p.language)
        let sepStore = PatchStore(video, "preview", p, plan: sepPlan)
        defer { try? FileManager.default.removeItem(at: sepStore.url) }
        let screens = CaptionPatch.Screens()
        var win = CaptionWindow(Timeline(separate))
        let draftLine0 = win.atLine(100, rawIndex: 0, preceding: -1, drafts: ["初稿", "第二句"], cached: IndexSet([0, 1]))
        require(screens.present(draftLine0, changes: nil, drafts: ["初稿", "第二句"], cacheHit: false)?.text == "初稿",
                "cached preview before patch arrives")
        let latePatch = try sepPlan.validate(
            "{\"version\":\(CaptionJSON.quote(sepPlan.version)),\"edits\":[[1,\"meaning\",\"二\"]]}")
        let bridged = win.atLine(505, rawIndex: nil, preceding: 0, drafts: ["初稿", "第二句"], cached: IndexSet([0, 1]))
        require(screens.present(bridged, changes: latePatch, drafts: ["初稿", "第二句"], cacheHit: false)?.text == "初稿",
                "patch arriving mid-screen never rewrites held preview")
        let nextLine = win.atLine(510, rawIndex: 1, preceding: 1, drafts: ["初稿", "第二句"], cached: IndexSet([0, 1]))
        let presentedNext = screens.present(nextLine, changes: latePatch, drafts: ["初稿", "第二句"], cacheHit: false)
        require(presentedNext?.text == "二" && presentedNext?.reviewed == true, "new patch applied at screen boundary")
        queue.reset()
        require(!clock.debugInfo().detail.contains("约剩"), "no whole-video ETA")
        try await captionPipeline()
        try await captionTransport()
        try await caption0314()
        for i in 0...5 {
            let job = TranslationJob("\(i)", "manual", p, cues, review: true)
            queue.focus(job)
            queue.leave(job, at: job.entered.addingTimeInterval(16))
        }
        require(queue.jobs.count == 5 && queue.jobs.first?.video == "5", "five most recent jobs")
        let retained = queue.jobs[2]
        let resumed = queue.focus(TranslationJob(retained.video, "manual", p, cues, review: true))
        require(resumed === retained && queue.jobs.first === retained && queue.jobs.count == 5, "reuse same proof")
        retained.journal = log
        retained.ready = retained.entered.addingTimeInterval(2.2)
        require(queue.nextJob(at: retained.entered.addingTimeInterval(1.9)) == nil, "foreground warmup")
        require(queue.nextJob(at: retained.ready) === retained, "foreground proof first")
        queue.leave(retained, at: retained.entered.addingTimeInterval(1))
        require(!retained.cancelled && retained.retained, "short revisit preserves an earlier long watch")
        let changed = queue.focus(TranslationJob(retained.video, "manual", p, [cues[0]], review: true))
        require(changed !== retained && retained.cancelled, "new cue set cannot borrow active job")
        var other = p
        other.owner = "second-profile"
        let isolated = queue.focus(TranslationJob(retained.video, "manual", other, [cues[0]], review: true))
        require(changed.cancelled && isolated !== changed && queue.jobs.count == 1, "account boundary")
        let j = TranslationJob("short", "manual", p, cues, review: true)
        queue.focus(j)
        queue.leave(j, at: j.entered.addingTimeInterval(14))
        require(j.cancelled, "discard short view")
        let fast = TranslationJob(video, "manual", p, cues, review: false)
        let batch = TranslationBatch(cues: cues, first: 0, count: 2, review: false)
        fast.failed(InvalidReply("missing_1", [Phrase(text: "一"), nil]), batch)
        require(fast.lines[0]?.text == "一" && fast.pending == IndexSet(integer: 1) && fast.batchSize == 2, "repair")
        fast.journal = log
        fast.failed(HTTPFailure(status: 429, retry: 60), batch)
        require(queue.cooldown.timeIntervalSinceNow > 58, "429 cooldown")
        let retry = fast.status
        require(retry.warning && fast.done == 1 && retry.text.contains("请求过于频繁") && retry.text.contains("秒后重试"), "throttle status")
        fast.failed(HTTPFailure(status: 403), batch)
        require(fast.rejected && fast.stopped, "permanent error")
        require(fast.status.warning && fast.status.text.contains("授权失败") && fast.done == 1, "rejected status")
        queue.reset()
        print("PASS profile isolation, provider pagination, journal, queue retention, throttling and rejection")
    }

    static func wire() throws {
        let f = try Fields(field(1, 500) + field(12, "abc"))
        require(f.number[1] == 500 && f.data[12]?.string == "abc", "protobuf")
        require((try? StreamResponse(Data([21, 129]))) == nil, "short UMP")
        do {
            _ = try StreamResponse(Data([58, 2, 8, 3]))
            fatalError("required verification not surfaced")
        } catch StreamFault.refused {}
        let node: JSON = ["videoRenderer": ["videoId": "12345678901", "title": ["simpleText": "Example"]] as JSON]
        let feed = FeedParser.parse(["contents": [node, node]], title: "Results")
        require(feed.items.map(\.title) == ["Example"], "deduplicate")

        let visionRoot: JSON = [
            "playabilityStatus": ["status": "OK"],
            "videoDetails": ["videoId": "LXb3EKWsInQ", "lengthSeconds": "314"],
            "streamingData": [
                "hlsManifestUrl": "https://manifest.googlevideo.com/api/manifest/hls_variant/example/file/index.m3u8",
                "adaptiveFormats": [
                    [
                        "itag": 337, "height": 2160, "fps": 60, "bitrate": 28_000_000,
                        "mimeType": "video/webm; codecs=\"vp9.2\"",
                        "colorInfo": ["transferCharacteristics": "COLOR_TRANSFER_CHARACTERISTICS_SMPTEST2084"],
                        "url": "https://rr1---sn-test.googlevideo.com/videoplayback?itag=337",
                    ] as JSON,
                    [
                        "itag": 701, "height": 2160, "fps": 60, "bitrate": 25_000_000,
                        "mimeType": "video/mp4; codecs=\"av01.0.13M.10\"",
                        "url": "https://rr1---sn-test.googlevideo.com/videoplayback?itag=701",
                    ] as JSON,
                    [
                        "itag": 299, "height": 1080, "fps": 60, "bitrate": 6_000_000,
                        "mimeType": "video/mp4; codecs=\"avc1.64002A\"",
                        "url": "https://rr1---sn-test.googlevideo.com/videoplayback?itag=299",
                    ] as JSON,
                    [
                        "itag": 140, "bitrate": 128_000,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "audioTrack": ["displayName": "German", "id": "de.10", "audioIsDefault": false],
                        "url": "https://rr1---sn-test.googlevideo.com/videoplayback?itag=140&lang=de",
                    ] as JSON,
                    [
                        "itag": 140, "bitrate": 128_000,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "audioTrack": ["displayName": "English original", "id": "en-US.4", "audioIsDefault": true],
                        "url": "https://rr1---sn-test.googlevideo.com/videoplayback?itag=140&lang=en",
                    ] as JSON,
                ],
            ],
        ]
        let visionMovie = try Movie(visionRoot, userAgent: YouTube.visionAgent)
        require(visionMovie.heights == [2160, 1080], "4K adaptive ladder parsed")
        let pair4K = visionMovie.directPair(height: 0, audio: nil)
        require(pair4K?.height == 2160 && pair4K?.hdr == true, "auto selects 4K HDR VP9.2")
        require(pair4K?.video.absoluteString.contains("itag=337") == true, "prefers VP9.2 over AV1 for A15/Apple TV & MPV")
        require(pair4K?.audio?.absoluteString.contains("lang=en") == true, "selects original audio track over dubs")
        let av1Device = visionMovie.directPair(height: 2160, audio: nil) { $0.codec.hasPrefix("av01.") }
        require(av1Device?.height == 2160 && av1Device?.codec.hasPrefix("av01.") == true,
                "prefer a supported hardware codec at the selected resolution")
        let both = visionMovie.directPair(height: 2160, audio: nil) { _ in true }
        require(both?.hdr == true, "retain HDR when both codecs are accelerated")
        let fallback = visionMovie.directPair(height: 1080, audio: nil) { _ in false }
        require(fallback?.height == 1080, "retain quality when hardware support is unavailable")
        let pair1080 = visionMovie.directPair(height: 1080, audio: "German")
        require(pair1080?.height == 1080 && pair1080?.video.absoluteString.contains("itag=299") == true, "1080p prefers avc1")
        require(pair1080?.audio?.absoluteString.contains("lang=de") == true, "explicit audio track selection")
        print("PASS stream framing, explicit server refusal, renderer deduplication, 4K HDR direct pair selection")
    }

    #if os(tvOS) || os(macOS)
    static func tv4KSelection() throws {
        let origin = "https://rr1---sn-test.googlevideo.com/videoplayback?itag="
        let audio: JSON = ["itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                           "url": origin + "140", "bitrate": 128_000]
        func video(_ tag: Int, _ container: String, _ codec: String, _ rate: Int, height: Int = 2160) -> JSON {
            ["itag": tag, "height": height, "fps": 30, "bitrate": rate,
             "mimeType": "video/\(container); codecs=\"\(codec)\"", "url": origin + String(tag)]
        }
        func movie(_ videos: [JSON]) throws -> Movie {
            try Movie(["playabilityStatus": ["status": "OK"], "streamingData": ["adaptiveFormats": videos + [audio]]])
        }
        let vp9 = video(313, "webm", "vp9", 24_000_000)
        let av1 = video(401, "mp4", "av01.0.12M.08", 12_000_000)
        let h264 = video(137, "mp4", "avc1.640028", 4_000_000, height: 1080)
        let ladder = try movie([vp9, av1, h264])
        for tag in [313, 401] {
            let pair = ladder.directPair(height: 2160, audio: nil) { $0.itag == tag }
            require(pair?.video.absoluteString == origin + String(tag), "prefer accelerated 2160p track \(tag)")
        }
        for cap in [0, 2160] {
            let pair = ladder.directPair(height: cap, audio: nil) { $0.itag == 137 }
            require(pair?.height == 2160, "do not trade 4K for hardware-decoded 1080p")
        }
        let only = try movie([vp9]).directPair(height: 2160, audio: nil) { _ in false }
        require(only?.video.absoluteString == origin + "313", "keep the only 4K stream when software decoding is needed")

        // Synthetic IDs for alternate sample entries, independent of the provider's itag assignments.
        for (container, codec, label) in [
            ("mp4", "hvc1.1.6.L153.B0", "HEVC"), ("mp4", "hev1.2.4.L153.B0", "HEVC"),
            ("webm", "vp09.00.50.08", "VP9"), ("mp4", "vp09.00.50.08", "VP9"),
        ] {
            let candidate = video(9001, container, codec, 10_000_000)
            let options = try movie([vp9, av1, candidate, h264])
            guard let chosen = options.directPair(height: 0, audio: nil, accelerated: { $0.itag == 9001 }) else {
                fatalError("Missing 4K pair for \(codec)")
            }
            require(chosen.video.absoluteString == origin + "9001" && chosen.height == 2160,
                    "accelerated \(codec) wins over higher bitrate software 4K")
            require(chosen.audio?.absoluteString == origin + "140", "keep the independent AAC track")
            require(PlaybackStats(chosen).format.contains(label), "show \(label) in playback information")
            require(MediaTrack(candidate)?.isSABRCompatible == false, "extended direct formats stay out of SABR")

            let muxed = video(9002, container, codec + ", mp4a.40.2", 10_000_000)
            require(MediaTrack(muxed) == nil, "reject combined tracks in the split video path")
            var invalid = candidate
            invalid["height"] = nil
            require(MediaTrack(invalid) == nil, "do not misclassify video with missing height as audio")
            for address in ["", "https://example.org/video", "http://rr1.googlevideo.com/video"] {
                invalid = candidate
                invalid["url"] = address
                require(MediaTrack(invalid) == nil, "extended \(codec) needs a valid direct media URL")
            }
        }
        print("PASS Apple TV 4K hardware preference, resolution retention, HEVC and VP9 direct track validation")
    }
    #endif

    static func main() async throws {
        try parsing()
        try compareWithAndroid()
        speech()
        try batch()
        try await jobs()
        try wire()
        #if os(tvOS) || os(macOS)
        try tv4KSelection()
        #endif
        try await relay()
        try chapterNavigation()
        try bufferPolicy()
        dynamicWindow()
        try adaptationSafety()
        try await bufferRecovery()
        try await mediaTransport()
        try await chapterRecovery()
        filters()
        modelGuide()
        try authorization()
        tvCaptions()
        tvRelated()
        await tvSubscriptions()
        playbackRecovery()
        chapterMetadata()
        try await tvStreamFaults()
        try playbackSessionState()
        try await verification()
        try await continuity()
        try await resumeAndRefill()
        dynamicWindow()
        try playbackRequests()
        try mediaSelection()
        try await vodRoutes()
        try await parallelFragments()
        try highDefinitionSelection()
        try await indexedMedia()
        try await playbackDiagnostics()
        try await playbackAccountChecks()
        try await home()
        feedShapes()
        await browseSession()
        try pairing()
        try reading()
        try mobileInteractions()
    }
}
