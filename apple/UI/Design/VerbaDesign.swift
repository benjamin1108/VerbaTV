import SwiftUI

extension Color {
    init(rgb: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, opacity: alpha)
    }
    static let ink = Color(rgb: 0x080E17)
    static let snow = Color(rgb: 0xF4F8FA)
    static let seaGlass = Color(rgb: 0x5DE8D0)
    static let secondaryText = Color(rgb: 0xB5C3D3)
    static let quiet = Color(rgb: 0xA1B3C8)
    static let edge = Color(rgb: 0x263446)
    static let warning = Color(rgb: 0xFFAA90)
    static let videoTile = Color(rgb: 0x111E2C)
}

enum VerbaType {
    // The static font instances in Android have these internal PostScript names.
    static let target = "NotoSansSC-Thin"
    static let source = "PlusJakartaSans-Regular"
    static func latin(_ size: CGFloat) -> Font { .custom(source, fixedSize: size) }
}

struct VerbaBackground: View {
    var body: some View {
        GeometryReader { size in
            RadialGradient(colors: [Color(rgb: 0x183140), Color(rgb: 0x0E1A29), .ink],
                           center: UnitPoint(x: 0.78, y: 0.2), startRadius: 0, endRadius: size.size.width * 0.65)
        }
        .ignoresSafeArea()
    }
}

struct VerbaArtwork: View {
    // Android artwork is copied as a loose PNG, outside the Apple asset catalog.
    private static let poster: UIImage = {
        let path = Bundle.main.path(forResource: "verba_preview", ofType: "png") ?? ""
        return UIImage(contentsOfFile: path) ?? UIImage()
    }()

    var body: some View {
        GeometryReader { area in
            Image(uiImage: Self.poster)
                .resizable().scaledToFill()
                .frame(width: area.size.width, height: area.size.height)
                .clipped()
        }
    }
}

struct VerbaMark: View {
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 48, y: size.height / 48)
            var p = Path()
            p.move(to: .init(x: 2, y: 7))
            p.addLine(to: .init(x: 13, y: 7))
            p.addQuadCurve(to: .init(x: 17.6, y: 10), control: .init(x: 16, y: 7))
            p.addLine(to: .init(x: 30.6, y: 35.5))
            p.addLine(to: .init(x: 28.6, y: 39))
            p.addQuadCurve(to: .init(x: 24, y: 41.5), control: .init(x: 27.5, y: 41.5))
            p.addQuadCurve(to: .init(x: 19.1, y: 38.6), control: .init(x: 20.4, y: 41.5))
            p.closeSubpath()
            c.fill(p, with: .color(Color(rgb: 0x2CB3B6)))
            p = Path()
            p.move(to: .init(x: 45.9, y: 7))
            p.addLine(to: .init(x: 29.2, y: 38))
            p.addQuadCurve(to: .init(x: 24, y: 41.5), control: .init(x: 27.4, y: 41.5))
            p.addQuadCurve(to: .init(x: 19.1, y: 38.6), control: .init(x: 20.6, y: 41.5))
            p.addLine(to: .init(x: 16.9, y: 34.5))
            p.addLine(to: .init(x: 30.3, y: 10.4))
            p.addQuadCurve(to: .init(x: 35.4, y: 7), control: .init(x: 32, y: 7))
            p.closeSubpath()
            c.fill(p, with: .color(.seaGlass))
            p = Path()
            p.move(to: .init(x: 2, y: 7))
            p.addLine(to: .init(x: 13, y: 7))
            p.addQuadCurve(to: .init(x: 17.6, y: 10), control: .init(x: 16, y: 7))
            p.addLine(to: .init(x: 20.1, y: 15))
            p.addLine(to: .init(x: 10.1, y: 21.9))
            p.closeSubpath()
            c.fill(p, with: .color(Color(rgb: 0xB0FFF0)))
        }
        .accessibilityHidden(true)
    }
}

struct VerbaBrand: View {
    let unit: CGFloat
    var body: some View {
        HStack(spacing: 6 * unit) {
            VerbaMark().frame(width: 34 * unit, height: 34 * unit)
            Text("Verba TV").font(.system(size: 22 * unit, weight: .medium))
        }.foregroundStyle(Color.snow)
    }
}

struct CaptionMark: View {
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 36, y: size.height / 36)
            var p = Path(roundedRect: CGRect(x: 2, y: 7, width: 29, height: 24), cornerRadius: 5.5)
            for (x,y,to) in [(8,18,15),(8,24,12),(17,24,25)] {
                p.move(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: to, y: y))
            }
            c.stroke(p, with: .color(.seaGlass), style: .init(lineWidth: 2.5, lineCap: .round))
            c.fill(Path(ellipseIn: .init(x: 18, y: -1, width: 18, height: 18)), with: .color(.ink))
            p = Path()
            p.move(to: CGPoint(x: 27, y: 0))
            p.addQuadCurve(to: CGPoint(x: 35, y: 8), control: CGPoint(x: 28, y: 7))
            p.addQuadCurve(to: CGPoint(x: 27, y: 16), control: CGPoint(x: 28, y: 9))
            p.addQuadCurve(to: CGPoint(x: 19, y: 8), control: CGPoint(x: 26, y: 9))
            p.addQuadCurve(to: CGPoint(x: 27, y: 0), control: CGPoint(x: 26, y: 7))
            c.fill(p, with: .color(.seaGlass))
        }.accessibilityHidden(true)
    }
}

struct SearchWave: View {
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 128, y: size.height / 54)
            for (i, h) in [1,6,2,10,17,9,16,24,9,20,12,5,3,1].enumerated() {
                let edge = i < 3 || i > 10
                let color = edge ? Color(rgb: 0x527894) : ((5...8).contains(i) ? .seaGlass : Color(rgb: 0x43B9D0))
                let x = [5,14,23,32,41,50,59,69,78,87,96,105,114,123][i]
                var p = Path()
                p.move(to: .init(x: x, y: 27 - h))
                p.addLine(to: .init(x: x, y: 27 + h))
                c.stroke(p, with: .color(color), style: .init(lineWidth: edge ? 4 : 5, lineCap: .round))
            }
        }.accessibilityHidden(true)
    }
}


extension Double {
    var mediaTime: String {
        guard isFinite, self > 0, self < 1e10 else { return "0:00" }
        let seconds = Int(self)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
