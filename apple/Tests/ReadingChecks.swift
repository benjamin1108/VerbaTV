import CoreText
import Foundation

extension Checks {
    @MainActor static func reading() throws {
        let old = #"{"targetColor":0,"sourceColor":1,"targetSize":2,"sourceSize":2,"placement":0,"transparency":60}"#
        var style = try JSONDecoder().decode(CaptionStyle.self, from: Data(old.utf8))
        require(style.avoidControls, "old profile defaults to avoidance")
        style.avoidControls = false
        let saved = try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(style))
        require(!saved.avoidControls, "persistent fixed subtitle position")
        func position(_ controls: CGFloat, avoid: Bool) -> CGFloat {
            CaptionLayout.top(height: 540, box: 80, unit: 1, spot: 0, margin: 34, controls: controls, avoid: avoid)
        }
        require(position(0, avoid: false) == 426 && position(230, avoid: false) == 426, "locked pause position")
        require(position(230, avoid: true) == 40 && position(60, avoid: true) == 390, "TV and mobile controls")
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let long = Array(repeating: "word", count: 18).joined(separator: " ")
        let wrapped = CaptionLayout.wrap(long, font: font, kern: 0, width: 836)
        let rows = wrapped.components(separatedBy: "\n")
        require(rows.count == 2 && rows[0] == rows[1] && rows.joined(separator: " ") == long, "fit balanced caption")
        let chinese = String(repeating: "字幕", count: 24)
        let bilingual = CaptionLayout.wrap(chinese + "\nOK", font: font, kern: 0.2, width: 400)
        require(bilingual.hasSuffix("\nOK") && bilingual.filter { $0 != "\n" } == chinese + "OK", "CJK line breaks")
        print("PASS caption sizing, balanced wrapping, profile migration and control avoidance")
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
        let track = [Cue(0, 1000, "A"), Cue(1160, 3140, "B"), Cue(2000, 3000, "C"), Cue(3140, 5000, "D")]
        for reviewed in [false, true] {
            var display = CaptionWindow(Timeline(track))
            let phrases = reviewed ? track.map { Phrase(text: "译" + $0.text) } : nil
            func frame(_ now: Int) -> (String, String) {
                let text = display.timeline.lookup(now).visible.map { "译" + track[$0].text } ?? ""
                return display.at(now, preview: text, proof: phrases, complete: reviewed)
            }
            require(frame(950) == ("A", "译A") && frame(1159) == ("A", "译A"), "bridge 160 ms")
            require(display.displayedIndex == 0 && frame(1160).0 == "B", "held source then new cue")
            require(frame(1010).0 == "B" && frame(1009).0.isEmpty, "jitter vs seek")
            require(frame(2000).0 == "C" && frame(3000) == ("C", "译C"), "short overlap tail")
            require(frame(3140).0 == "D" && frame(4600).0 == "D" && frame(5000).0.isEmpty, "clear at end")
            require(display.displayedIndex == nil, "no stale index")
        }
        let fragment = [Cue(0, 400, "We"), Cue(480, 1900, "agree.")]
        require(Speech.prepare(fragment, asr: false) == [Cue(0, 1900, "We agree.")], "manual fragment")
        let turns = [Cue(0, 400, "Yes."), Cue(480, 1900, "Alice: No.")]
        require(Speech.prepare(turns, asr: false) == turns && !Speech.joinable(turns, 0, 1), "speaker change")
        require(!Speech.joinable([Cue(0, 1000, "Ready?"), Cue(1000, 2000, "Yes")], 0, 1), "sentence end")
        let profile = Profile()
        var batch = TranslationBatch(cues: split, first: 0, count: 3, review: true)
        require(batch.maxLast(0) == 0, "200 ms silence exceeds 160 ms bridge")
        let close = [split[0], Cue(1160, 2300, "B"), split[2]]
        batch = TranslationBatch(cues: close, first: 0, count: 3, review: true)
        require(batch.targets.map(batch.maxLast) == [1, 1, 2], "allowed merge list")
        batch.allowMerges = false
        require(batch.maxLast(0) == 0, "no unsafe merges")
        let job = TranslationJob("example", "manual", profile, split, review: true)
        job.failed(InvalidReply("unsafe_merge_0_2"), batch)
        require(job.separateBatches == 4, "four conservative batches")
        let rolling = Speech.group([Cue(0, 1800, "we saw the city from above"),
                                    Cue(1800, 2900, "the city from above today.")])
        require(rolling.map(\.text).joined(separator: " ") == "we saw the city from above today.", "rolling suffix")
        print("PASS reading stability, 30s/8s transitions, seek, silence, late fill and conservative recovery")
    }
}
