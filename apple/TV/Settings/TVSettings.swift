import SwiftUI

struct TVSettings: View {
    @EnvironmentObject private var model: VerbaModel
    @EnvironmentObject private var nav: TVNavigation
    @EnvironmentObject private var browse: BrowseState
    private enum Group: String, CaseIterable {
        case accounts = "账号", studio = "AI 双语字幕", player = "播放器", general = "通用"
        case interface = "界面", sidebar = "侧栏", language = "内容语言和地区", search = "搜索"
        case sponsor = "内容跳过", deArrow = "DeArrow", about = "关于"
        var icon: String {
            switch self {
            case .accounts: return "person.crop.circle"
            case .studio: return "sparkles"
            case .player: return "play.rectangle"
            case .general: return "gearshape"
            case .interface: return "rectangle.3.group"
            case .sidebar: return "sidebar.left"
            case .language: return "globe"
            case .search: return "magnifyingglass"
            case .sponsor: return "forward.end"
            case .deArrow: return "photo"
            case .about: return "info.circle"
            }
        }
    }

    @State private var group: Group?
    @State private var menu: ChoiceMenu?
    @State private var updating = false

    var body: some View {
        ZStack {
            VerbaBackground()
            VStack(alignment: .leading, spacing: 40) {
                HStack {
                    Button(action: goBack) { Image(systemName: "chevron.left").frame(width: 78, height: 78) }
                        .verbaButton(.orb).accessibilityLabel("返回")
                    Text(group?.rawValue ?? "设置").font(.system(size: 52, weight: .semibold))
                    Spacer()
                    VerbaBrand(unit: 2)
                }
                if let group {
                    ScrollView { VStack(alignment: .leading, spacing: 14) { details(group) } }
                        .frame(width: 1350).frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(308), spacing: 30), count: 5), spacing: 30) {
                        ForEach(Group.allCases, id: \.self) { item in
                            Button { choose(item) } label: {
                                VStack(spacing: 20) {
                                    Image(systemName: item.icon).font(.system(size: 57)).foregroundStyle(Color.seaGlass)
                                    Text(item.rawValue).font(.system(size: 29, weight: .medium)).lineLimit(1)
                                }.frame(width: 308, height: 200)
                            }.verbaButton(.tile)
                        }
                    }.padding(.top, 20)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 34).padding(.vertical, 20).disabled(menu != nil)
            if let menu { TVChoicePanel(menu: menu) { self.menu = nil } }
        }
        .tvBackAction(enabled: menu == nil, goBack)
    }

    private func choose(_ item: Group) {
        switch item {
        case .accounts: nav.push(.accounts)
        case .studio: nav.push(.studio)
        default: group = item
        }
    }
    private func goBack() {
        if menu != nil { menu = nil }
        else if group != nil { group = nil }
        else { nav.pop() }
    }

    @ViewBuilder
    private func details(_ group: Group) -> some View {
        switch group {
        case .player:
            toggle("自动播放下一个视频", $model.prefs.autoplay)
            toggle("单条循环", $model.prefs.loop)
            option("播放速度", $model.prefs.speed, SettingOptions.speeds, SettingOptions.speed)
            option("首选画质", $model.prefs.quality, SettingOptions.quality, SettingOptions.resolution)
            option("视频下载并发数", $model.prefs.videoConcurrency, SettingOptions.connections, SettingOptions.concurrency)
            option("快进与快退间隔", $model.prefs.seekStep, SettingOptions.seek) { "\($0) 秒" }
            option("控制栏自动隐藏", $browse.options.autoHide, SettingOptions.seconds) { "\($0) 秒" }
        case .general:
            option("启动栏目", $browse.options.boot, browse.options.visible.map(\.id)) { id in
                browse.options.order.first { $0.id == id }?.title ?? "首页"
            }
            toggle("记住播放位置", $model.prefs.rememberPosition)
            toggle("记住短视频播放位置", $model.prefs.rememberShort)
            TVRow("已屏蔽频道", value: "\(browse.options.blocked.count)") {
                browse.show(.init("blocked", "已屏蔽频道", "eye.slash"))
                nav.clear()
            }
        case .interface:
            toggle("首页首排预览", $browse.options.spotlight)
            toggle("视频标题显示两行", $browse.options.multiline)
            toggle("显示时间", $browse.options.showClock)
            toggle("顶部显示 AI 双语字幕按钮", $browse.options.captionsButton)
        case .sidebar:
            paragraph("选择栏目显示或隐藏。使用右侧箭头调整顺序。")
            ForEach(browse.options.order) { item in
                HStack {
                    TVRow(item.title, icon: item.icon, selected: !browse.options.hidden.contains(item.id)) {
                        browse.options.toggle(item)
                    }.disabled(item == .home)
                    ForEach([-1,1], id: \.self) { step in
                        Button { browse.options.move(item, by: step) } label: {
                            Image(systemName: step < 0 ? "arrow.up" : "arrow.down").frame(width: 78, height: 78)
                        }.verbaButton(.secondary).accessibilityLabel(step < 0 ? "上移" : "下移")
                    }
                }
            }
        case .language:
            option("内容语言", $model.prefs.language, SettingOptions.languages, SettingOptions.language)
            option("内容地区", $model.prefs.region, SettingOptions.regions, SettingOptions.country)
            paragraph("更改后刷新当前栏目。界面使用简体中文。")
        case .search:
            toggle("保存本机搜索记录", $browse.options.rememberQueries)
            TVRow("清空搜索记录", value: "\(browse.options.recent.count) 条") { browse.options.recent.removeAll() }
        case .sponsor:
            toggle("SponsorBlock 自动跳过", $model.prefs.sponsorSkip)
            paragraph("启用后会向 SponsorBlock 查询当前视频的片段。")
        case .deArrow:
            toggle("使用社区标题", $model.prefs.deArrow)
            paragraph("启用后会向 DeArrow 查询视频信息，未命中时保留原始标题。")
        case .about:
            paragraph("Verba TV   ·   tvOS   " + SettingOptions.version)
            toggle("自动检查新版本", $model.prefs.autoUpdate)
            TVRow(updating ? "正在检查…" : "检查新版本", icon: "arrow.clockwise") {
                updating = true
                Task { await model.checkUpdate(); updating = false }
            }.disabled(updating)
            if let update = model.update { paragraph(update) }
            paragraph("启用 AI 翻译会将英文字幕发送至所选服务，预览和精校均可能计费。故障诊断可能包含观看内容，请勿公开分享。")
            paragraph("Verba TV 基于 SmartTube 33.07。字幕使用 Noto Sans SC 和 Plus Jakarta Sans。字体授权随应用附带。")
        case .accounts, .studio: EmptyView()
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text).font(.system(size: 29)).foregroundStyle(Color.secondaryText).lineSpacing(7)
            .fixedSize(horizontal: false, vertical: true).padding(20)
    }
    private func toggle(_ label: String, _ field: Binding<Bool>) -> some View {
        TVRow(label, value: field.wrappedValue ? "开启" : "关闭", selected: field.wrappedValue) {
            field.wrappedValue.toggle()
            if group == .deArrow { browse.refresh() }
        }
    }
    private func option<T: Equatable>(_ label: String, _ field: Binding<T>, _ values: [T], _ format: @escaping (T) -> String) -> some View {
        TVRow(label, value: format(field.wrappedValue)) {
            menu = ChoiceMenu(title: label, items: values.map(format), selected: values.firstIndex(of: field.wrappedValue)) { index in
                field.wrappedValue = values[index]
                if group == .language { browse.refresh() }
            }
        }
    }
}

struct TVChoicePanel: View {
    var menu: ChoiceMenu
    var close: () -> Void
    @FocusState private var current: Int?
    var body: some View {
        TVSheet(title: menu.title, close: close) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(menu.items.indices, id: \.self) { index in
                            TVRow(menu.items[index], selected: menu.selected == index) {
                                menu.onSelect(index)
                                close()
                            }.focused($current, equals: index).id(index)
                        }
                    }
                }
                .frame(height: min(650, CGFloat(menu.items.count) * 82))
                .onAppear {
                    let i = menu.selected ?? 0
                    proxy.scrollTo(i, anchor: .center)
                    DispatchQueue.main.async { current = i }
                }
            }
        }
    }
}
