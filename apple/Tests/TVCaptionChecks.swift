import Foundation

extension Checks {
    // Mirror Android TV 2511 CaptionWindowChecks with both visible lines asserted.
    static func tvCaptions() {
        let timeline = Timeline([Cue(0, 2000, "A"), Cue(2100, 4100, "B"), Cue(4261, 6300, "C")])
        var window = CaptionWindow(timeline, stabilizeEdges: true)
        func read(_ now: Int, _ value: String = "") -> (String, String) {
            window.at(now, preview: value, proof: nil, complete: false)
        }
        require(read(0) == ("A", ""), "show source before translation")
        require(read(500, "one") == ("A", "one"), "fill translation once")
        for _ in 0..<5000 { require(read(500, "new") == ("A", "one"), "pause is stable") }
        _ = read(1800, "new")
        require(read(2000) == ("A", "one"), "hold pair across 100ms gap")
        require(read(2100, "two") == ("B", "two"), "start next pair on time")
        require(read(2050) == ("B", "two"), "ignore clock wobble at boundary")
        require(read(1950, "old") == ("B", "two"), "ignore up to 150ms from high-water mark")
        _ = read(3500, "two")
        require(read(4100) == ("", ""), "clear at 161ms silence")
        require(read(4261, "three") == ("C", "three"), "advance after silence")
        _ = read(6200)
        require(read(6300) == ("", ""), "clear immediately at track end")
        require(read(2200, "cached") == ("B", "cached"), "rewind reselects cached translation")
        require(read(2000) == ("", ""), "rewind into gap clears pair")
        let edge = Timeline([Cue(0, 2000, "A"), Cue(2160, 4100, "B")])
        var short = CaptionWindow(edge, stabilizeEdges: true)
        _ = short.at(1900, preview: "", proof: nil, complete: false)
        require(short.at(2159, preview: "late", proof: nil, complete: false) == ("A", ""),
                "hold through 160ms gap without late fill")
        require(short.at(2160, preview: "two", proof: nil, complete: false) == ("B", "two"),
                "160ms gap ends on the next cue")
        var seek = CaptionWindow(edge, stabilizeEdges: true)
        _ = seek.at(0, preview: "one", proof: nil, complete: false)
        require(seek.at(2040, preview: "", proof: nil, complete: false) == ("", ""),
                "forward seek into gap never bridges")
        for tail in [100, 160, 161, 800] {
            let overlap = Timeline([Cue(0, 1600 + tail, "A"), Cue(600, 1600, "B")])
            var pair = CaptionWindow(overlap, stabilizeEdges: true)
            _ = pair.at(1500, preview: "two", proof: nil, complete: false)
            let frame = pair.at(1600, preview: "one", proof: nil, complete: false)
            require(frame == (tail <= 160 ? ("B", "two") : ("A", "one")), "overlap tail \(tail)ms")
            require(pair.at(1600 + tail, preview: "", proof: nil, complete: false) == ("", ""),
                    "clear overlap tail at end")
        }
        let combined = Timeline([Cue(0, 800, "A"), Cue(900, 1800, "B"), Cue(1900, 3200, "C")])
        let proof = [Phrase(text: "ab", width: 2), Phrase(text: "ab", width: 0), Phrase(text: "c")]
        var merged = CaptionWindow(combined, stabilizeEdges: true)
        _ = merged.at(1500, preview: "two", proof: proof, complete: true)
        require(merged.at(1800, preview: "", proof: proof, complete: true) == ("A B", "ab"),
                "bridge the complete proof pair")
        require(merged.at(1900, preview: "", proof: proof, complete: true) == ("C", "c"),
                "release bridge at next proof boundary")
        var mobile = CaptionWindow(timeline, stabilizeEdges: false)
        _ = mobile.at(1900, preview: "one", proof: nil, complete: false)
        require(mobile.at(2000, preview: "", proof: nil, complete: false) == ("", ""),
                "mobile gap behavior unchanged")
        for measured: CGFloat in [200, 836, 920, 1710] {
            let tv = CaptionTypography.scale(available: 836, measured: measured, fixed: true)
            let phone = CaptionTypography.scale(available: 836, measured: measured, fixed: false)
            require(tv == 1, "TV fixed type at measured width \(measured)")
            require(phone == min(1, max(0.8, 836 / measured)), "mobile scale at measured width \(measured)")
        }
        print("PASS tvOS short gaps, overlap tails, clock corrections, proof pairs and fixed type")
    }
}
