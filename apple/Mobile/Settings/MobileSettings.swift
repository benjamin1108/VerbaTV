import SwiftUI

struct MobileSettings: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @State private var studio = false
    @State private var updating = false

    var body: some View {
        Form {
            Section {
                NavigationLink { MobileAccounts() } label: { Label(model.account, systemImage: "person.crop.circle") }
                Button("AI 双语字幕", systemImage: "sparkles") { studio = true }
            }
            Section("播放器") {
                Picker("后台播放", selection: $model.prefs.backgroundPlayback) {
                    ForEach(BackgroundPlaybackMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                Toggle("自动播放下一个视频", isOn: $model.prefs.autoplay)
                Toggle("单条循环", isOn: $model.prefs.loop)
                option("播放速度", $model.prefs.speed, SettingOptions.speeds, SettingOptions.speed)
                option("首选画质", $model.prefs.quality, SettingOptions.quality, SettingOptions.resolution)
                option("视频下载并发数", $model.prefs.videoConcurrency, SettingOptions.connections, SettingOptions.concurrency)
                option("快进与快退间隔", $model.prefs.seekStep, SettingOptions.seek) { "\($0) 秒" }
                option("控制栏自动隐藏", $browse.options.autoHide, SettingOptions.seconds) { "\($0) 秒" }
                Toggle("记住播放位置", isOn: $model.prefs.rememberPosition)
                Toggle("记住短视频播放位置", isOn: $model.prefs.rememberShort)
            }
            Section("界面和栏目") {
                NavigationLink("管理栏目和启动项") { MobileSidebar(editing: true) }
                Toggle("首页首排预览", isOn: $browse.options.spotlight)
                Toggle("视频标题显示两行", isOn: $browse.options.multiline)
                Toggle("在宽屏上显示时间", isOn: $browse.options.showClock)
                Toggle("顶部显示 AI 双语字幕按钮", isOn: $browse.options.captionsButton)
            }
            Section("搜索") {
                Toggle("保存本机搜索记录", isOn: $browse.options.rememberQueries)
                Button("清空搜索记录", role: .destructive) { browse.options.recent = [] }
                    .disabled(browse.options.recent.isEmpty)
            }
            Section("内容语言和地区") {
                option("内容语言", $model.prefs.language, SettingOptions.languages, SettingOptions.language)
                option("内容地区", $model.prefs.region, SettingOptions.regions, SettingOptions.country)
            }
            Section {
                Toggle("SponsorBlock 自动跳过", isOn: $model.prefs.sponsorSkip)
                Toggle("DeArrow 社区标题", isOn: $model.prefs.deArrow)
            } header: { Text("社区服务") } footer: {
                Text("启用后会向相应服务查询视频的赞助片段或社区标题。没有结果时保留原始内容。")
            }
            Section("关于") {
                LabeledContent("Verba TV · iOS", value: SettingOptions.version)
                Toggle("自动检查新版本", isOn: $model.prefs.autoUpdate)
                Button(updating ? "正在检查…" : "检查新版本") {
                    updating = true
                    Task { await model.checkUpdate(); updating = false }
                }.disabled(updating)
                if let update = model.update { Text(update).font(.footnote) }
                if let url = URL(string: "https://github.com/benjamin1108/VerbaTV/releases") {
                    Link("在 GitHub 查看发布版本", destination: url)
                }
                Text("启用 AI 翻译会将英文字幕发送至所选服务，预览和精校均可能计费。故障诊断可能包含观看内容，请勿公开分享。")
                    .font(.footnote)
                Text("Verba TV 基于 SmartTube 33.07。字幕使用 Noto Sans SC 和 Plus Jakarta Sans。字体授权随应用附带。")
                    .font(.footnote)
            }
        }
        .navigationTitle("设置")
        .fullScreenCover(isPresented: $studio) { MobileStudio(model: model) { studio = false } }
        .onChange(of: model.prefs.language) { _, _ in browse.refresh() }
        .onChange(of: model.prefs.region) { _, _ in browse.refresh() }
        .onChange(of: model.prefs.deArrow) { _, _ in browse.refresh() }
    }

    private func option<T: Hashable>(_ label: String, _ field: Binding<T>, _ items: [T], _ format: @escaping (T) -> String) -> some View {
        Picker(label, selection: field) { ForEach(items, id: \.self) { item in Text(format(item)).tag(item) } }
    }
}

struct MobileSidebar: View {
    @EnvironmentObject private var browse: BrowseState
    @EnvironmentObject private var model: VerbaModel
    @State private var studio = false
    @Environment(\.dismiss) private var dismiss
    var editing = false

    var body: some View {
        List {
            if editing {
                Picker("启动栏目", selection: $browse.options.boot) {
                    ForEach(browse.options.visible) { item in Text(item.title).tag(item.id) }
                }
                Section("显示的栏目和排序") {
                    ForEach(browse.options.order) { item in
                        HStack(spacing: 8) {
                            Button { browse.options.toggle(item) } label: {
                                HStack {
                                    Image(systemName: browse.options.hidden.contains(item.id) ? "circle" : "checkmark.circle.fill")
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                }.frame(minHeight: 44)
                            }.buttonStyle(.borderless).disabled(item == .home)
                            ForEach([-1,1], id: \.self) { step in
                                Button { browse.options.move(item, by: step) } label: {
                                    Image(systemName: step < 0 ? "arrow.up" : "arrow.down").frame(width: 44, height: 44)
                                }.buttonStyle(.borderless).accessibilityLabel(step < 0 ? "上移" : "下移")
                            }
                        }
                    }
                }
                Section("已屏蔽频道") {
                    if browse.options.blocked.isEmpty { Text("尚未屏蔽频道").foregroundStyle(Color.quiet) }
                    ForEach(browse.options.blocked.keys.sorted(), id: \.self) { key in
                        Button("解除屏蔽   \(browse.options.blocked[key] ?? key)") { browse.options.blocked[key] = nil }
                    }
                }
            } else {
                ForEach(browse.options.visible) { item in
                    Button { browse.show(item); dismiss() } label: {
                        HStack {
                            Label(item.title, systemImage: item.icon)
                            Spacer()
                            if browse.route.id == item.id { Image(systemName: "checkmark") }
                        }
                    }.foregroundStyle(browse.route.id == item.id ? Color.seaGlass : Color.snow)
                }
                Section {
                    NavigationLink { MobileAccounts() } label: { Label(model.account, systemImage: "person.crop.circle") }
                    Button("AI 双语字幕", systemImage: "sparkles") { studio = true }
                    NavigationLink { MobileSettings() } label: { Label("设置", systemImage: "gearshape") }
                    NavigationLink("管理栏目和启动项") { MobileSidebar(editing: true) }
                }
            }
        }.navigationTitle(editing ? "管理栏目" : "栏目")
        .fullScreenCover(isPresented: $studio) { MobileStudio(model: model) { studio = false } }
    }
}
