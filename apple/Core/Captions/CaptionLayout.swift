import CoreText
import Foundation

enum CaptionLayout {
    // 换行后按内容的固有宽度绘制，避免把整个可用宽度当成字幕黑底。
    static func wrap(_ text: String, font: CTFont, kern: CGFloat, width: CGFloat) -> String {
        guard width > 0, !text.isEmpty else { return text }
        let value = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTKernAttributeName as String): kern,
        ])
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        func ranges(_ limit: CGFloat, maxLines: Int = .max) -> [NSRange] {
            var start = 0
            var lines = [NSRange]()
            while start < value.length, lines.count <= maxLines {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, limit)
                let length = count > 0 ? count : (text as NSString).rangeOfComposedCharacterSequence(at: start).length
                lines.append(NSRange(location: start, length: length))
                start += length
            }
            return lines
        }
        var lines = ranges(width)
        guard lines.count > 1 else { return text }
        // 不增加行数的前提下均衡长短行，保留单词和组合字符。
        if lines.count <= 6 {
            var low: CGFloat = 0
            var high = width
            for _ in 0..<6 {
                let mid = (low + high) / 2
                let trial = ranges(mid, maxLines: lines.count)
                if trial.count <= lines.count {
                    lines = trial
                    high = mid
                } else { low = mid }
            }
        }
        return lines.map { (text as NSString).substring(with: $0).trimmed }.joined(separator: "\n")
    }

    static func top(height: CGFloat, box: CGFloat, unit: CGFloat, spot: Int, margin: CGFloat,
                    controls: CGFloat, avoid: Bool) -> CGFloat {
        let normal = spot == 4 ? margin : spot == 3 ? (height - box) / 2 : height - margin - box
        let ceiling = height - controls - 10 * unit
        if avoid, spot != 4, controls > 0, normal + box > ceiling {
            if controls <= height / 4 { return max(0, ceiling - box) }
            return max(0, min(normal, max(18 * unit, min(40 * unit, ceiling - box))))
        }
        return max(0, normal)
    }
}
