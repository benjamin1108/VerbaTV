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
                VStack(alignment: .leading, spacing: 22) {
                    VerbaBrand(unit: 1.1)
                    if form.authorized {
                        Text("登录成功").font(.title.bold())
                        Text(model.account).foregroundStyle(Color.seaGlass)
                    } else if let issue = form.issue {
                        Text(issue).foregroundStyle(Color.warning)
                        Button("重试", action: form.begin).buttonStyle(.bordered)
                    } else {
                        ProgressView("正在等待 Google 授权…")
                    }
                }
                .padding(24).frame(maxWidth: 620, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .background(VerbaBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("稍后登录", action: form.cancel) }
            }
        }
        .onAppear(perform: form.begin)
        .onDisappear(perform: form.stop)
    }

}

struct MobileAccounts: View {
    @EnvironmentObject private var model: VerbaModel
    @State private var login = false
    @State private var removal: Account?
    var body: some View {
        List {
            Section("当前账号    " + model.account) {
                Button("登录账号", systemImage: "person.crop.circle.badge.plus") { login = true }
                row("访客", id: "guest")
                ForEach(model.accounts) { account in
                    row(account.name, id: account.id).swipeActions {
                        Button("移除", role: .destructive) { removal = account }
                    }
                }
            }
            if !model.accounts.isEmpty {
                Section("设备上的账号") {
                    ForEach(model.accounts) { item in
                        Button("移除 \(item.name)", role: .destructive) { removal = item }
                    }
                }
            }
        }
        .navigationTitle("账号")
        .sheet(isPresented: $login) { MobileLogin(model: model) { login = false } }
        .alert("从本机移除 \(removal?.name ?? "")？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("移除", role: .destructive) { if let removal { model.removeAccount(removal.id) } }
            Button("取消", role: .cancel) {}
        } message: { Text("本机保存的该账号凭证、字幕设置与历史会一并移除。") }
    }

    private func row(_ name: String, id: String) -> some View {
        Button { if id != model.profile.owner { model.switchAccount(id) } } label: {
            HStack {
                Label(name, systemImage: "person.crop.circle")
                Spacer()
                if id == model.profile.owner { Image(systemName: "checkmark") }
            }
        }
    }
}
