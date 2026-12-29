import Foundation

extension Checks {
    @MainActor static func reading() throws {
        let cues = (0..<50).map { Cue($0 * 2000, $0 * 2000 + 2000, "Segment \($0)") }
        var window = CaptionWindow(Timeline(cues))
        var proof = [Phrase?](repeating: nil, count: cues.count)
        func line(_ now: Int, _ text: String = "live") -> String {
            window.at(now, preview: text, proof: proof, complete: false).1
        }
        for i in 0..<14 { proof[i] = Phrase(text: "review-\(i)") }
        require(line(0) == "live", "28s insufficient")
        for i in 14..<16 { proof[i] = Phrase(text: "review-\(i)") }
        for _ in 0..<100 { require(line(1800, "changed") == "live", "paused line") }
        require(line(2000) == "review-1", "30s enter")
        for i in 2...12 {
            _ = line(i*2000 - 1000)
            require(line(i*2000) == "review-\(i)", "hold to 8s")
        }
        _ = line(25000)
        require(line(26000) == "live", "below 8s")
        proof[16] = Phrase(text: "more")
        require(line(28000) == "live", "refill guard")
        require(line(70000) == "live", "seek")
        for i in 35..<50 { proof[i] = Phrase(text: "review-\(i)") }
        require(line(70500, "new") == "live" && line(15000) == "live", "no change mid-cue or after gap")
        require(line(70000) == "review-35", "seek back with lead")
        window = CaptionWindow(Timeline(cues))
        require(line(42100, "") == "" && line(43400) == "", "no late flash")
        require(line(44000, "") == "" && line(44500) == "live" && line(44900, "new") == "live", "fill once")
        let split = [Cue(0, 1000, "A"), Cue(1200, 2300, "B"), Cue(5000, 6200, "C")]
        var gap = CaptionWindow(Timeline(split))
        let merged = [Phrase(text: "AB", width: 2), Phrase(text: "AB", width: 0), Phrase(text: "C")]
        _ = gap.at(0, preview: "A", proof: nil, complete: false)
        require(gap.at(1100, preview: "", proof: merged, complete: true).0 == "", "no replay during silence")
        require(gap.at(1200, preview: "B", proof: merged, complete: true).1 == "B", "no repeated prefix")
        require(gap.at(5000, preview: "", proof: merged, complete: true).1 == "C", "finish at boundary")
        require(gap.at(1100, preview: "", proof: merged, complete: true).0 == "A B", "seek into group")
        let profile = Profile()
        var batch = TranslationBatch(cues: split, first: 0, count: 3, review: true)
        func allowed() throws -> [[Int]]? {
            let text = try batch.payload(profile).rows("messages").last?.str("content") ?? ""
            return Data(text.utf8).json["allowedMerges"] as? [[Int]]
        }
        require(try allowed() == [[0, 1]], "allowed merge list")
        batch.allowMerges = false
        require(try allowed() == nil, "no unsafe merges")
        let job = TranslationJob("example", "manual", profile, split, review: true)
        job.failed(InvalidReply("unsafe_merge_0_2"), batch)
        require(job.separateBatches == 4, "four conservative batches")
        let rolling = Speech.group([Cue(0, 1800, "we saw the city from above"),
                                    Cue(1800, 2900, "the city from above today.")])
        require(rolling.map(\.text).joined(separator: " ") == "we saw the city from above today.", "rolling suffix")
        print("PASS reading stability, 30s/8s transitions, seek, silence, late fill and conservative recovery")
    }
}
