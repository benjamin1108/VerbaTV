import SwiftUI

/// The local pairing URL is only ever rendered into the QR image.
struct TVPhonePrompt: View {
    @ObservedObject var editor: StudioSession
    let u: CGFloat
    @StateObject private var setup = PhoneSetup()
    @Environment(\.scenePhase) private var phase
    @FocusState private var manual: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 15*u) {
            Text("手机扫码输入密钥").font(.system(size: 22*u, weight: .medium))
            HStack(alignment: .center, spacing: 26*u) {
                Group {
                    if let url = setup.url {
                        QRCode(url: url).privacySensitive().accessibilityLabel("手机配对二维码")
                    } else if setup.issue == nil {
                        ProgressView()
                    } else {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 46*u)).foregroundStyle(Color.warning)
                    }
                }
                .frame(width: 224*u, height: 224*u)
                VStack(alignment: .leading, spacing: 8*u) {
                    status
                    Text("手机与电视连接同一可信家庭网络。用手机浏览器扫码并粘贴密钥，验证通过后在电视上选择模型并保存。")
                        .font(.system(size: 15*u)).lineSpacing(2*u)
                    if let url = setup.url {
                        let address = url.absoluteString.components(separatedBy: "#").first ?? ""
                        Text(verbatim: address).font(.system(size: 14*u)).privacySensitive()
                        Text("本机使用自签名证书。请核对地址和证书 SHA-256 指纹。无法核对或不一致时请改用遥控器。")
                            .font(.system(size: 13*u)).foregroundStyle(Color.secondaryText)
                        let fingerprint = setup.fingerprint
                        Text(verbatim: String(fingerprint.prefix(32)) + "\n" + String(fingerprint.dropFirst(32)))
                            .font(.system(size: 13*u, design: .monospaced)).lineLimit(2)
                            .minimumScaleFactor(0.72).foregroundStyle(Color.quiet).privacySensitive()
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 228*u)
            HStack(spacing: 12*u) {
                Button { setup.stop(); editor.prompt = .key } label: {
                    Text("改用遥控器输入").frame(maxWidth: .infinity).frame(height: 42*u)
                }.verbaButton(.primary, unit: u).focused($manual)
                if setup.issue != nil {
                    Button { start() } label: { Text("重新扫码").frame(width: 130*u, height: 42*u) }
                        .verbaButton(.secondary, unit: u)
                }
                if !editor.draft.key.isEmpty {
                    Button { setup.stop(); editor.prompt = .clear } label: {
                        Text("清除凭证").frame(width: 130*u, height: 42*u)
                    }.verbaButton(.secondary, unit: u)
                }
                Button { setup.stop(); editor.cancel() } label: {
                    Text("取消").frame(width: 122*u, height: 42*u)
                }.verbaButton(.secondary, unit: u)
            }
        }
        .onAppear { start(); DispatchQueue.main.async { manual = true } }
        .onDisappear { setup.stop() }
        .onChange(of: editor.draft.owner) { _, _ in setup.stop(); editor.cancel() }
        .onChange(of: editor.draft.provider) { _, _ in setup.stop(); editor.cancel() }
        .onChange(of: phase) { _, state in
            if state == .background { setup.stop(); editor.cancel() }
        }
    }

    @ViewBuilder private var status: some View {
        Group {
            if let issue = setup.issue {
                Text(issue).foregroundStyle(Color.warning).lineLimit(3)
            } else if let expiry = setup.expires, setup.url != nil {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    let seconds = max(0, Int(ceil(expiry.timeIntervalSince(c.date))))
                    Text(editor.draft.provider.label + "    ·    " + String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .monospacedDigit().foregroundStyle(Color.seaGlass)
                }
            } else {
                Text("正在准备安全连接…").foregroundStyle(Color.seaGlass)
            }
        }.font(.system(size: 17*u, weight: .medium))
    }

    private func start() {
        let original = editor.draft
        setup.start(original) { [weak editor] key, records in
            editor?.received(key, entries: records, original: original)
        }
    }
}
