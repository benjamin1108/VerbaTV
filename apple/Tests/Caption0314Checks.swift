import Foundation

/// Mock URLProtocol supporting transient timeout retries, EmptyBudget thinking fallback, and multi-video background queue tests.
private final class Mock0314Protocol: URLProtocol, @unchecked Sendable {
    struct CallRecord {
        let url: String
        let system: String
        let user: String
        let body: JSON
    }

    private static let lock = NSLock()
    private static var handler: ((Int, CallRecord) throws -> [String])?
    private static var count = 0
    private static var records = [CallRecord]()

    static func install(_ fn: @escaping (Int, CallRecord) throws -> [String]) {
        lock.withLock {
            count = 0
            records.removeAll()
            handler = fn
        }
    }

    static var totalCalls: Int { lock.withLock { count } }
    static var history: [CallRecord] { lock.withLock { records } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private static func readBody(_ request: URLRequest) -> String {
        if let data = request.httpBody { return data.string }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var out = Data()
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buf.deallocate() }
        while stream.hasBytesAvailable {
            let n = stream.read(buf, maxLength: 4096)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out.string
    }

    override func startLoading() {
        let bodyText = Self.readBody(request)
        let body = Data(bodyText.utf8).json
        let url = request.url!
        let gemini = url.absoluteString.contains("streamGenerateContent")
        let sys: String
        let usr: String
        if gemini {
            sys = (body.object("systemInstruction")["parts"] as? [JSON])?.first?.str("text") ?? ""
            usr = ((body["contents"] as? [JSON])?.first?["parts"] as? [JSON])?.first?.str("text") ?? ""
        } else {
            let msgs = body["messages"] as? [JSON] ?? []
            sys = msgs.first?.str("content") ?? ""
            usr = msgs.last?.str("content") ?? ""
        }
        let rec = CallRecord(url: url.absoluteString, system: sys, user: usr, body: body)
        let (callNum, fn) = Self.lock.withLock { () -> (Int, ((Int, CallRecord) throws -> [String])?) in
            Self.count += 1
            Self.records.append(rec)
            return (Self.count, Self.handler)
        }
        do {
            let events = try fn?(callNum, rec) ?? []
            let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            for raw in events {
                if raw == "SLEEP_120MS" {
                    Thread.sleep(forTimeInterval: 0.12)
                    continue
                }
                client?.urlProtocol(self, didLoad: Data((raw + "\n\n").utf8))
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

extension Checks {
    private static func extractVer(_ text: String) -> String {
        let ns = text as NSString
        let exp = try! NSRegularExpression(pattern: #"version:\s*([0-9a-f]{12})|终审版本\s+([0-9a-f]{12})"#)
        guard let hit = exp.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return "" }
        return hit.range(at: 1).location != NSNotFound
            ? ns.substring(with: hit.range(at: 1))
            : ns.substring(with: hit.range(at: 2))
    }

    @MainActor static func caption0314() async throws {
        try checkAsrAndManualProvenance0314()
        try checkNumbersAndQuantities0314()
        try checkDraftSequenceAndRepair0314()
        try checkSparsePatchRepairsAndChoices0314()
        try checkWakeSchedulingAndScreens0314()
        try await checkRetryThinkingAndBackgroundQueue0314()
        print("PASS 0.3.14 Apple 1:1 parity: ASR/VTT dedup, quantities, DraftSequence, multi-span CaptionPatch, wake timing and 5-video background queue")
    }

    private static func checkAsrAndManualProvenance0314() throws {
        // 1. Source provenance: kind != "asr" even with a.en vssId is rejected/not treated as ASR.
        let spoof = CaptionSource([
            "baseUrl": "https://www.youtube.com/api/timedtext?v=test&lang=en",
            "vssId": "a.en",
            "kind": "standard",
        ])
        require(spoof == nil, "conflicting vssId a.en + non-asr kind rejected")

        // 2. WebVTT whitespace-preserving rolling echo + sound boundary + <v> voice tag preservation.
        let vtt = """
        WEBVTT

        00:01.000 --> 00:02.500
        we invited<00:01.400><c> our</c><00:01.800><c> friend</c>
         

        00:02.500 --> 00:02.560
        we invited our friend
         

        00:02.560 --> 00:04.200
        we invited our friend
        to<00:03.100><c> test</c><00:03.600><c> this.</c><00:03.900><c> [Music]</c>

        00:04.200 --> 00:04.250
        to test this. [Music]
         

        00:04.250 --> 00:06.800
        to test this. [Music]
        It<00:05.500><c> worked.</c>
        """
        let rawAsr = try CaptionParser.parse(vtt, asr: true)
        let preparedAsr = CaptionRhythm.prepareTrack(rawAsr, kind: "en/asr")
        require(preparedAsr.removedRollups >= 2, "removed carried and post-music rolling echoes")
        let joined = preparedAsr.cues.map(\.text).joined(separator: " ")
        require(joined == "we invited our friend to test this. It worked.",
                "no duplicated rolling phrase across blank-bottom carry and [Music]: \(joined)")
        require(preparedAsr.cacheKind == "en/asr-speech-v1", "speech-v1 cache kind when rollups removed")

        // 3. Manual overlapping dual-speaker cues must NEVER be deduplicated or flattened.
        let manualRaw = [
            Cue(1000, 3500, "Wait for it"),
            Cue(1500, 3500, "Wait for it"),
        ]
        let preparedManual = CaptionRhythm.prepareTrack(manualRaw, kind: "en/manual")
        require(preparedManual.removedRollups == 0 && preparedManual.cues.count == 2,
                "manual overlapping duplicate cues preserved intact")
    }

    private static func checkNumbersAndQuantities0314() throws {
        // ASR th000, calendar dates vs modal May, Chinese numerals + co-occurring English number words.
        require(CaptionReview.sameNumbers("Over a th000 people.", "超过1000人。"), "ASR th000 normalized to 1000")
        require(CaptionReview.sameNumbers("On May 12, 2024 we launched 3 tests.", "我们在2024年5月12日启动了3项测试。"),
                "calendar date paired before remaining numbers")
        require(CaptionReview.sameNumbers("You may see 3 options.", "你可能会看到3个选项。"),
                "modal verb 'may' not mistaken for May month")
        require(CaptionReview.sameNumbers("10 days, two days ago,", "十天、两天前，"),
                "Arabic digit + English number word rendered as Chinese numerals")
        require(!CaptionReview.sameNumbers("Only 24 frames.", "只有二十四帧和两帧。"),
                "hallucinated extra Chinese numeral rejected")
        require(CaptionReview.missingNegation("We haven't forgotten that day.", "我们已经忘了那一天。"),
                "detects lost English negation in Chinese draft")

        // CaptionQuantities 17-unit distinct reordering vs unit swap / sequence guard.
        require(CaptionQuantities.compatible("Transferred 2 GB in 5 seconds.", "用5秒传输了2 GB。"),
                "distinct unit-bound quantities may reorder naturally in Chinese")
        require(CaptionQuantities.compatible("Runs at 60 fps with 12 ms latency.", "延迟12毫秒，运行在每秒60帧。"),
                "每秒60帧 matches 60 fps with distinct ms latency")
        require(!CaptionQuantities.compatible("Transferred 2 GB in 5 seconds.", "用2秒传输了5 GB。"),
                "swapped numbers across GB and seconds rejected")
        require(!CaptionQuantities.compatible("Latency dropped from 20 ms to 5 ms.", "延迟从5毫秒降到了20毫秒。"),
                "same-unit sequence order reversal rejected")
    }

    private static func checkDraftSequenceAndRepair0314() throws {
        // Early stop on unanchored 2-col draft stream withholds unbound tail after last landmark.
        let cues = [
            Cue(0, 1500, "Welcome everyone."),
            Cue(1600, 3200, "Testing 42 samples today."),
            Cue(3300, 4800, "Look at the first chart"),
            Cue(4900, 6400, "and the second curve."),
            Cue(6500, 8000, "Final conclusion."),
        ]
        var confirmed = [Int: String]()
        var previews = [Int: String]()
        let seq = DraftSequence(cues: cues, missing: IndexSet(0..<5), first: 0) { id, text in
            confirmed[id] = text
        }
        seq.preview = { id, text in previews[id] = text }
        try seq.accept(id: 0, text: "欢迎大家。", anchored: false)
        try seq.accept(id: 1, text: "今天测试42个样本。", anchored: false)
        try seq.accept(id: 2, text: "看看第一张图表和第二条曲线。", anchored: false)
        try seq.accept(id: 3, text: "最终结论。", anchored: false)
        // Model closed JSON cleanly at ID 3, omitting ID 4!
        try seq.finish(complete: true)
        require(seq.needsChecklist, "early stop triggers checklist recovery")
        require(confirmed[0] == "欢迎大家。" && confirmed[1] == "今天测试42个样本。",
                "imminent & landmark-confirmed prefix persisted")
        require(confirmed[2] == nil && confirmed[3] == nil && seq.missing == IndexSet([2, 3, 4]),
                "unbound suffix after last landmark withheld for checklist recovery")
        require(previews[2] != nil, "provisional rows were still previewed before early end")

        // DraftRepair detects duplicated phrase across continuation cut and marks both for separate fragment fetch.
        let repair = try DraftRepair(cues: cues, targets: IndexSet([2, 3, 4]))
        repair.add(id: 2, text: "看看第一张图表和第二条曲线")
        repair.add(id: 3, text: "和第二条曲线")
        repair.add(id: 4, text: "最终结论。")
        var repaired = [Int: String]()
        let sep = try repair.publish { id, text in repaired[id] = text }
        require(sep == IndexSet([2, 3]) && repaired[4] == "最终结论。" && repaired[2] == nil,
                "overlapping continuation rows isolated into separate single-fragment set")
    }

    private static func checkSparsePatchRepairsAndChoices0314() throws {
        // 30 cues so limit = 10; test [start,end,reason] expansion, unordered/duplicate IDs, multi-span packing >6 spans -> <=8 requests,
        // read-only gap context, shouldSkipSubBatch fault isolation, and dual-view CaptionChoices.
        let cues = (0..<30).map { i in
            Cue(i * 2000, i * 2000 + 1800, i == 5 ? "We haven't forgotten." : "Line number \(i) text.")
        }
        var drafts: [String?] = (0..<30).map { i in
            i == 5 ? "我们已经忘了。" : "第\(i)行初翻。"
        }
        drafts[10] = "抢译第11行。"
        drafts[11] = "错位第11行。"
        let plan = try CaptionPatch.create(cues: cues, drafts: drafts, language: "简体中文", title: "Demo", channel: "Lab")
        require(plan.input.contains("possible_negation_loss ID 5"), "pre-audit hint flags negation loss on ID 5")

        // 8 separate non-adjacent spans (IDs 1, 3, 5, 7, 10..11, 15, 19, 23 -> 9 rows across 8 spans > singleSpanLimit 6),
        // supplied out-of-order with a duplicate ID 5 and a 3-element range [10,11,"alignment"]!
        let diagJson = "{\"version\":\(CaptionJSON.quote(plan.version)),\"issues\":[[23,\"term\"],[5,\"term\"],[10,11,\"alignment\"],[1,\"meaning\"],[5,\"meaning\"],[3,\"repeat\"],[7,\"missing\"],[15,\"meaning\"],[19,\"term\"]]}"
        let repairs = try plan.repairs(diagJson)
        require(repairs.size <= CaptionRepairs.maxRequests && repairs.size < 8,
                "8 spans packed into <= \(CaptionRepairs.maxRequests) sub-batches (got \(repairs.size))")

        var sawSpan10 = false
        var batchIdx = 0
        while repairs.ready < repairs.size {
            let prompt = try repairs.input()
            let ver = try repairs.version()
            if batchIdx == 0 {
                // Intermediate gap row 2 between 1 and 3 must be present strictly as 只读!
                require(prompt.contains("只读 [2,"), "intermediate context row 2 marked strictly read-only")
                // Unauthorized edit to read-only row 2 must NOT be skippable!
                let illegalScope = "{\"version\":\"\(ver)\",\"replacements\":[[2,\"越权修改第2行。\"]]}"
                require(!repairs.shouldSkipSubBatch(illegalScope), "unauthorized scope violation is never skipped")
                let reply = prompt.contains("待校 [5,")
                    ? "{\"version\":\"\(ver)\",\"replacements\":[[5,\"我们并没有忘记。\"]]}"
                    : "{\"version\":\"\(ver)\",\"replacements\":[[1,\"已修正第1行译文。\"]]}"
                try repairs.take(reply)
            } else if prompt.contains("待校 [10,") {
                sawSpan10 = true
                // Simulate malformed numeric hallucination in this sub-batch -> shouldSkipSubBatch isolates it!
                let badNum = "{\"version\":\"\(ver)\",\"replacements\":[[10,\"抢译了999这个不存在的数字。\"]]}"
                require(repairs.shouldSkipSubBatch(badNum), "non-scope numeric error in multi-batch is skippable")
                try repairs.take(try repairs.skipCurrentJson())
            } else {
                try repairs.take(try repairs.skipCurrentJson())
            }
            batchIdx += 1
        }
        require(sawSpan10, "exercised multi-batch skip check on span 10..11")
        let proposed = try repairs.finish()
        require(proposed.count == 1, "valid batch edit preserved while failed sub-batch kept draft")
        let choices = try plan.choices(proposed)
        require(choices.count == 1 && choices.input.contains("逐行对照 [编号,状态,英文,原译,候选]:"),
                "CaptionChoices includes dual paragraph + per-row view")
        let finalResult = try choices.select("{\"version\":\(CaptionJSON.quote(choices.version)),\"choices\":[[0,\"use\"]]}")
        require(finalResult.count == 1, "CaptionChoices 'use' adopts verified edit")
        let reverted = try choices.select("{\"version\":\(CaptionJSON.quote(choices.version)),\"choices\":[[0,\"keep\"]]}")
        require(reverted.count == 0, "CaptionChoices 'keep' preserves original draft")
    }

    @MainActor private static func checkWakeSchedulingAndScreens0314() throws {
        let cues = [
            Cue(100, 1200, "First line."),
            Cue(1235, 2800, "Second line."),
            Cue(2820, 4400, "Third line."),
        ]
        let clock = CaptionClock(cues)
        // Paused -> 100 ms; Playing -> 8..40 ms aligned to nearest boundary!
        require(clock.nextWakeMs(50, speed: 1.0, playing: false) == 100, "paused wake is 100ms")
        require(clock.nextWakeMs(78, speed: 1.0, playing: true) == 22, "22ms until cue 0 start at 100ms")
        require(clock.nextWakeMs(97, speed: 1.0, playing: true) == 8, "minimum 8ms floor near boundary")
        require(clock.nextWakeMs(200, speed: 1.0, playing: true) == 40, "40ms cap inside active cue")
        require(clock.nextWakeMs(1160, speed: 2.0, playing: true) == 20, "speed 2x scales 40ms remaining to 20ms")

        // CaptionPatch.Screens defers contiguous shifted run [0, 1] when cue 0 was already shown in draft!
        var win = CaptionWindow(Timeline(cues))
        let screens = CaptionPatch.Screens()
        let drafts: [String?] = ["初翻零", "初翻一", "初翻二"]
        let plan = try CaptionPatch.create(cues: cues, drafts: drafts, language: "简体中文")
        let patch = try plan.validate(
            "{\"version\":\(CaptionJSON.quote(plan.version)),\"edits\":[[0,\"alignment\",\"对齐零\"],[1,\"alignment\",\"对齐一\"]]}")
        let l0 = win.atLine(200, rawIndex: 0, preceding: -1, drafts: drafts, cached: IndexSet([0, 1, 2]))
        require(screens.present(l0, changes: nil, drafts: drafts, cacheHit: false)?.text == "初翻零", "cue 0 shown in draft")
        // Patch arrives while cue 0 is visible -> cue 0 stays 初翻零, AND cue 1 (part of contiguous edited run 0..1) also defers!
        require(screens.present(l0, changes: patch, drafts: drafts, cacheHit: false)?.text == "初翻零", "no mid-cue rewrite")
        let l1 = win.atLine(1300, rawIndex: 1, preceding: 0, drafts: drafts, cached: IndexSet([0, 1, 2]))
        require(screens.present(l1, changes: patch, drafts: drafts, cacheHit: false)?.text == "初翻一",
                "contiguous alignment partner cue 1 deferred so viewer never sees half-shifted pair")
        //Wait: cue 2 is ALSO contiguous in 0..2! Let's check: edits are 0, 1, 2 -> all 3 are contiguous, so deferThrough == 2!
        // Let's verify non-edited gap: if cue 1 is untouched and only 0 and 2 are edited, cue 2 adopts immediately!
        let splitScreens = CaptionPatch.Screens()
        var win2 = CaptionWindow(Timeline(cues))
        let nonAdjPatch = try plan.validate(
            "{\"version\":\(CaptionJSON.quote(plan.version)),\"edits\":[[0,\"meaning\",\"精校零\"],[2,\"meaning\",\"精校二\"]]}")
        let a0 = win2.atLine(200, rawIndex: 0, preceding: -1, drafts: drafts, cached: IndexSet([0, 1, 2]))
        _ = splitScreens.present(a0, changes: nil, drafts: drafts, cacheHit: false)
        _ = splitScreens.present(a0, changes: nonAdjPatch, drafts: drafts, cacheHit: false)
        let a2 = win2.atLine(2900, rawIndex: 2, preceding: 1, drafts: drafts, cached: IndexSet([0, 1, 2]))
        let p2 = splitScreens.present(a2, changes: nonAdjPatch, drafts: drafts, cacheHit: false)
        require(p2?.text == "精校二" && p2?.reviewed == true, "non-adjacent future cue 2 adopts patch cleanly at boundary")
    }

    @MainActor private static func checkRetryThinkingAndBackgroundQueue0314() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Mock0314Protocol.self]
        let session = URLSession(configuration: config)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("verba-0314-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            session.invalidateAndCancel()
            TranslationQueue.shared.reset()
            try? FileManager.default.removeItem(at: dir)
        }

        // 1. Verify deepseek-v4.1-flash-1214 policy: <=2 editable IDs uses thinking + EmptyBudget fallback,
        //    >2 editable IDs uses enable_thinking=false + json_object directly, and transient timeout retries once!
        var ds = Profile(owner: "u1")
        ds.provider = .beijing
        ds.model = "deepseek-v4.1-flash-1214"
        ds.key = "test-key"
        ds.reviewEnabled = true

        let payloadMany = CaptionService.encode(ds, instructions: CaptionRepairs.correct, input: "header\n可改编号 [1,2,3]\nv")
        require((payloadMany["enable_thinking"] as? Bool) == false
                && (payloadMany["response_format"] as? JSON)?.str("type") == "json_object",
                ">2 editable IDs disables thinking and enables json_object")
        let payloadFew = CaptionService.encode(ds, instructions: CaptionRepairs.correct, input: "header\n可改编号 [1,2]\nv")
        require((payloadFew["enable_thinking"] as? Bool) == true && payloadFew["response_format"] == nil,
                "<=2 editable IDs enables thinking initially")

        let track = [Cue(0, 1800, "First."), Cue(2000, 3800, "Second.")]
        let plan = try CaptionPatch.create(cues: track, drafts: ["第一。", "第二。"], language: "简体中文")
        var timedOutAuditOnce = false
        var sentEmptyBudgetOnce = false
        Mock0314Protocol.install { _, call in
            let ver = extractVer(call.user)
            if call.system == CaptionRepairs.audit {
                if !timedOutAuditOnce {
                    timedOutAuditOnce = true
                    throw URLError(.timedOut)
                }
                let msg = #"{"choices":[{"delta":{"content":"{\"version\":\""# + ver + #"\",\"issues\":[[1,\"meaning\"]]}"}},{"finish_reason":"stop"}]}"#
                return ["data: " + msg, "data: [DONE]"]
            }
            if call.system == CaptionRepairs.correct {
                if !sentEmptyBudgetOnce {
                    sentEmptyBudgetOnce = true
                    require((call.body["enable_thinking"] as? Bool) == true, "first 1-ID correct uses thinking")
                    return [#"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#, "data: [DONE]"]
                }
                require((call.body["enable_thinking"] as? Bool) == false
                        && (call.body["response_format"] as? JSON)?.str("type") == "json_object",
                        "EmptyBudget fallback disables thinking and adds json_object")
                let msg = #"{"choices":[{"delta":{"content":"{\"version\":\""# + ver + #"\",\"replacements\":[[1,\"第二句精校。\"]]}"}},{"finish_reason":"stop"}]}"#
                return ["data: " + msg, "data: [DONE]"]
            }
            if call.system == CaptionChoices.check {
                let msg = #"{"choices":[{"delta":{"content":"{\"version\":\""# + ver + #"\",\"choices\":[[0,\"use\"]]}"}},{"finish_reason":"stop"}]}"#
                return ["data: " + msg, "data: [DONE]"]
            }
            return ["data: [DONE]"]
        }
        let patchSvc = CaptionService()
        let patched = try await patchSvc.patch(ds, plan: plan, session: session)
        require(timedOutAuditOnce && sentEmptyBudgetOnce && patched.count == 1
                && patched.text(1, original: ["第一。", "第二。"]) == "第二句精校。",
                "transient URLError(.timedOut) retry + EmptyBudget non-thinking fallback succeeded")

        // 2. Cross-video background queue (maxTasks = 5): eviction of 6th, foreground preemption without double-counting,
        //    background completion into disk cache, warm cache reopen with 0 API calls, and reset() purge on account change.
        let queue = TranslationQueue.shared
        queue.reset()
        Mock0314Protocol.install { _, call in
            let ver = extractVer(call.user)
            if call.system == CaptionRepairs.audit {
                let msg = #"{"choices":[{"delta":{"content":"{\"version\":\""# + ver + #"\",\"issues\":[[1,\"meaning\"]]}"}},{"finish_reason":"stop"}]}"#
                return ["SLEEP_120MS", "data: " + msg, "data: [DONE]"]
            }
            if call.system == CaptionRepairs.correct {
                let msg = #"{"choices":[{"delta":{"content":"{\"version\":\""# + ver + #"\",\"replacements\":[[1,\"后台精校第二句。\"]]}"}},{"finish_reason":"stop"}]}"#
                return ["data: " + msg, "data: [DONE]"]
            }
            if call.system == CaptionChoices.check {
                let msg = #"{"choices":[{"delta":{"content":"{\"version\":\""# + ver + #"\",\"choices\":[[0,\"use\"]]}"}},{"finish_reason":"stop"}]}"#
                return ["data: " + msg, "data: [DONE]"]
            }
            // Anchored 2-cue draft response
            let msg = #"{"choices":[{"delta":{"content":"{\"cues\":[[0,\"First.\",\"后台初翻一。\"],[1,\"Second.\",\"后台初翻二。\"]]}"}},{"finish_reason":"stop"}]}"#
            return ["data: " + msg, "data: [DONE]"]
        }

        // Keep foreground busy while enqueueing 6 background tasks -> caps at 5, evicting vid-0!
        queue.setForeground(owner: ds.owner, video: "fg-live", busy: true)
        for i in 0..<6 {
            queue.enqueueBackground(BackgroundReviewTask(
                video: "vid-\(i)", kind: "en/asr", cues: track, profile: ds,
                title: "Video \(i)", channel: "Ch", epoch: queue.epoch,
                session: session, cacheDirectory: dir
            ))
        }
        require(queue.queuedCount == 5 && queue.evictedCount == 1,
                "6th background task evicts oldest beyond maxTasks=5")

        // Release foreground -> background starts vid-5; then preempt with foreground busy -> must stay at 5 without evicting vid-1!
        queue.setForeground(owner: ds.owner, video: "", busy: false)
        try await Task.sleep(for: .milliseconds(30))
        let evictedBeforePreempt = queue.evictedCount
        queue.setForeground(owner: ds.owner, video: "fg-interrupt", busy: true)
        require(queue.preemptedCount >= 1 && queue.queuedCount == 5 && queue.evictedCount == evictedBeforePreempt,
                "foreground preemption requeues active background task without double-counting or evicting")

        // Release foreground and let all 5 queued videos finish drafts + CaptionPatch into disk cache!
        queue.setForeground(owner: ds.owner, video: "", busy: false)
        for _ in 0..<300 {
            if queue.completedCount == 5 && queue.queuedCount == 0 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        require(queue.completedCount == 5 && queue.queuedCount == 0,
                "all 5 retained background videos completed drafts + patch (done=\(queue.completedCount))")

        // Reopen vid-5 in foreground CaptionClock -> instant warm cache hit with 0 extra network requests!
        let callsBeforeReopen = Mock0314Protocol.totalCalls
        let reopened = CaptionClock(track, session: session, cacheDirectory: dir)
        await reopened.begin("vid-5", kind: "en/asr", p: ds, title: "Video 5", channel: "Ch")
        require(reopened.read(2100).1 == "后台精校第二句"
                && reopened.debugInfo().current.contains("当前显示精校字幕 · 来自缓存")
                && Mock0314Protocol.totalCalls == callsBeforeReopen,
                "reopening background-completed video hits warm cache with 0 API calls")
        reopened.leave()

        // Account/settings reset purges queue and increments epoch so stale clocks never enqueue.
        queue.setForeground(owner: ds.owner, video: "fg", busy: true)
        queue.enqueueBackground(BackgroundReviewTask(
            video: "vid-stale", kind: "en/asr", cues: track, profile: ds,
            title: "Stale", channel: "Ch", epoch: queue.epoch, session: session, cacheDirectory: dir
        ))
        require(queue.queuedCount == 1, "queued before reset")
        queue.reset()
        require(queue.queuedCount == 0, "reset purges pending background tasks on account/settings change")
    }
}
