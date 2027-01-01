# Apple 登录账号点播 0.3.12（17）排查与真机验收记录

## 问题与对照结论

前序构建在 Apple TV 4K 真机上对同一公开 4K HDR 参考片（京都清晨步行，`2160p` VP9 HDR 30 fps）暴露了两类分阶段拒绝：

1. **构建 10 原 `VISIONOS` 请求体直接附加登录 `Authorization: Bearer` 返回 `400 INVALID_ARGUMENT`**：无登录回执、无播放地址，未进入媒体分段。
2. **构建 16 改用 `TVHTML5`（`7.20260901.15.00`）附加登录头后返回登录确认，但首次 SABR 媒体请求返回 `403`**：且 32 条自适应轨道均无直连 `url`，仅剩 SABR 流，旧分段回退路径无法取得 4K 直连轨。

在已登录的 Apple TV 4K 真机上执行 10 组单变量隔离矩阵实验（只改单一客户端或签名参数，不存令牌、媒体链接或个人标识），确认两项根因：

| 实验分组 | 单变量条件 | `/youtubei/v1/player` 响应 | 媒体请求结果 | 结论 |
|---|---|---|---|---|
| A1–A5 非 TV 客户端带设备 OAuth 令牌 | `VISIONOS`（含/去 `visitorData`、去 `X-Youtube-Client-*`）、`IOS 21.26.4`、`ANDROID_VR 1.65.10` | 全部 `400 INVALID_ARGUMENT` | 未进入媒体阶段 | 受限输入设备（Limited-Input-Device）签发的第三方 OAuth 令牌在 `/player` 仅被 `TVHTML5`（`clientId: 7`）接受；`TVHTML5_SIMPLY_EMBEDDED_PLAYER` 返回 `403 PERMISSION_DENIED` |
| B1 无 `signatureTimestamp` | `TVHTML5 7.20260901.15.00`，不传 `sts`，即使对媒体参数 `n` 解算 | `200 OK`（`recognized: signedIn`，`directURLCount: 0`） | SABR 首包 `403` | `/player` 缺少与当前 TV 播放器脚本匹配的 `signatureTimestamp` 时，派发的媒体令牌直接被 CDN 拒绝 |
| B2 `TVHTML5` v7 + 匹配 `tcl` 脚本 | `7.20260901.15.00` + `sts` + 对应 `tv-player-es6-tcl.js` 解算 `n` | `200 OK`（`recognized: signedIn`，`directURLCount: 0`） | SABR `200 OK`（返回 UMP 媒体块），未解算原始 `n` 则 `403` | v7 忽略 `supportXhr: false`，不提供直连分段地址；且 `sts` 与 `n` 解算脚本版本不一致（B4 交叉组）同样返回 `403` |
| B3 `TVHTML5` v5（`TV_DOWNGRADED`）+ 匹配标准 TV 脚本 | `5.20260901`（`Cobalt/4.13031-qa Starboard/1`）+ `supportXhr: false` + `sts` + 标准 `tv-player-es6.js` 解算 `n`/`sig` | `200 OK`（`recognized: signedIn`，32 条自适应轨全部给出可用直连地址，含 3 条 4K：`313`/`337`/`701`） | 偏移 `0`、`1 MiB`、`10 MiB` 字节范围请求均为 `206 Partial Content`；未解算 `n` 则 `403` | 同时满足账号授权确认、4K HDR VP9 直连字节范围并发下载、VideoToolbox 硬解与精确跳转，且无需向媒体 CDN 发送任何账号凭证 |

补充核对端点兼容性：`TVHTML5 5.20260901` 仅用于已登录点播的 `/youtubei/v1/player`；`/youtubei/v1/browse` 与已登录 `/youtubei/v1/next`（章节、相关推荐、评论）继续使用 `TVHTML5 7.20260901.15.00`（修复此前 `PlaybackAccount.load(.next)` 误走 `WEB` 上下文的问题）。

## 实现要点（Build 17）

- **`TVPlayerChallenge`（JavaScriptCore 本地挑战解算）**：匿名请求 `https://www.youtube.com/tv`（不携带 Cookie 或账号令牌），提取标准 `tv-player-es6.js` 路径与 `signatureTimestamp`，结合本地打包的 `yt-solver.txt`（与 `MediaServiceCore` 同源的 `meriyah` + `astring` + `yt.solver.core.js`）在 `JSContext` 中预编译并缓存至本地 `Caches/verba-tv-player-js-v1.json`。单次 `/player` 响应内对 `adaptiveFormats`、`formats` 和 `serverAbrStreamingUrl` 批量解算 `n` 与 `signatureCipher`/`cipher`，严格校验 `https://*.googlevideo.com` 主机白名单。
- **严格账号与传输边界**：点播必须使用当前登录账号通过 `PlaybackAccount` 请求并核验 `recognized == true`；绝不退回访客请求，绝不向 `*.googlevideo.com` 转发 `Authorization` 或 Cookie，收到 `401`/`403`/`429` 立即停止当前会话后续请求并保留拒绝记录，不降清晰度充当通过。直播（`AVPlayer`）与 Android 代码未作改动。
- **媒体 403 分轨计数**：`RelaySample` 与 `RelayDownload` 分别统计视频轨与音频轨 HTTP `403` 次数（`video403`、`audio403`），便于独立核对音视频拒绝。
- **离线单元测试**：`bash apple/Scripts/check.sh` 全部 79 项检查通过，零编译警告，所有 Apple 源文件与脚本均不超过 1000 行。

## Apple TV 4K 真机联网验收

测试设备为已登录真实账号的 Apple TV 4K（第 3 代），保留原账号、自动画质、自动并发（峰值 3 路）与历史进度，使用无痕播放与静音模式，关闭字幕翻译以免产生模型计费。

### 1. 京都原片（4K HDR VP9 30 fps）首开与重复打开

三次独立冷启动应用并打开原片，全部确认账号登录（`accountConfirmed: true`），自动命中最高画质 `videoItag: 337`（`3840x2160` VP9 Profile 2 HDR，标称 `24.1 Mbps`）+ `audioItag: 140`（AAC），MPV `videotoolbox` 硬解直连：

| 轮次 | 首帧起播耗时 | 实际轨道与解码 | 稳态缓冲 | 视频请求数 | 音频请求数 | 视频 403 | 音频 403 | 解码 / 输出掉帧 |
|---|---|---|---|---|---|---|---|---|
| 第 1 次打开 | `1.799 s` | `337 + 140` · `3840x2160` HDR VP9 · `videotoolbox` | `35.13 s` | `104` | `3` | `0` | `0` | `0 / 0` |
| 第 2 次打开（复用脚本缓存） | `1.485 s` | `337 + 140` · `3840x2160` HDR VP9 · `videotoolbox` | `35.10 s` | `104` | `3` | `0` | `0` | `0 / 0` |
| 第 3 次打开（复用脚本缓存） | `1.504 s` | `337 + 140` · `3840x2160` HDR VP9 · `videotoolbox` | `35.10 s` | `104` | `3` | `0` | `0` | `0 / 0` |

### 2. 连续快进快退与 12 次远近跳章

在第 1 次打开会话中依次执行 4 组方向键快进快退、4 次远近章节跳转并续播观察 110 秒，随后再执行 8 次连续跨区间快速跳章并续播 22 秒：

| 操作类型 | 目标位置 | 恢复就绪耗时（`ready`） | 时钟推进确认耗时（`confirm`） |
|---|---|---|---|
| 单步快进 `+10 s` / 单步快退 `-10 s` | `53 s` / `46 s` | `1.087 s` / `2.157 s` | `3.082 s` / `3.893 s` |
| 连按快进 `+80 s`（8 连按合并）/ 连按快退 `-50 s`（5 连按合并） | `128 s` / `80 s` | `5.693 s` / `3.688 s` | `7.479 s` / `5.241 s` |
| 首轮 4 次远近跳章 | `570 s`、`1637 s`、`10 s`、`1168 s` | `1.407 s – 2.445 s` | `3.635 s – 3.932 s` |
| 连续 8 次远近压力跳章 | `1921 s`、`871 s`、`1571 s`、`970 s`、`1637 s`、`10 s`、`1487 s`、`570 s` | `1.123 s – 2.625 s` | `3.378 s – 4.731 s` |

- 整轮累计发起 `893` 次视频分段请求、`23` 次音频分段请求，并发峰值 `3` 路，重试 `0` 次，回退 `0` 次。
- **视频 403 为 `0`，音频 403 为 `0`**；解码掉帧全程 `0`，输出掉帧仅在首轮密集跳章期间出现 `1` 帧，压力跳章结束后为 `0 / 0`，稳态视频缓冲 `33.87 s – 35.13 s`。

### 3. 纽约 4K60 片源交叉复核

此前构建 10 访客路径曾在该 4K60 片源约 `9.08 s` 处出现音频 `403`。使用构建 17 登录账号实测：

- `2.011 s` 出首帧，命中 `videoItag: 315`（`3840x2160` VP9 60 fps，`videotoolbox` 硬解直连）+ `audioItag: 140`，并发峰值 `3` 路，缓冲 `44.84 s`。
- 依次执行 `+30 s`（`ready 3.419 s`）、`-20 s`（`2.264 s`）、远跳章节 `2092 s`（`2.150 s`）、回跳章节 `163 s`（`2.414 s`）并续播 15 秒，累计 `297` 次视频请求、`8` 次音频请求，**视频 403 为 `0`，音频 403 为 `0`**，解码与输出掉帧均为 `0`。
- 全程 `verba-tv-last-http.json` 未新增任何 HTTP 拒绝记录。按用户要求跳过 30 分钟长播实验，并在验收后清除测试搜索词、临时诊断缓存与 UI 测试运行器。

## 三端正式包原位部署核对

使用不含 `VERBA_PLAYER_QA` 编译宏的正式签名 Release 配置（`0.3.12` Build `17`），原位覆盖安装至同一局域网内的 Apple TV 4K、iPhone 与 iPad，核对代码签名、描述文件、OAuth 客户端回调配置以及升级前后的已登录会话、观看进度与偏好设置完整保留。
