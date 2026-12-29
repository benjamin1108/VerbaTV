import SwiftUI

struct OpeningScene: View {
    let title: String
    let channel: String

    var body: some View {
        GeometryReader { size in
            let u = size.size.width / 960
            let v = size.size.height / 540
            ZStack(alignment: .topLeading) {
                Canvas { c, size in
                    c.scaleBy(x: u, y: v)
                    let rect = Path(CGRect(x: 0, y: 0, width: 960, height: 540))
                    c.fill(rect, with: .radialGradient(.init(colors: [Color(rgb: 0x153B46), Color(rgb: 0x070D17)]),
                                                       center: .init(x: 820, y: 115), startRadius: 0, endRadius: 680))
                    for i in 0..<3 {
                        let x: CGFloat = 494 + 118 * CGFloat(i)
                        var fold = Path()
                        fold.move(to: .init(x: x - 220, y: 554))
                        fold.addCurve(to: .init(x: x + 262, y: -12),
                                      control1: CGPoint(x: x + 13, y: 431 - CGFloat(i)*33),
                                      control2: CGPoint(x: x + 64, y: 192 - CGFloat(i)*42))
                        fold.addLine(to: .init(x: 970, y: -12))
                        fold.addLine(to: .init(x: 970, y: 554))
                        fold.closeSubpath()
                        let mid = i == 1 ? Color(rgb: 0x46CCBF, alpha: 0.416) : Color(rgb: 0x2C89A5, alpha: 0.188)
                        let ramp = Gradient(stops: [.init(color: Color(rgb: 0x40C7B0, alpha: 0.086), location: 0),
                                                    .init(color: mid, location: 0.30),
                                                    .init(color: Color(rgb: 0x0C223A, alpha: 0.63), location: 0.65),
                                                    .init(color: Color(rgb: 0x081221, alpha: 0.898), location: 1)])
                        c.fill(fold, with: .linearGradient(ramp, startPoint: .init(x: x + 65, y: 180),
                                                           endPoint: .init(x: x + 240, y: 300)))
                    }
                    c.fill(rect, with: .linearGradient(.init(colors: [Color(rgb: 0x060C16, alpha: 0.94), .clear]),
                                                       startPoint: .init(x: 200, y: 510), endPoint: .init(x: 825, y: 82)))
                }
                Text(title.isEmpty ? "Verba TV" : title.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 28*u, weight: .medium)).foregroundStyle(Color(rgb: 0xF0F5F9))
                    .lineLimit(1).frame(width: 790*u, alignment: .leading).offset(x: 62*u, y: 381*v)
                if !channel.isEmpty {
                    Text(channel).font(.system(size: 15*u)).foregroundStyle(Color(rgb: 0xACBECA))
                        .lineLimit(1).frame(width: 650*u, alignment: .leading).offset(x: 63*u, y: 427*v)
                }
            }
        }.allowsHitTesting(false)
    }
}

struct WaitingDots: View {
    var unit: CGFloat
    var small: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1/30)) { tick in
            Canvas { c, _ in
                let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.45) / 1.45 * 2 * .pi
                c.scaleBy(x: unit, y: unit)
                for i in 0..<3 {
                    let wave = pow(0.5 + 0.5 * cos(phase - Double(i)*1.05), 3)
                    let opacity = (76 + 179 * wave) / 255
                    let radius = (small ? 1.8 : 2.4) + 0.65 * wave
                    let x = (small ? 5.0 : 10.0) + Double(i)*(small ? 8.0 : 11.0)
                    let y = 12 - 1.5 * wave
                    let dot = CGRect(x: x - radius, y: y - radius, width: radius*2, height: radius*2)
                    c.fill(Path(ellipseIn: dot), with: .color(.init(rgb: 0x7DF1D9, alpha: opacity)))
                }
            }
        }
        .frame(width: (small ? 26 : 42)*unit, height: 24*unit)
        .accessibilityLabel("正在加载")
    }
}

struct BufferIndicator: View {
    @ObservedObject var player: Playback
    let live: Bool
    let unit: CGFloat

    private var status: (String, String?) {
        guard player.av.currentItem != nil else { return ("正在连接", nil) }
        guard player.buffered.isFinite && player.buffered > 0 else { return ("正在缓冲", nil) }
        if live { return ("正在缓冲", String(format: "%.1fs", floor(player.buffered * 10) / 10)) }
        guard let progress = player.progress, progress.isFinite else { return ("正在缓冲", nil) }
        let amount = Int(min(100, progress * 100))
        return amount >= 100 ? ("准备播放", nil) : ("正在缓冲", "\(amount)%")
    }
    var body: some View {
        let value = status
        HStack(spacing: 8*unit) {
            VerbaMark().frame(width: 20*unit, height: 20*unit)
            Text(value.0).font(.system(size: 14*unit, weight: .medium)).foregroundStyle(Color.snow)
            Spacer(minLength: 0)
            if let metric = value.1 {
                Text(metric).font(VerbaType.latin(13*unit)).foregroundStyle(Color(rgb: 0x82F0DB))
            } else { WaitingDots(unit: unit, small: true) }
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .padding(.horizontal, 12*unit).frame(width: 149*unit, height: 40*unit)
        .background(LinearGradient(colors: [Color(rgb: 0x1A3039, alpha: 0.9), Color(rgb: 0x0C141E, alpha: 0.88)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(rgb: 0xC6FFF6, alpha: 0.25), lineWidth: 0.7*unit))
        .allowsHitTesting(false)
    }
}
