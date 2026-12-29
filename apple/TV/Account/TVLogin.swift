import SwiftUI

struct TVLogin: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation

    var body: some View {
        TVLoginPage(model: model, close: nav.pop)
    }
}

private struct TVLoginPage: View {
    @ObservedObject var model: VerbaModel
    @StateObject private var form: DeviceLogin
    @State private var copyMode = false
    init(model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        _form = StateObject(wrappedValue: DeviceLogin(model, close: close))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VerbaArtwork()
            LinearGradient(colors: [Color.ink, Color(rgb: 0x08111D, alpha: 0.94), Color(rgb: 0x09111D, alpha: 0.45)],
                           startPoint: .leading, endPoint: .trailing)
            VerbaBrand(unit: 2).offset(x: 128, y: 72)
            HStack(spacing: 80) {
                VStack(alignment: .leading, spacing: 24) {
                    if form.authorized {
                        Text("登录成功").font(.system(size: 64, weight: .medium))
                        Text(model.account).foregroundStyle(Color.seaGlass)
                    } else if let issue = form.issue {
                        Text("登录未完成").font(.system(size: 64, weight: .medium))
                        Text(issue).font(.system(size: 34)).foregroundStyle(Color.warning)
                    } else if let login = model.login {
                        Text("扫码登录 YouTube").font(.system(size: 72, weight: .medium))
                        Text(copyMode ? "扫码复制下方验证码，再切回登录二维码。在 Google 页面粘贴验证码并确认。"
                            : login.complete != nil ? "用手机扫描右侧二维码，核对验证码，在 Google 页面选择账号并确认。"
                            : "用手机扫码，在 Google 页面输入下方验证码并确认。也可以先扫码复制验证码。")
                            .font(.system(size: 34)).foregroundStyle(Color(rgb: 0xD7E4EC)).lineSpacing(8)
                        Text(login.url.absoluteString).font(.system(size: 30)).foregroundStyle(Color(rgb: 0xB1C6D7))
                            .padding(.top, 40)
                        Text(verbatim: login.code).font(.system(size: 60, weight: .medium)).tracking(4.8)
                            .lineLimit(1).minimumScaleFactor(0.68)
                            .foregroundStyle(Color.seaGlass).privacySensitive()
                    } else {
                        Text("正在准备登录…").font(.system(size: 72, weight: .medium))
                        ProgressView()
                    }
                    HStack(spacing: 20) {
                        Button(action: form.cancel) { Text("稍后登录").frame(width: 236, height: 90) }.verbaButton(.secondary)
                        if let login = model.login, login.complete == nil {
                            Button { copyMode.toggle() } label: {
                                Text(copyMode ? "返回登录二维码" : "扫码复制验证码").frame(width: 334, height: 90)
                            }.verbaButton(.secondary)
                        }
                        if form.issue != nil {
                            Button(action: form.begin) { Text("重试").frame(width: 180, height: 90) }.verbaButton(.primary)
                        }
                    }.padding(.top, 20)
                }
                .frame(width: 920, alignment: .leading)
                Spacer()
                if let login = model.login, form.issue == nil && !form.authorized {
                    Group {
                        if copyMode { QRCode(text: login.code) }
                        else { QRCode(url: login.complete ?? login.url) }
                    }
                    .id(copyMode).frame(width: 552, height: 552).privacySensitive()
                }
            }
            .padding(.leading, 128).padding(.trailing, 176).padding(.top, 72)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .onAppear(perform: form.begin)
        .onDisappear(perform: form.stop)
        .onChange(of: model.login?.code) { _, _ in copyMode = false }
        .tvBackAction(back)
    }

    private func back() {
        if copyMode { copyMode = false }
        else { form.cancel() }
    }
}

struct TVAccounts: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    @State private var removal: Account?
    var body: some View {
        TVSheet(title: "账号", subtitle: "当前账号    " + model.account, close: nav.pop) {
            ScrollView {
                VStack(spacing: 8) {
                    TVRow("登录账号", icon: "person.crop.circle.badge.plus") { nav.push(.login) }
                    TVRow("访客", icon: "person", selected: model.profile.owner == "guest") {
                        if model.profile.owner != "guest" { model.switchAccount("guest") }
                        nav.clear()
                    }
                    ForEach(model.accounts) { item in
                        HStack {
                            TVRow(item.name, icon: "person.crop.circle", selected: model.profile.owner == item.id) {
                                if model.profile.owner != item.id { model.switchAccount(item.id) }
                                nav.clear()
                            }
                            Button { removal = item } label: {
                                Image(systemName: "trash").frame(width: 78, height: 78)
                            }.verbaButton(.secondary).accessibilityLabel("移除账号")
                        }
                    }
                }
            }.frame(height: min(640, CGFloat(model.accounts.count + 2) * 88))
        }
        .alert("从本机移除 \(removal?.name ?? "")？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("移除", role: .destructive) { if let removal { model.removeAccount(removal.id) } }
            Button("取消", role: .cancel) {}
        }
    }
}
