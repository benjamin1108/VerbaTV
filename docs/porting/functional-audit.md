# Verba TV 跨平台功能审计

## tvOS Build 8 增补

[Apple TV 专项验收](tvos-build8-audit.md) 对照 Android 0.3.10（2511），记录首页、频道、遥控焦点、播放、字幕和更新。该端的构建号独立于移动版。

## iPhone 与 iPad Build 8 增补

首页、订阅视频、频道、切号和播放返回以 [移动端首页复验](ios-home-acceptance.md) 为准。频道数量、登录页、构建成功和安装结果均不能证明用户看到了可播放的推荐。其余项保留下文的结论和限制。

## 判定方法

对照 Android `d351ee0` 的可达调用链及后续主线 `14289fe`（0.3.5）审查 tvOS 与 iOS。以下新增差异优先于旧基线。源路径精确到类和方法，行号取该提交。完整基线、阈值和界面尺寸见 [Android 移植说明](android-to-tvos.md)、[Android 方法索引](android-index.md) 和 [移动端移植说明](tvos-to-ios.md)。

- **已实现** 表示存在从触发入口到具体处理的调用路径。**部分** 表示存在明确分支或效果差异。**缺失** 表示没有可用入口或消费逻辑。下表最后一栏均为复测步骤和期望，仅文末证据表列出实际执行结论。
- **P0** 阻断登录、核心播放、隐私或字幕正确性。**P1** 影响常用操作或数据一致性。**P2** 涉及扩展功能、布局差异、设备特性。每项需记录系统版本、应用构建、身份类型、内容类型、实际结果和错误分类。
- Android 路径简写为 [P](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters)、[K](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers)、[V](../../smarttubetv/src/main/java/dev/luma/youtubetv)、[R](../../smarttubetv/src/main/res)、[M](../../MediaServiceCore/youtubeapi/src/main/java/com/liskovsoft/youtubeapi)。Apple 路径从 [apple](../../apple) 开始，Swift 类名可直接检索。
- 回归测试只使用获授权的专用测试账号、公开内容和受控上限的翻译配额。登录页、账号、字幕内容、诊断文件及带签名的网络地址不得进入公开截图或构建日志。测试订阅、评价及删除前要记录初始状态并在测试后恢复。

## 从启动、登录到搜索

| 编号 | Android 证据 | Apple 路径、差距 | 必跑用例 |
|---|---|---|---|
| A01 P1 | P/BrowsePresenter:92、138、172、1189 和 common/utils/StartupFetch | 部分。TVHome、MobileHome 绑定 BrowseState.revision，500 ms 后显示等待，回前台检查三小时。没有 Android 预取交接及儿童身份的独立预热 | 访客冷启动，慢网中快速切搜索和设置。旧请求不得覆盖新栏目，页面退出后不闪等待点 |
| A02 P0 | P/YTSignInPresenter:52、65、93 和 R/layout/fragment_signin | TVLogin → DeviceLogin.begin → VerbaModel.signIn → GoogleAuth.deviceGrant。已移除用户填写开发配置的路径。二维码内容和备用网址取 Google 返回值。Android 专用的 YouTube 激活链接不适用该流程 | 点登录，确认只出现等待、授权网址、短码和取消。手机扫码核对网址，分别测试拒绝、过期、重试、返回、再次申请。旧代码不得复现或写入新会话 |
| A03 P0 | P/SignInPresenter、P/GoogleSignInPresenter | 移动平台改用系统授权。MobileLogin 只有等待、取消、错误重试及返回。系统会话、授权回调与分发包配置都须单独验证 | 在手机、平板分别取消系统授权页并重试，切后台后回来。成功应返回对应身份首页。不得显示电视配对引导或要求用户提供应用配置 |
| A04 P0 | P/AccountSelectionPresenter:86、128，V/TranslationSettings:187、226 | 部分。TVAccounts、MobileAccounts 使用稳定 ID。切换重建 BrowseState，历史、稍后看、队列、字幕配置分别读取。Preferences 和浏览选项按身份独立；启动选账号、家长密码未移植 | A、B、访客轮换，同名账号分别设置不同模型、颜色和搜索词。登录失败保持原身份。重新选择当前账号不可清空内容。删除 B 后重启验证凭证、页面历史和偏好边界 |
| A05 P1 | P/BrowsePresenter:203、242、368、556、596、973 | 部分。UI/Browse/Navigation 管理顺序、隐藏、启动、固定、屏蔽。频道动态、通知、分层频道网格、独立改名及订阅位置恢复不足。儿童栏目只代表内容入口 | 固定频道与列表，重排，设置为启动项后重启。隐藏启动项需回首页。取消固定再重试。点击没有权限的栏目要可退出或登录 |
| A06 P1 | P/SearchPresenter:119、171、207、264、435 | 部分。系统键盘听写，最近 24 词、清空和逐条移除，本机存储按账号隔离。云搜索建议、频道内搜索、语音首条自动播放未移植 | 快速提交两个词后立即返回。后提交词应生效。频道和播放列表不能误当视频。关闭历史再检索，验证未新增词条 |
| A07 P1 | P/SearchPresenter:332–429，[SearchFilterHelper](../../MediaServiceCore/youtubeapi/src/main/java/com/liskovsoft/youtubeapi/search/SearchFilterHelper.java) | 已实现五组服务端筛选。TVSearchFilters 和 MobileSearchFilters 共用 SearchFilters.params。首批由 YouTube.feed 发送，续页沿用 continuation。按字段组合，避免稀疏查表丢失过滤条件。频道和播放列表禁用视频时长与特征 | 选择本周、4 至 20 分钟、直播和 4K，应用并检查服务响应。切频道，时长和特征应清除。进入子页后返回保留筛选，重置后请求不含 params。检查取消不会修改上次结果 |
| A08 P1 | P/BrowsePresenter:861、927、1234，P/SearchPresenter:207 | Build 8 逐组分页。ShelfPager 独立跟踪每行的来源和已见游标，分别追加频道、上传视频及公开列表。各行可重试，重复页有自动请求上限 | 多行首页与搜索分别滚动到末尾，按 ID 核对去重。空页、重复游标、网络故障、全部被屏蔽时要有可辨别的结束或重试行为 |
| A09 P0 | P/BrowsePresenter:1130–1138，P/VideoMenuPresenter:164、181、202 | 部分。Core/Account/AccountFeed 通过登录账号读取订阅频道、媒体库、上传与播放列表，频道与上传分别分页。SubscriptionVideos 分批读取频道的近期视频，单批六个频道，每频道最多五条。HomeFeed 按未看和发布者交错排序，保留独立的公开推荐、最近观看推荐和继续观看。TVClipMenu、MobileClipActions 打开后通过 Interactions 读取状态。GoogleAuth.subscribe、rate 写后回读，确认后打勾并提示 3 秒。订阅频道与 Android 多层动态流仍有差异 | 获授权后读取订阅，交叉核对同账号的频道。测试订阅、取消、拒绝授权、失效刷新和重复点击。只看到登录成功或菜单出现均无法判定写入成功 |
| A10 P1 | P/VideoMenuPresenter:222、241、257，P/BaseMenuPresenter | 部分。播放、从头、无痕、频道、详情、分享、本机稍后看、屏蔽及队列可用。缺远端列表增删改、最近列表、不感兴趣、直播提醒、移除通知等 | 访客和登录态分别长按普通视频、频道、列表。确认操作匹配对象，取消订阅和删除本机历史有确认。另一个设备不应被描述为已同步本机操作 |

## 播放、历史、异常及交互

| 编号 | Android 证据 | Apple 路径、差距 | 必跑用例 |
|---|---|---|---|
| B01 P0 | K/VideoLoaderController:223、267、285 | 部分。YouTube.player、Movie、LocalStream、Playback.start、PlaybackSurface 处理直接源和可用的分离音视频轨。播放媒体请求与浏览账号授权分开，无法保证需授权、需验证或地区限制视频 | 同一设备测试短片、长片、直播、点播、不可播放内容，记录首帧、声音、60 秒后播放点与跳转。逐项核验音画同步和实际选轨。不能把请求返回、进度条或外部跳转作为首帧 |
| B02 P0 | K/SabrRefresherController:177–269 和 ErrorFixerController | 部分。Playback.tick 超时监测，临时或过期故障有限重试。没有覆盖 Android 所有源刷新和重连路径。普通播放错误页保留用户主动选择的入口。章节跳转不切换播放器 | 断网后恢复、暂停后恢复、长时间观看及临时源过期。验证错误清楚、位置保留、没有双音轨或无限重试。官方网页与外部打开分别记录结果，不计作原生播放 |
| B03 P1 | K/VideoStateController:186、200、219、276 | 部分。VerbaModel.record 按首次有效首帧、1 秒、10 秒、剩余不足 3 秒、360 秒短片及直播分支处理，本机历史最多 250。缺云端足迹写回、直播边缘和按频道倍速记忆 | 359/360 秒视频分别测试短片记忆。播放距末尾 2.9/3.1 秒退出重开。无痕播放不应新建记录或恢复已有位置。删除播放中视频的历史后再退出验证不会复生 |
| B04 P1 | K/VideoLoaderController:143–206，P/VideoMenuPresenter | 部分。next、previous、循环、队列最多 200。手动下一条或启用自动播放时，队列为空则从浏览结果或相关推荐取下一条。已关闭自动播放时，仅显式队列可继续。多种播放顺序、跨会话上一条与远端队列同步不足 | A、B、C 入队，开启和关闭自动播放，分别正常及无痕播放。确保不会重复首项、遗漏最后一项或在切换身份后沿用旧队列 |
| B05 P1 | K/PlayerUIController:119、150、195、266、322、406 | 部分。TVPlayer 处理焦点及遥控器，MobilePlayer 处理单击、双击、拖动、横向工具栏。画质、倍速、CC、音轨、章节、循环、填充、静音和系统允许的画中画可达。缺完整快进加速、缩略图时间轴、旋转、调光、逐按钮自定义和统计 | 暂停时切画质、音轨、字幕并旋转，确认不丢进度、不重复音频。移动端只点滑块不拖动时不能跳到零。电视打开菜单、层级返回、回首页后检查焦点 |
| B05a P0 | R/layout/lb_playback_transport_controls_row.xml 和 K/PlayerUIController | TVPlayer 顺序为标题频道、主要播放操作、时间轴和工具。快进快退数字跟随设定，字幕、画质、速度和次级工具保留文字。TVTransportLabel 对系统图标检查可用性，主播放键缺图回退文字。播放时字幕与工具区避让。TVMenuCapture 按窗口处理系统 Menu，TVSelectButton 在长按松开后弹出面板；退出恢复原列表焦点 | 无历史首启，搜索短片首播后直接 Menu，重新播放暂停，逐层返回，原卡片长按 1.2 秒后返回。检查进度跳转、画质、字幕、长按字幕开工作台，返回焦点和前台状态。长标题、同时有队列和画中画的最宽布局及遥控器物理操作须上机复测 |
| B05b P0 | K/PlayerUIController、K/VideoStateController 和 Android 章节菜单 | 部分。TVPlayer 和 MobileChapterMenu → Playback.seekChapter → SegmentStore.prepareChapter。按音视频各自的索引定位，拒绝后保留原进度。服务端不返回目标媒体时无法完成原生跳转 | 选章后核对画面、时钟、暂停状态和返回位置。将 6:00 成功跳转和 6:00 被拒后恢复原播放分成独立用例。后者通过不能替代前者 |
| B06 P1 | K/CommentsController:53、161、187，ChatController:54，RemoteController:228 | 部分。详情可读卡片元数据和当前视频说明，comments 最多三页，支持失败重试。缺评论回复和互动、直播聊天、外部配对控制及完整详情页 | 点击不同视频的详情，不得沿用之前的说明。断网打开评论、恢复网络重试。跨视频旧请求必须失效 |
| B07 P2 | K/SponsorBlockController:192、224、280、313 和 P/settings/DeArrowSettingsPresenter:46、63 | 部分。Community.swift 按开关查赞助类别，合并相距三秒内片段，替换社区标题并保留原标题。缺其他类别、忽略名单、询问、时间轴色块、社区封面 | 关闭开关验证不会请求对应服务。开启后核对片段起止、重叠、回退重播及服务断网回落 |
| B08 P1 | K/VideoStateController:234、246 和 PlayerUIController:331、349 | 部分。系统画中画依赖 AVPlayerLayer 和设备能力，SwiftUI 字幕浮层不跟随系统小窗。官方播放器使用独立控制界面 | 对照 Apple TV 真机休眠唤起与手机来电、耳机断联、分屏、外放和后台恢复。观察旧任务退出及播放状态，和模拟器分开记录 |

## AI 工作台、字幕时钟、翻译与缓存

| 编号 | Android 证据 | Apple 路径、差距 | 必跑用例 |
|---|---|---|---|
| C01 P0 | V/TranslationSettings:124、187、254、264 和 TranslationAccount | 已实现。Profile 各身份独立，百炼北京、新加坡和 Gemini 各有服务槽；StudioSession 先验证再选模型，保存时核对 owner。设备钥匙串独立，不从 Android 自动导入 | A、B、访客各填不同服务，保存后重启。加空格、非 ASCII、超过 4096 字符，拒绝无效值。切换服务、更换密钥、取消、清除及保存互不污染。网络请求只发往选定服务 |
| C02 P1 | V/ModelDirectory:67、92、121、131、160 | 已实现主线目录获取、过滤、排序和分页。百炼 TG 目录首页 404/405 后用兼容端点，Gemini 根据方法和模态过滤。ModelDirectory.Entry 保留服务端结构，ModelInfo 用它提供分类、搜索和提示。可列出模型不代表有推理权限 | 空列表、速率限制、错误密钥、不支持文本的模型、重复条目、64 页上限、分页令牌重复和取消重入。改变服务后上次回包不可写入草稿 |
| C03 P1 | V/SettingsActivity、StudioDialogs、StudioPreview、CaptionStyle:29、80、106、140 | 部分。两端共用 StudioSession、CaptionFields 与 CaptionSurface，8 种颜色、5 档字号、5 个位置、11 档透明度及 8 种目标语言。TV 走焦点、方向键、播放键，平板分栏，手机纵向布局。长按节流以及系统字体度量仍有差异 | 对照小窗和全屏改变每个选项。仅译文时观察原文隐藏。播放中调整样式，确认媒体源不中断。改动后返回要问保存或放弃，恢复默认只影响样式 |
| C04 P0 | V/EnglishCaptions:48、87、93、128、156、185、249，NativeCaptions:187、314 | 已实现人工英文优先、ASR 回退、人工手选轨和来源校验。CaptionSource、CaptionParser 支持 JSON3、TTML、srv3、XML、VTT，限制大小和可访问地址。Playback.loadCaptions 对直播不启用 AI | 分别以人工英文、仅 ASR、仅非英文、坏轨与混合格式输入测试。首轨错误需尝试后续轨。验证无英文时有提示且不计费，不能把音频识别当作现成字幕 |
| C05 P0 | V/SpeechCues:81、89，CaptionText:18、25、42 | 已实现 Speech.prepare、group、joinable 和 display。人工字幕跳过 ASR 重组，分句与显示分离。以 Android 生成的固定语料比较起止、文字和可合并边界，语料覆盖见 Tests/ReferenceCheck.swift | 测 739/740 ms、100/101 ms、重叠词、说话人、音效、缩写、超长词、空白和含代理对文本。按每一条时间与文字比较，不能只比较条数 |
| C06 P0 | V/NativeCaptions:169、334、370，CaptionTranslator:101 | 部分。Timeline.lookup 使用二分和前缀最大结束时间。0.3.5 中 CaptionWindow 保持精校合并跨度。CaptionClock.read 在仅译文未完成时保留原文，手选字幕与双语分开。提示时长或推荐菜单遮挡与 Android 有差异 | 在开始、结束、空档、重叠和精校合并间隙逐毫秒断言。暂停等译文完成，切仅译文、关闭翻译、手选非英文轨，播放器仍应使用同一时钟 |
| C07 P0 | V/CaptionTranslator:101、157、211 | 部分。预览首次或跳转最多 3 条，4000/6000 字符界限。与精校共存时优先 4 条内的缺口，至多向前 8 条；0.3.5 由 CaptionWindow 管理两条独立结果流，不借用未完成的精校填预览。Apple 的 enqueue 始终限制预览窗口，Android 无精校任务时还允许回头覆盖更早缺口 | 在缓存命中、缓存部分命中、正在请求和 5 秒边界连续跳转。不能将乱序返回写入当前帧，也不能在已显示预览的句中途用部分精校结果替换 |
| C08 P0 | V/CaptionRefiner:91、109、190、219、241 | 部分。TranslationQueue 单进程最多 5 个，优先前台，2200 ms 后开始，批量上限 8，前后上下文 ≤240，离开不足 15 秒移除，其余最多 600 秒。重新进入时逐条比较轨道原文和时间，配置一致才复用未过期任务。Android 以同一个轨道对象判定。已保留任务不因短暂重访而丢失。前台首次恢复的 2200 ms 内后台任务让出带宽。系统挂起不能保证后台精校持续 | 快速打开 6 条不同视频。验证第 6 条时最老任务淘汰，短停留取消，保留任务重新排序。换模型、账号、语言或关闭后确认旧请求被取消。缓存全命中不得再发完成提示 |
| C09 P0 | V/TranslationService:109、168、180、205 和 CaptionBatch:27、37 | 已实现。TranslationBatch.payload、decode 处理编号、上下文与 joinThrough。精校可连续合并 2–3 句，跨度 ≤6800 ms，UTF-16 长度 ≤82，间隔 −100 至 550 ms，结束时间严格递增，不跨说话人 | 有效回复与空值、重复编号、越权跨句、断序、超长、JSON 代码围栏、截断、冲突区间分别测试。仅保存已确定条目，不能因跳过坏句提前判定整轨完成 |
| C10 P0 | V/CaptionTranslator.Track.failed、CaptionRefiner.permanent、CaptionAudit:41 | 已实现预览和精校独立缩批重试，429 冷却、401/403 提示、预览连续 5 次和精校连续 6 次失败停止。需补验证码、服务商异常体与真实限流时序证据 | 控制响应为 401、403、408、429、500、格式损坏和断网。断言 429 等待至少 30 秒且不短于服务建议。失败后原文可见，损坏内容不能写入成功缓存 |
| C11 P1 | V/CaptionCache:45、83、93、126 和 CaptionAudit:25、36、41 | 部分。CaptionDisk 使用本机独立索引，以身份、视频、轨、服务、模型、语言区分，精校另加 proof-v2。单文件 8 MiB，目录预留 8 MiB、目标 32 MiB。诊断最多 32 条、48 小时。文件协议不同，不读取 Android 缓存 | 测重复短句、时间漂移 1200/1201 ms、合并句成员改变、半条坏尾、磁盘不可写、身份切换及容量上限。检查错误记录不含认证数据，诊断可能含字幕。移除账号后单独检查磁盘残留和系统清理行为 |
| C12 P1 | V/NativeCaptions:95、102、110，K/PlayerUIController:150、195 | 部分。播放器提供 AI 工作台与手选轨。当前切换要通过工作台保存，无法完全等价于 Android 独立的一键开关、偏好原生轨恢复及系统字幕样式 | 已选人工字幕时启用 AI、改样式、切回手选、关闭 AI、切下一条。确认不会出现两套同时渲染的字幕。官方嵌入页面和系统小窗另行检查 |

## 语言、设置与视觉还原

| 编号 | Android 证据 | Apple 路径、差距 | 必跑用例 |
|---|---|---|---|
| D01 P1 | P/settings/LanguageSettingsPresenter:48、74 和 V/ChineseDisplay:17、23、34 | 部分。内容语言地区影响 YouTube.post 的 hl、gl，主界面文字仍以简体中文为主，选择内容语言不会切换界面。译文目标在 Profile 中单独指定。简繁转换用系统变换，未保证与 Android 字典逐字相同 | 设置繁体内容和英文译文，检查列表标题、原文、译文与搜索词。切简中测试台湾用字、中日混排及韩语。不能修改视频 ID、查询或缓存键 |
| D02 P1 | P/settings/GeneralSettingsPresenter:93、187、273、325、463 和 MainUISettingsPresenter | 部分。TVSettings、MobileSettings 支持启动项、侧栏、首页预览、时钟、多行、AI 顶栏入口、搜索历史等。缺完整按键映射、菜单排序、密码、主题、卡片缩放、暗屏、代理/DNS 等 | 切换每个开关后从内容页面和重启两次读回。隐藏顶栏字幕图标后仍需从设置打开。屏蔽频道后确认首页和搜索均过滤，并可解除 |
| D03 P2 | P/settings/PlayerSettingsPresenter、SubtitleSettingsPresenter、AutoFrameRateSettingsPresenter | 部分。SettingOptions 管理倍速、默认分辨率、步长和控制超时。缺音频延迟、自动帧率、定时、完整缩放与引擎参数。默认分辨率是偏好，实际流质量另核 | 设 2160p 后播放只有 720p 的内容，读取实际轨和回退结果。逐个测试控制栏超时、长按键、系统字幕与音轨 |
| D04 P2 | P/settings/RemoteControlSettingsPresenter、BackupSettingsPresenter | 缺失。手机与电视没有跨机配对控制、DIAL、云备份、订阅导出与恢复路径 | 在授权测试环境逐项记录不可达入口。后续实现时应排除密钥、令牌和带身份信息的缓存 |
| D05 P1 | common/src/main/java/dev/luma/verba/updates 和 P/settings/AboutSimpleSettingsPresenter | 部分。AppRelease 和 VerbaModel.checkUpdate 区分 OS，设置显示手动结果，自动检查仅在满足条件时触发。Apple 分发与签名路径独立，无法复用 Android 包安装器 | 混合三个系统的标签，检查只取本 OS。撤销网络再手动检查。对照 Release、签名、安装回读和实际启动四份证据 |
| D06 P2 | R/layout/verba_guest_home、fragment_signin 和 V/StudioUi、CaptionStyle | 部分。使用项目原灯塔素材和两套字幕字体，电视登录页保留原始码和二维码。电视工作台按 960×540 比例缩放。手机小窗对字号做可读性下限，宽屏平板采用全屏分栏。平台字体字重、动画、系统键盘和安全区有差异 | tvOS 1080p、4K，iPad 横竖屏与分屏，iPhone 小宽度分别比较首页、搜索、工作台、全屏预览、字幕上移和返回焦点。小屏不得裁掉操作或让字幕覆盖网页按钮 |


## 0.3.6 增量复核

对照 [Android eb32de9](https://github.com/benjamin1108/VerbaTV/commit/eb32de9830e699e96caeea509abd63ac34131ac6) 的导航与工作台调整。tvOS 原有首页、菜单和字幕排版保留，模型目录已改为随焦点每次移动一行并填满末尾。iOS 保留可拖动的原生目录。Java 与 Swift 的窗口遍历分别通过，网络返回超大目录时的真机帧率未核验。Android 0.3.6 未改变本次对照的字幕源算法，重算的固定语料仍与基准逐字节一致。

## 0.3.5 变更专项

| 编号 | 真实源 | 新增验收与差异 |
|---|---|---|
| E01 P0 | V/PhoneDialog、PairingSession、PhoneServer 和 verba-tests/PairingChecks | 电视扫码输入 AI 密钥。核对无令牌地址和完整指纹，断网时改用遥控器。180 秒过期、6 次失败、并发、重复消费、换账号、离开、取消选模不能更新原凭证。iOS 用显式粘贴与键盘替代电视扫码。真实局域网与手机互通须单独验证 |
| E02 P1 | V/ModelDirectory、ModelInfo、ModelBrowser，verba-tests/ModelGuideChecks | 实时目录应按能力和系列分组，推荐只取有生成证据且非专用模型，结构化输出优先。搜索 QWEN plus、千问、未知词，验证结果与空态。自定义型号拒绝 URL、双点、空格和越权路径。手机、平板验证横竖屏和搜索键盘 |
| E03 P0 | V/CaptionWindow、CaptionTranslator.displayAt、NativeCaptions.render，verba-tests/CaptionWindowChecks | 替代 C06、C07 中的旧规则。检查 30 秒、8 秒、16 秒三个阈值，以及静音间隙不计、一次补译、暂停与重复轮询不闪烁、跳转重判、合并不回放。预览不得借写部分精校 |
| E04 P0 | V/SpeechCues、CaptionRefiner、TranslationService，verba-tests/SpeechCueChecks、ProviderChecks | 测滑动窗口 4–32 词、拆分词时间重复段 5–24 词、重复强调不压缩、短片段边界 950/1100 ms。精校遇到不安全合并后连续四个成功批次不合并，再恢复白名单 |


## 本轮证据与复现

| 环境 | 已实际执行 | 结果边界 |
|---|---|---|
| tvOS 模拟器 | Xcode Debug 构建。从访客首焦点依次上、右三次、确认进入工作台，检查服务商；再上、右、下切换样式，检查琥珀橙；播放键进入全屏、返回退出 | 首轮工作台与样式断言通过。登录页另用 Google 设备流程验证，取得设备码并解码真实二维码指向 Google 的设备授权页。此步骤不含用户在 Google 页确认或订阅写回 |
| tvOS 手机填密钥入口 | 访客右两次进工作台，向下进入密钥页，验证扫码页首焦点为改用遥控器，再切手动编辑、返回两级，在首页原位直接按确认 | 再次打开工作台成功，按钮高亮且原位。退出面板后 XCTest 读取 `guest.studio.hasFocus` 为 false，单条属性断言仍失败，不能将整条用例计为通过。不记录二维码、配对码或密钥 |
| tvOS 冷启动、播放与焦点 | 专用空白模拟器以访客搜索公开 ID `jNQXAC9IVRw`，确认播放七秒后返回；在同一结果再次播放、暂停、隐藏和打开控制、两次返回，长按 1.2 秒见无痕菜单，再返回 | 首版首播按返回退到系统，后续先后暴露搜索焦点回顶栏、长按被当成短按和菜单返回失焦。修正后完整 XCUITest 45.145 秒通过。新版控制栏使用未加 QA 宏的 Debug 构建再次执行，同一用例 41.590 秒通过，三次返回均保持前台和同一张卡片焦点 |
| tvOS 播放浮层 | 公开短片临时静音，验证上一个、显示控制、原生字幕长按进入工作台并逐级返回访客页 | 首轮沿用已有观看历史的模拟器，退出时首页显示继续观看，两个无历史访客页断言失败。单独用空白测试安装保留原断言重跑，控制栏与字幕长按用例分别通过。另以搜索后产生历史的冷启动用例校验同一卡片焦点 |
| tvOS 新版工具栏 | 本地开发构建只为本次验证打开 `VERBA_PLAYER_QA`，测试参数 `--verba-player-qa`。真实公开短片、手选原生字幕、静音暂停。依次下、右、左、下、上、上，检查播放键、时间轴与工具行。右移至画质，确认并返回，再进入原生字幕菜单、退出、原键长按打开工作台后返回 | 首次从时间轴向下跳到了中间的循环。修正系统先行选焦后，完整用例通过。实测 0:02 → 0:12，初次向下进入信息，向上回播放。两菜单和工作台分别返回同键，逐层退出仍在前台。截图复核原生字幕上移、跳秒数字和工具文字均可读。只验证打开选项和焦点恢复，不代表不同分辨率实际切换完成 |
| Android 对照及回归 | 从仓库根运行 `bash apple/Scripts/check.sh`，含源时间、文字、显示、精校合并约束、字幕窗口、账号、服务目录、搜索和本地配对检查 | 11 组通过，固定 Android 对照 120 轨、2160 条输入。输入和分支均有限，真实受限媒体、账号同意授权、设备发声和实际翻译另核 |
| iPad Pro 11 模拟器 | 访客首页 → AI 双语字幕 → 字幕样式 → 全屏 → 横屏 → 关闭 → 取消 → 搜索 | XCUITest 通过，复核 7 个状态。宽屏工作台实际占用全屏，左侧设置、右侧预览。没有以此证明分屏、真实 iPad、Google 授权或付费推理 |
| iPhone 17 模拟器 | 上述同路径，再进入筛选 → 点击 4K 滑块 → 应用 → 检查摘要及重置 → 重置消失 | 首测点在整行中间，4K 未打开，“重置”断言失败。重新定位实际开关并增加开关值和可重置状态检查，保留原断言再测通过。10 个状态，包含横竖屏 |
| iPhone 17 和 iPad Pro 11 模拟器的触控播放 | build 5 分别从公共搜索进入短片，暂停、拖动、转横屏、继续、再暂停和关闭，检查列表与前台状态 | 两端的筛选与工作台回归和播放用例均通过。iPad 最初在旋转间隔截到一帧黑图。两端均单独重跑，旋转后暂停三秒截图可见画面，恢复播放后进度继续。不能由此排除短暂黑帧或推断真机表现 |
| 搜索参数和公开接口 | 从仓库根运行 `bash apple/Scripts/check.sh`，Filters.swift 包括 15 个单项、6 个特征组合和 9 个日期时长组合。匿名公开搜索 NASA，分别不设限制、仅频道、仅列表、本周且 4–20 分钟 | Swift 独立测试 30 项与 Android 表精确一致，另验证不兼容条件清除。实际公开响应当时依次为 17 视频加 1 频道和 1 列表、20 频道、20 列表、20 视频。结果会变化，断言应看类型与请求条件 |
| 模型元数据 | 同脚本中的 ModelGuide.swift，按 ModelGuideChecks.java 比较目录证据、能力分类、专用模型、推荐稳定排序、英文和中文搜索、非法自定义 ID、已选项和翻页边界 | Swift 独立执行通过。使用确定性输入，没有代替真实账号模型发现、调用权限、翻译时延或费用验收 |
| 0.3.5 编译 | Xcode 的 VerbaTV 和 VerbaMobile 各自以 Debug、模拟器 SDK 构建 | 两端成功。编译验证与真实局域网、Google 授权、服务权限、真机分发分开判定 |

后续复测应保留原断言和首轮失败，用设备与构建号追加结论。账号授权、受限视频、字幕实际计费、直播、画中画、后台恢复与真机签名分别记录在[验收记录](acceptance.md)。没有得到授权时不得为了填满表格使用个人账号执行写操作。
