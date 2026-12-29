import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

struct QRCode: View {
    let value: String
    init(url: URL) { value = url.absoluteString }
    init(text: String) { value = text }
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .interpolation(.none).resizable().scaledToFit()
            } else {
                ProgressView().tint(.black)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(20).background(.white, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityLabel("二维码")
        .task(id: value) {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(value.utf8)
            filter.correctionLevel = "M"
            guard let output = filter.outputImage else { return }
            image = CIContext().createCGImage(output, from: output.extent)
        }
    }
}
