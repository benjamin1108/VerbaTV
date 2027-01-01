import SwiftUI

struct MobileSettings: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var browse: BrowseState
    @State private var studio = false
    @State private var updating = false

    var body: some View {
        Form {
            // Dual Status Header Section: Account & AI Bilingual Subtitles
            Section {
                NavigationLink {
                    MobileAccounts()
                } label: {
                    HStack(spacing: 12) {
                        MobileChannelAvatar(name: model.account, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.account)
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(Color.snow)
                            Text(model.profile.owner == "guest" ? "未登录 · 点击连接 Google 账号" : "已登录 · 管理或切换本机账号")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.mobileMuted)
                        }
                    }
                    .padding(.vertical, 3)
                }

                Button {
                    studio = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.mobileAccent.opacity(0.15))
                                .frame(width: 36, height: 36)
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.mobileAccent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI 双语字幕")
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(Color.snow)
                            Text("\(model.profile.provider.label) · \(model.profile.studioStatus)")
                                .font(.system(size: 12))
                                .foregroundStyle(model.profile.configured ? Color.mobileAccent : Color.mobileMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.mobileMuted)
                    }
                    .padding(.vertical, 3)
                }
            }

            // 1. Playback & Background
            Section("播放与后台") {
                Picker("后台与小窗播放", selection: $model.prefs.backgroundPlayback) {
                    ForEach(BackgroundPlaybackMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                option("默认画质偏好", $model.prefs.quality, SettingOptions.quality) { height in
                    height == 0 ? "自动（4K HDR 优先）" : "\(height)p"
                }
                option("默认播放倍速", $model.prefs.speed, SettingOptions.speeds, SettingOptions.speed)
                option("双击快进与快退间隔", $model.prefs.seekStep, SettingOptions.seek) { "\($0) 秒" }
                Toggle("自动连播下一个视频", isOn: $model.prefs.autoplay)
                Toggle("全屏自动铺满无黑边", isOn: $model.prefs.fullscreenFill)
                Toggle("单集循环播放", isOn: $model.prefs.loop)
                Toggle("自动恢复上次播放进度", isOn: $model.prefs.rememberPosition)
                if model.prefs.rememberPosition {
                    Toggle("短视频 (Shorts) 同样记录进度", isOn: $model.prefs.rememberShort)
                }
            }

            // 2. Content & Community Enhancements
            Section {
                option("内容语言", $model.prefs.language, SettingOptions.languages, SettingOptions.language)
                option("内容地区", $model.prefs.region, SettingOptions.regions, SettingOptions.country)
                Toggle("自动跳过赞助片段 (SponsorBlock)", isOn: $model.prefs.sponsorSkip)
                Toggle("使用社区去标题党标题 (DeArrow)", isOn: $model.prefs.deArrow)
            } header: {
                Text("内容与社区增强")
            } footer: {
                Text("开启社区增强后将自动查询赞助时间段或客观社区标题，无匹配结果时保留原始信息。")
            }

            // 3. Browse & Home Customization (TV-only living-room clock removed!)
            Section("浏览与首页定制") {
                NavigationLink {
                    MobileSidebar(editing: true)
                } label: {
                    Text("首页分类与栏目管理")
                }
                .accessibilityLabel("管理栏目和启动项")

                Toggle(isOn: $browse.options.spotlight) {
                    Text("首页顶部精选横幅")
                }
                .accessibilityLabel("首页首排预览")

                Toggle("顶栏显示 AI 字幕快捷按钮", isOn: $browse.options.captionsButton)
                Toggle("保留本机搜索记录", isOn: $browse.options.rememberQueries)
                Button("清空搜索记录", role: .destructive) { browse.options.recent = [] }
                    .disabled(browse.options.recent.isEmpty)
            }

            // 4. Advanced & Network
            Section {
                option("播控栏自动隐藏时间", $browse.options.autoHide, SettingOptions.seconds) { "\($0) 秒" }
                option("媒体流并发连接数", $model.prefs.videoConcurrency, SettingOptions.connections, SettingOptions.concurrency)
            } header: {
                Text("高级与网络")
            } footer: {
                Text("并发连接数默认自动即可；仅在弱网环境下播放 4K 高码率缓冲较慢时建议按需调整。")
            }

            // 5. About Verba
            Section("关于 Verba") {
                LabeledContent("当前版本", value: SettingOptions.version)
                Toggle("自动检查更新", isOn: $model.prefs.autoUpdate)
                Button(updating ? "正在检查更新…" : "检查新版本") {
                    updating = true
                    Task { await model.checkUpdate(); updating = false }
                }
                .disabled(updating)
                if let update = model.update { Text(update).font(.footnote) }
                if let url = URL(string: "https://github.com/benjamin1108/VerbaTV/releases") {
                    Link("前往 GitHub 查看发布说明", destination: url)
                }
                Text("开启 AI 双语字幕会将英文字幕文本发送至所选服务商，初翻与全局精校均按厂商标准计费。")
                    .font(.footnote)
                    .foregroundStyle(Color.mobileMuted)
                Text("Verba 基于 SmartTube 33.07 协议层构建，内置 Noto Sans SC 与 Plus Jakarta Sans 开源字体。")
                    .font(.footnote)
                    .foregroundStyle(Color.mobileMuted)
            }
        }
        .navigationTitle("设置")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
        .fullScreenCover(isPresented: $studio) { MobileStudio(model: model) { studio = false } }
        .onChange(of: model.prefs.language) { _, _ in browse.refresh() }
        .onChange(of: model.prefs.region) { _, _ in browse.refresh() }
        .onChange(of: model.prefs.deArrow) { _, _ in browse.refresh() }
    }

    private func option<T: Hashable>(_ label: String, _ field: Binding<T>, _ items: [T], _ format: @escaping (T) -> String) -> some View {
        Picker(label, selection: field) {
            ForEach(items, id: \.self) { item in Text(format(item)).tag(item) }
        }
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
                Section("默认启动页") {
                    Picker("启动时打开", selection: $browse.options.boot) {
                        ForEach(browse.options.visible) { item in Text(item.title).tag(item.id) }
                    }
                }
                Section("显示的分类栏目与顺序") {
                    ForEach(browse.options.order) { item in
                        HStack(spacing: 8) {
                            Button { browse.options.toggle(item) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: browse.options.hidden.contains(item.id) ? "circle" : "checkmark.circle.fill")
                                        .foregroundStyle(browse.options.hidden.contains(item.id) ? Color.mobileMuted : Color.mobileAccent)
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                }
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .disabled(item == .home)

                            ForEach([-1, 1], id: \.self) { step in
                                Button { browse.options.move(item, by: step) } label: {
                                    Image(systemName: step < 0 ? "arrow.up" : "arrow.down")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(Color.mobileMuted)
                                        .frame(width: 40, height: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(step < 0 ? "上移" : "下移")
                            }
                        }
                    }
                }
                Section("已屏蔽的频道") {
                    if browse.options.blocked.isEmpty {
                        Text("暂无已屏蔽的频道").foregroundStyle(Color.mobileMuted)
                    }
                    ForEach(browse.options.blocked.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(browse.options.blocked[key] ?? key)
                            Spacer()
                            Button("解除屏蔽") { browse.options.blocked[key] = nil }
                                .foregroundStyle(Color.mobileAccent)
                        }
                    }
                }
            } else {
                Section("浏览分类") {
                    ForEach(browse.options.visible) { item in
                        Button {
                            browse.show(item)
                            dismiss()
                        } label: {
                            HStack {
                                Label(item.title, systemImage: item.icon)
                                Spacer()
                                if browse.route.id == item.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .foregroundStyle(browse.route.id == item.id ? Color.mobileAccent : Color.snow)
                    }
                }
                Section("偏好与账号") {
                    NavigationLink { MobileAccounts() } label: { Label(model.account, systemImage: "person.crop.circle") }
                    Button("AI 双语字幕", systemImage: "sparkles") { studio = true }
                    NavigationLink { MobileSettings() } label: { Label("设置", systemImage: "gearshape") }
                    NavigationLink("管理栏目和启动项") { MobileSidebar(editing: true) }
                }
            }
        }
        .navigationTitle(editing ? "管理栏目" : "栏目")
        .scrollContentBackground(.hidden)
        .background(Color.mobileCanvas)
        .fullScreenCover(isPresented: $studio) { MobileStudio(model: model) { studio = false } }
    }
}
