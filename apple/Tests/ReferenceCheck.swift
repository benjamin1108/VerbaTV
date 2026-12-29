import Foundation

extension Checks {
    static func compareWithAndroid() throws {
        let url = URL(fileURLWithPath: "apple/Tests/android-reference.tsv")
        let rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        require(rows.count == 120, "Android corpus length")
        for (index, line) in rows.enumerated() {
            let columns = line.components(separatedBy: "\t")
            let raw = try columns[1...18].map { value in
                let parts = value.components(separatedBy: ",")
                guard parts.count == 3, let start = Int(parts[0]), let end = Int(parts[1]),
                      let text = Data(base64Encoded: parts[2]) else { throw VerbaError("Invalid input") }
                return Cue(start, end, text.string)
            }
            let actual = Speech.prepare(raw, asr: columns[0] == "asr")
            let expected = Array(columns.dropFirst(20))
            let result = actual.enumerated().map { i, cue in
                let text = Data(cue.text.utf8).base64EncodedString()
                let visible = Data(Speech.display(cue.text).utf8).base64EncodedString()
                let pair = Speech.joinable(actual, i, i + 1) ? "1" : "0"
                let triple = Speech.joinable(actual, i, i + 2) ? "1" : "0"
                return "\(cue.start),\(cue.end),\(text),\(visible),\(pair)\(triple)"
            }
            require(expected == result, "Android parity row \(index + 1)\n\(expected)\n\(result)")
        }
        print("PASS Android comparison, 120 tracks / 2160 input cues, exact times, text, display, merge limits")
    }
}
