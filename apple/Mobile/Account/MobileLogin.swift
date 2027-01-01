import SwiftUI

struct MobileLogin: View {
    @ObservedObject var model: VerbaModel
    @StateObject private var form: DeviceLogin

    init(model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        _form = StateObject(wrappedValue: DeviceLogin(model, close: close))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 9) {
                        VerbaMark().frame(width: 30, height: 30)
                        Text("Verba")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                    }

                    if form.authorized {
                        Label("Google 账号授权成功", systemImage: "checkmark.circle.fill")
                            .font(.title3.bold())
                            .foregroundStyle(Color.mobileAccent)
                        Text(model.account)
                            .font(.subheadline)
                            .foregroundStyle(Color.snow)
                    } else if let issue = form.issue {
                        Text(issue)
                            .font(.subheadline)
                            .foregroundStyle(Color.warning)
                        Button("重新发起登录", action: form.begin)
                            .buttonStyle(.borderedProminent)
                            .tint(Color.mobileAccent)
                            .foregroundStyle(Color.mobileCanvas)
                    } else {
                        HStack(spacing: 12) {
                            ProgressView()
                                .tint(Color.mobileAccent)
                            Text("正在打开 Google 安全授权页面…")
                                .font(.subheadline)
                                .foregroundStyle(Color.mobileMuted)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.mobileSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(24)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.mobileCanvas.ignoresSafeArea())
            .navigationTitle("连接账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("稍后登录", action: form.cancel)
                }
            }
        }
        .onAppear(perform: form.begin)
        .onDisappear(perform: form.stop)
    }
}

/// Deduplicated account manager: single unified account list with swipe/inline remove action.
struct MobileAccounts: View {
    @EnvironmentObject private var model: VerbaModel
    @State private var login = false
    @State private var removal: Account?

    var body: some View {
        List {
            Section {
                accountRow(name: "访客", subtitle: "不记录云端订阅，仅保留本地浏览", id: "guest")

                ForEach(model.accounts) { account in
                    HStack {
                        accountRow(name: account.name, subtitle: "已授权 Google 账号", id: account.id)
                        Button(role: .destructive) {
                            removal = account
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(Color.warning)
                                .frame(width: 36, height: 40)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("移除 \(account.name)")
                    }
                    .swipeActions {
                        Button("移除", role: .destructive) { removal = account }
                    }
                }
            } header: {
                Text("切换账号（当前：\(model.account)）")
            } footer: {
                Text("每个账号在本机拥有独立的 AI 翻译密钥、播放偏好与本地观看记录。")
            }

            Section {
                Button {
                    login = true
                } label: {
                    Label("添加或登录新账号", systemImage: "person.crop.circle.badge.plus")
                        .foregroundStyle(Color.mobileAccent)
                }
                .accessibilityLabel("登录账号")
            }
        }
        .navigationTitle("账号管理")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
        .sheet(isPresented: $login) { MobileLogin(model: model) { login = false } }
        .alert(
            "从本机移除「\(removal?.name ?? "")」？",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })
        ) {
            Button("移除", role: .destructive) {
                if let removal { model.removeAccount(removal.id) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("该账号保存在本机的登录凭证、AI 字幕配置与本地观看历史将一并清除。")
        }
    }

    private func accountRow(name: String, subtitle: String, id: String) -> some View {
        let active = id == model.profile.owner
        return Button {
            if !active { model.switchAccount(id) }
        } label: {
            HStack(spacing: 12) {
                MobileChannelAvatar(name: name, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 15, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.mobileAccent : Color.snow)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mobileMuted)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.mobileAccent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}
