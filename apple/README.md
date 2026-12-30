# Verba TV · Apple 平台

当前移植基线为 [Android TV 0.3.5 / 14289fe](https://github.com/benjamin1108/VerbaTV/tree/14289fe1e57496a504d7a747b19fba20e2c22f3b)。另同步 Android 0.3.6 的模型目录滚动。两个 Apple 版本均在验收中。已在 Apple 播放器中验证短片和字幕。部分长视频在继续取片时需要 YouTube 额外验证，暂时无法保证全程原生播放。下表列出移植范围，验收结论与实现分开记录。

| 平台 | Scheme | Bundle ID | 仅触发本平台的标签 | 操作 |
|---|---|---|---|---|
| tvOS 17+ | VerbaTV | dev.luma.verba.appletv | `tvos-vX.Y.Z` | [发布 Apple TV](../.github/workflows/release-tvos.yml) |
| iOS / iPadOS 17+ | VerbaMobile | dev.luma.verba.mobile | `ios-vX.Y.Z` | [发布 iPhone 和 iPad](../.github/workflows/release-ios.yml) |
| Android TV | stfdroid | dev.luma.verba.smarttv | `vX.Y.Z` | [原有 APK 流程](../.github/workflows/release-apk.yml) |

## 安装和使用

1. 在 Mac 上用 Xcode 16 或更新版本打开 [Verba.xcodeproj](Verba.xcodeproj)。选择对应的 scheme 和目标设备，在 Signing & Capabilities 中设置自己的 Team。实机需已配对并允许开发调试。首次使用个人 Team 可能需要填写可注册的 Bundle ID。覆盖升级应一直使用相同的 Team 和 Bundle ID。
2. GitHub 两个 Apple 工作流分别从自己的 target 读取版本，只构建一种设备版本，核验平台、包名、arm64 和 Android 原始字体及预览图。手动运行默认仅验证，发布时另选 publish 或推送本平台版本标签。两个工作流生成独立的未签名 IPA、SHA256SUMS.txt 和预发布说明，保留 Android 正式版的 latest。未签名 IPA 需要自行签名才能安装。个人证书、私钥和设备描述文件均不上传到 Actions。标签已存在时不要重复发布。
3. 访客从搜索进入公开视频。电视用方向键移动焦点，确认打开，返回逐层退出，长按卡片打开操作菜单。在 AI 双语字幕中用左右键修改选项，播放键全屏预览。手机和平板可点按或长按，拖动进度条，双击画面左右侧快退、快进。播放器中的字幕工作台与主页共用配置。
4. 在已启用登录的电视上选择「登录账号」。用手机扫描二维码，在 Google 页面确认账号并授权。如果 Google 只返回单独的设备码，可先用「扫码复制验证码」复制短码，再切回登录二维码进入 Google 粘贴。手机客户端调用系统授权页，返回后将登录会话保存在本机钥匙串。
5. 在字幕工作台选择百炼北京、百炼新加坡或 Gemini。电视上选择 API 密钥，在同一可信家庭网络用手机扫码，核对电视上的地址与证书指纹，也可用遥控器输入。配对最多三分钟、六次验证，离开即关闭。手机及平板可在本机粘贴。验证后选择模型并保存。翻译以英文字幕轨为来源，没有英文轨道时不转写音频。

### 点播加载和播放信息

在 iPhone 和 iPad 视频区上推或点全屏键进入横屏，下拉返回。原本处于横向的 iPad 可回到带推荐栏的布局。进度条可以点按或拖动，松手提交定位。手机和平板点播放器齿轮中的「播放信息」，电视在底部工具栏选择「播放信息」，再次选择即可关闭。

- MPV 直连点播将视频和音频分别交给当前会话的回环服务。仅在收到与请求范围匹配的 206 响应后扩展预取。分片按字节偏移顺序送给播放器，先到的前缀立即送出。切换片源或退出销毁缓存。音频单独顺序下载。直播、AVPlayer 和 SABR 不走这套预取。
- 「设置 → 播放器 → 视频下载并发数」默认自动。低于 3 Mbps 用单路分段，达到 3、12、40 Mbps 时分别用最多 2、3、5 路。可手动指定 2 至 8 路，选「单路」关闭分段预取。并发请求可能共用 TCP 连接。近期完整块缓存最多占 8 MiB 视频和 4 MiB 音频。
- 分段模式下，MPV 初始化期间同时请求所选音视频的首段。播放器接入时复用正在传输的数据。每条轨道在接入前最多保留一个首段，第一笔读取的偏移不匹配则取消预取。
- 多路下载按标称视频码率选取约 1.25 秒的首段，最小 512 KiB，最大不超过常规分段。根据收到首批数据后的传输速度，快网转回大分段，慢网先按小分段传输，再逐步增大以免开头一段长时间阻塞后续数据。较小的分段会增加请求数。快网测量仅在同一条轨道内保留 15 秒。定位时优先处理新位置，已缓存的连续分段可直接读出，遇到空缺只补齐缺失区间。
- 标称码率取自所选轨道。视频码率由 MPV 按关键帧区间测量，初始可能没有数据。下载速度按约一秒内收到的网络字节计算。预取完成时显示空闲是正常现象。视频缓冲表示播放器报告的缓存时长，不能单独证明外接音轨连续。掉帧按解码和输出分别显示。
- 真机在所选分辨率下优先选择 VideoToolbox 支持的编码。硬解条件相同时，高于 1080p 的视频优先选 HDR。MPV 请求 VideoToolbox 解码，设备不支持时允许软件解码。「内核」显示 MPV 或 AVPlayer。「解码」单独显示 MPV 的 hwdec-current，未返回前显示待确认。AVPlayer 的解码由系统管理。模拟器结果不能代表真机。
- Debug 模拟器可用 `--verba-check-buffer` 对固定公开课静音播放并定位到 198、690 和 8 秒。可追加 `--verba-single` 或 `--verba-double` 对照。采样保存在应用 `Library/Caches/verba-buffer.json`，只记录播放时钟、网络统计及状态，不存媒体地址或账户标识。以播放时钟越过目标 0.08 秒、继续推进至 4 秒为准。该检查不等于整片播放或真机硬解验收。

### 发布维护

- 电视使用项目自己的 [Google 设备授权客户端](https://developers.google.com/identity/protocols/oauth2/limited-input-device)。普通用户只接触 Google 确认页。开发签名的电视在部署时由维护者运行 [provision-tv.sh](Scripts/provision-tv.sh)，安装机只传入本项目的私有配置。应用导入本机钥匙串后删除临时文件。升级沿用同一签名和标识，无须反复配置。公开 IPA 不分发设备客户端密钥。公开版仍需有经授权的服务处理设备授权交换，具备该能力前暂缓电视公开发行。
- iOS 登录走 [原生授权码和 PKCE 流程](https://developers.google.com/identity/protocols/oauth2/native-app)，仅使用与应用包名匹配的公开客户端标识。本机 Xcode 的 Debug 与 Release 配置从忽略提交的 `apple/Local.xcconfig` 读取 `VERBA_IOS_CLIENT_PREFIX`，取值是已绑定 `dev.luma.verba.mobile` 的 iOS 客户端标识中首个点以前的部分。GitHub Actions 从同名仓库 secret 读取，兼容已有变量。流水线在缺少配置时停止，并校验成品中客户端标识与反向回调 scheme。移动包不使用电视密钥。发布前须在真机测试系统回调。
- 源码、工作流和发布产物均不得包含密钥、令牌、配对二维码、签名证书或用户会话。Google 授权与字幕 API 密钥独立，互不代用。

## 实现与验收

两份迁移说明书分别描述 [Android TV 到 tvOS](../docs/porting/android-to-tvos.md) 和 [tvOS 到 iOS](../docs/porting/tvos-to-ios.md)。配套 [Android 函数和资源索引](../docs/porting/android-index.md) 给出上游定位点。完整操作对照见[功能差异审计](../docs/porting/functional-audit.md)、[验收记录](../docs/porting/acceptance.md)和[电视视觉参照](../docs/porting/tvos-visuals/README.md)。

| 范围 | Apple 实现 | 验收和差异 |
|---|---|---|
| A01–A03 浏览 | `Core/YouTube` 的真实栏目、检索、续页、元数据和服务端筛选，`UI/Browse` 的侧栏、排序、固定、搜索历史和屏蔽 | 移动版首页按来源展示订阅视频、观看相关推荐和公开内容，频道有单独入口。见 [iOS Build 8 复验](../docs/porting/ios-home-acceptance.md)。tvOS 访客无内容时保留搜索引导。Android 的预热及儿童身份策略尚未移植 |
| A04–A06 账号与互动 | 钥匙串、设备码轮询、刷新、评分和订阅回读、评论读取、章节、队列、稍后观看、历史续播、分享 | Apple TV 真机完成扫码、Google 授权、频道读取和会话落盘。手机、平板模拟器已到达 Google 的 Verba TV 账号输入页。iPhone 升级后的原会话已从首页读到订阅视频。移动端重新授权回调、评分和订阅写入尚待实测。历史、稍后观看、屏蔽和队列为本机记录。评论只读取前三页，未覆盖回复、云端列表编辑、直播聊天、通知和手机遥控配对 |
| B01–B04 播放 | `Core/Player` 实现 MPV 直连点播与 AVPlayer 会话、分离轨 SABR / UMP、fMP4 索引与回环 HLS、直接流、缓冲和重试、选轨、倍速、循环、进度与画中画入口 | 短片可起播、暂停、跳转和显示原生英文字幕。章节菜单使用原生播放器。分离音视频会先检查各自的目标分片，成功后提交新位置。部分长视频拒绝目标分片时提示并保留原进度，此时仍无法播放所选章节。普通播放失败后，只有用户主动选择才会启用其他播放入口。直播依赖可用的 Apple 播放清单。未完成直播 SABR、全格式 HDR / 4K、电视自动帧率、全部硬解策略及真机连续播放验收 |
| B05 社区功能 | 可选 SponsorBlock 赞助片段跳过和 DeArrow 标题替换 | 按设置启用，未覆盖全部类别、白名单、提示和社区封面 |
| C 字幕 | `Core/Captions` 读取 JSON3、TTML、srv3、传统 XML、WebVTT，执行 ASR 去重、动态规划分句、语音标记过滤、媒体时钟同步、预览与精校分离、连续语音 30 秒接入与 8 秒退回阈值、拒绝不安全合并后四批逐条翻译、编号冲突隔离、缓存与重试 | 有 Android 原算法逐行对照和合成协议测试。真实付费模型、弱网长时间精校、后台系统挂起后行为尚待验证。旧 Android 数据不会自动迁入 |
| D 设置 | 局域网扫码填密钥、三个服务槽、模型分页筛选和分类建议、显示模式、样式、语言和地区、播放和侧栏设置 | 真实模型目录和密钥授权未验。界面使用简体中文。未覆盖上游所有偏好、备份、家长锁及按键重映射 |
| E 视觉 | `UI/Design`、`UI/Studio`、`UI/Player` 共享设计常量、字幕和加载层。两个 target 直接打包 Android 的字体、OFL 授权文本与灯塔图 | tvOS 模拟器验证首页、工作台和全屏预览。遥控焦点、系统控件和触摸布局按平台实现，没有声称逐像素完全一致 |
| F 更新 | 每个平台单独工作流，客户端只读取本平台标签，成功自动查询后六小时内不再查询 | Apple 设备仍需重新签名与安装。不会在 Apple 平台执行 Android APK 自更新 |

## 隐私和费用

Google 令牌、电视 OAuth 配置和每个账号的字幕服务配置使用本机 Keychain。移动端包内含本应用的公开 iOS 客户端标识与回调 scheme。账号下的观看记录、操作偏好和字幕缓存保存在设备内。Google 登录由本人授权，翻译密钥由用户按需提供。视频播放地址不写入历史。分片服务只绑定 127.0.0.1，使用临时端口和每次播放独立的路径。

开启翻译会把英文字幕发往选定的模型服务。快速预览和整轨精校可能重复计费。应用进程存活时，观看超过 15 秒的任务离开后最多保留 10 分钟，最多 5 项。关闭翻译并保存可停止后续任务，已发送的请求可能仍计费。异常诊断在本机缓存区保存最多 32 条，下一次清理时删除超过 48 小时的记录。内容含脱敏后的请求正文、英文字幕和至多 128 KiB 响应。请勿公开上传。诊断不保存认证头。启用社区查询时会把视频 ID 哈希前缀发送至相应服务。

## 回归检查

从仓库根目录执行以下命令。共享检查使用 macOS SDK，不需要 Xcode 登录、模型密钥或真实账号。每个 Apple 源文件和构建脚本不得超过 1000 行。

```bash
bash apple/Scripts/check.sh
```

在已配置 Android JDK 17 和 Gradle 依赖的机器上，可直接从未改动的 Android 类重算基准并逐字节比较。120 条样本来自固定随机种子的合成语句，共 2160 个输入片段。比对内容为开始时间、结束时间、原文、显示文本、允许合并两段或三段的标记。验收用原始输出，不允许遇到差异时直接覆写基准。

```bash
bash apple/Scripts/android-reference.sh | cmp - apple/Tests/android-reference.tsv
```

联网冒烟检查仅在 Debug 模拟器中通过启动参数 `--verba-check-public-clip` 显式启动。它以无痕方式播放公开视频，读取首帧、播放时间、原生字幕、实际启用的 AVPlayerItem 音视频轨和跳转结果。输出保存在模拟器应用 Documents/verba-smoke.json。HLS 的静态 AVAsset 轨道列表可能为空，应一起检查 enabledAudio、audioSelected 和 enabledVideo。检查会静音此播放实例，不能证明扬声器出声或音画主观同步。
