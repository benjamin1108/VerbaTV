# Verba TV

面向 Android TV 和 NVIDIA SHIELD 的 YouTube 客户端，基于 SmartTube 33.07 开发。当前版本为 **0.3.14**（2515）。

Apple TV、iPhone 和 iPad 移植正在验证中。详见 [Apple 安装、功能对照与已知限制](apple/README.md)。Android 与两个 Apple 平台各自独立构建和发版。

| 平台 | Actions | 发版标签 |
|---|---|---|
| Android TV / SHIELD | [发布 APK](https://github.com/benjamin1108/VerbaTV/actions/workflows/release-apk.yml) | `vX.Y.Z` |
| Apple TV | [发布 tvOS](https://github.com/benjamin1108/VerbaTV/actions/workflows/release-tvos.yml) | `tvos-vX.Y.Z` |
| iPhone / iPad | [发布 iOS](https://github.com/benjamin1108/VerbaTV/actions/workflows/release-ios.yml) | `ios-vX.Y.Z` |

## Android TV 功能

- 支持遥控器浏览、搜索、扫码登录和原生播放。
- 点播支持「自动（清晰优先）」和手动固定画质。播放器按带宽和缓冲调整清晰度，按码率和可用内存调整缓存。视频下载并发数可选自动或 1 至 8 线程。
- 顶部显示当前分区，可直接进入搜索、字幕或设置。侧栏滚到末项时保留上下文。设置面板固定标题和位置序号，按返回键回到上一级。
- 在「AI 双语字幕」中配置阿里云百炼或 Gemini，手机在同一局域网扫码输入密钥，或使用遥控器。电视实时获取可用模型，支持搜索、按系列筛选和字幕建议。密钥按本机 YouTube 账号加密保存。
- 默认上方为橙黄色简体中文，下方为小号白色英文。可分别调整字号和颜色，设置字幕位置和背景透明度。播放键可全屏预览。
- 过滤音乐、掌声等常见提示。仅对有滚动证据的自动识别轨消除回显，保留人工字幕和独立发言的重复。回退时优先读取本地译文。
- [字幕翻译](docs/android-caption-translation-plan.md)默认只做初翻。在「AI 双语字幕 → 翻译服务」可按账号开启「全局精校」。全片初翻齐备后，模型对照英文和初翻，只对疑点提出局部改译。校验未通过时保留初翻。字幕刷新对齐邻近起止边界，当前屏文字保持到切换，精校不改时间轴；切换视频时后台队列最多为最近离开的 5 个视频补完缓存，始终让当前播放优先。
- 进入首页后自动检查新版本，也可在「设置 → 关于」手动检查。

详见[电视操作、隐私及构建说明](VERBA.md)。启用翻译后，视频标题、频道、带时间的英文字幕和相关译稿可能会发送至所选服务商。初翻、补译和精校请求可能产生费用，详见本地诊断说明。

## 构建与验证

使用 JDK 17、Android SDK Platform 34 和 Build Tools 30.0.3，设置 `JAVA_HOME` 和 `ANDROID_HOME` 后在仓库根目录执行以下命令。

```bash
bash smarttubetv/verba-tests/run.sh
./gradlew :smarttubetv:assembleStfdroidRelease --max-workers=6
```

SHIELD 使用 `smarttubetv/build/outputs/apk/stfdroid/release/` 下的 arm64-v8a 安装包。覆盖安装需要原签名。应用签名私钥和个人 API 密钥均不随源码提供。

本次字幕优化在 SHIELD 正式候选包上核验了原位覆盖、首屏、重复片段、热缓存与跨视频切换。69 部视频（9,500 段）的配对对照固定同一份原文和初翻，通过 SHIELD 代发真实模型请求，67 部通过校验（31 部采纳 110 条修订），2 部保留初翻，未引入新的伪重复。逐句错位和听写同音偏差仍可能出现，详见[字幕核查记录与限制](docs/android-asr-validation.md)。

## 源码结构

- `smarttubetv` 包含电视界面、原生播放器视图和字幕工作台，字幕代码位于 `src/main/java/dev/luma/youtubetv`。
- `common` 包含播放控制、选轨及界面逻辑。
- `MediaServiceCore`、`SharedModules` 和 `exoplayer-amzn-2.10.6` 随源码提供，包含本项目对依赖的修改，无需拉取子模块。

上游版本见 [VERBA.md](VERBA.md) 和 [SmartTube 原始说明](docs/upstream/README.md)。各组件保留原有许可证。仓库未收录上游的账号响应样本、发布流程及媒体测试素材。

## 在 GitHub 发布 APK

先在 `smarttubetv/build.gradle` 更新 `stfdroid` 的 `versionName` 和 `defaultConfig.versionCode`，把修改提交至 `main`。每个版本只发布一次，可选择以下任一入口。

- 在 **Actions → Publish Verba TV APK → Run workflow** 选择 `main`。流程依据 APK 版本创建对应的 `vX.Y.Z` 标签和 Release。
- 推送与版本号一致的 `vX.Y.Z` 标签，自动发布该提交。

从 [Releases](https://github.com/benjamin1108/VerbaTV/releases) 下载签名后的安装包。SHIELD 用 `Verba-TV-arm64-v8a.apk`，32 位 ARM 电视用 `Verba-TV-armeabi-v7a.apk`，不确定时选 `Verba-TV-universal.apk`。构建任务中的中间产物没有正式签名，请使用 Release 附件。

签名任务使用 `apk-release` 环境，仅读取 `VERBA_SIGNING_P12`（Base64 编码的 PKCS#12，别名 `verbatv`）和 `VERBA_SIGNING_PASSWORD`。发布前校验包名、版本号及签名证书指纹，三个 APK 随附 `SHA256SUMS.txt` 和供电视读取的 [update.json](https://github.com/benjamin1108/VerbaTV/releases/latest/download/update.json)。签名密钥和口令保存在 GitHub 环境 Secrets 中。
