import Foundation

extension Checks {
    @MainActor static func captionPipeline() async throws {
        var p = Profile(owner: UUID().uuidString)
        p.key = "test-only"
        p.model = "fixture"
        let cues = (0..<61).map { i in Cue(i*2000, i*2000+1800, "Talk with Dr. Liu \(i)") }
        let draft = TranslationJob("stream", "en/asr", p, cues, review: false, title: "Example")
        await draft.restore()
        let now = Date()
        draft.position = 24
        guard let first = draft.batch(urgent: false, now: now), let jump = draft.batch(urgent: true, now: now)
        else { fatalError("no stream") }
        require(first.first == 24 && first.count == 37 && !first.local, "prioritize playback")
        require(jump.local && jump.count == 4 && jump.first == 24, "seek excerpt")
        require(try first.input().contains("Liu 0") && first.input().contains("Liu 60"), "full draft context")
        require(try first.payload(p)["stream"] as? Bool == true, "streaming enabled")
        let rows = cues.indices.map { Phrase(text: "对话 \($0)") }
        draft.accept(0, rows)
        p.reviewEnabled = true
        let proof = TranslationJob("stream", "en/asr", p, cues, review: true, title: "Example")
        proof.draft = draft
        await proof.restore()
        proof.ready = .distantPast
        var prefix: String?
        var sizes = [Int]()
        while let batch = proof.batch(urgent: false, now: now) {
            sizes.append(batch.count)
            let text = try batch.input()
            let context = text.components(separatedBy: "\nRead-only")[0]
            require(text.contains("Example") && text.contains("Liu 0") && text.contains("Liu 60"), "full review context")
            require(prefix == nil || prefix == context, "stable prefix")
            prefix = context
            proof.accept(batch.first, Array(rows[batch.targets]))
        }
        require(sizes == [24,24,13] && proof.complete, "proof batches")
        let big = TranslationJob("fallback", "manual", p, cues, review: true)
        big.draft = draft
        await big.restore()
        big.ready = .distantPast
        let full = big.batch(urgent: false, now: Date())!
        big.failed(HTTPFailure(status: 413), full)
        let excerpt = big.batch(urgent: false, now: Date())!
        require(try excerpt.local && !excerpt.input().contains("Liu 60") && excerpt.input().contains("Liu 47"), "413 fallback")
        let group = [Cue(100,500,"I think"), Cue(550,1800,"we agree."), Cue(2000,4000,"Speaker: Yes.")]
        let initial: [Phrase?] = [Phrase(text:"我想"), Phrase(text:"我们同意"), Phrase(text:"对")]
        var batch = TranslationBatch(cues: group, first: 0, count: 3, review: true, drafts: initial)
        var stream = CaptionStream(batch, language: p.language)
        let partial = try stream.append(#"{"cues":[[0,1,"我想我们同意"],[2,2,"#)
        require(partial.count == 1 && partial[0].1.map(\.width) == [2,0], "row before response ends")
        _ = try stream.append(#""="]]}"#)
        let proofLines = try stream.finish()
        require(proofLines.last??.text == "对" && batch.maxLast(0) == 1, "single reuse, speaker boundary")
        batch.repair.insert(0)
        require((try? batch.validate([0,0,"="], expected: 0, language: p.language)) == nil && batch.maxLast(0) == 0,
                "repair must translate")
        require(CaptionReview.facts("May 2, 3 million, 20 percent") == CaptionReview.facts("5月2日，300万，百分之20"), "date, magnitude, percent")
        require(!CaptionReview.valid("not 20 GB", "不是20 GB", "20 GB", chinese: true), "negation")
        require(!CaptionReview.valid("20 GB", "20 GB", "20 MB", chinese: true), "units")
        var window = CaptionWindow(Timeline(group))
        func screen(_ at: Int, approved: [Phrase?]?) -> (String,String) {
            window.at(at, preview: "", proof: approved, complete: false, drafts: initial)
        }
        require(screen(100, approved: proofLines) == ("I think we agree.","我想我们同意"), "first source start")
        require(screen(1000, approved: proofLines).1 == "我想我们同意", "normal playback within group")
        require(screen(1799, approved: proofLines).1 == "我想我们同意" && screen(1800, approved: proofLines).1.isEmpty, "last source end")
        window = CaptionWindow(Timeline(group))
        require(screen(1600, approved: proofLines).1.isEmpty, "seek near tail suppresses flash")
        window = CaptionWindow(Timeline(group))
        _ = screen(100, approved: proofLines)
        require(screen(1750, approved: proofLines).1.isEmpty, "seek within a held group suppresses tail")
        var late = CaptionWindow(Timeline(group))
        let missing: [Phrase?] = [initial[0],nil,nil]
        _ = late.at(100, preview: "", proof: nil, complete: false, drafts: missing)
        require(late.at(100, preview: "", proof: proofLines, complete: true, drafts: initial).1 == "我想", "pause does not rewrite")
        require(late.at(550, preview: "", proof: proofLines, complete: true, drafts: initial).1 == "我们同意", "late AB cannot repeat A")
        print("PASS opt-in, streaming, 24/24/13 full context, 413 fallback, facts, grouped timing and seek")
    }
}
