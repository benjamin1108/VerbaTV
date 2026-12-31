# Apple 端连续播放与跨境点播

本次比较锁定 Verba TV `c2dab91`、SmartTube 33.07 `553d5f0` 和 2026 年 12 月 30 日查询时的上游 `a4e27f4`。以下链接都指向具体提交。只对照调度思想，在 Swift / AVFoundation 层独立实现。没有引入第三方播放器、脚本、媒体、密钥或许可证变更。

[本轮验收记录](apple-buffering-results.md)保留并行首轮的等待、错开复测、实网失败及各组完整数据。

## 为什么之前会等

旧版将点播交给单变体 HLS。AVPlayer 设定的本地前向偏好是 12 秒，直到它请求某一片时，本地代理才向上游整批取回。SABR 还要按序更新会话。前一个请求很慢时，另一条轨的读取也可能在等同一批。以前报给上游的带宽至少 4 Mbps，播放速度固定为 1。它们都无法描述实际链路。

同一组合成分片下，旧版从启动后 17.195 秒才开始请求媒体时间 28.050 秒的片段，37.710 秒组包完成。画面时钟在约 27.92 秒耗尽。提前分片请求后，即使 AVPlayer 的 12 秒偏好不变，应用也能在它需要时从本机响应。拖回仍在缓存中的内容会立即得到更长的连续区间。这解释了可复现的一种现象，无法凭此判定每个用户视频的原因。

## 代码路径与决策

1. [Playback](../../apple/Core/Player/Playback.swift) 在点播代理就绪、意图为播放且从头开始时立即补充。恢复历史进度先定位。直播及直接媒体沿用原来的 AVPlayer 路径。每次成功的预取都会触发下一次评估，无须再等一个界面计时周期。
2. [SegmentStore](../../apple/Core/Player/SegmentIndex.swift) 从时钟所在的连续已加载区间末端出发，分别沿音频与视频索引逐片检查，以较短轨的连续终点决定下一片。未来的孤立区间不计入余量。一个会话只执行一批请求，多个本机请求共用它。拖动增加代次，旧响应即使迟到也不得写回。章节预检失败保留旧位置。
3. [ReserveTarget](../../apple/Core/Player/ReservePolicy.swift) 用最近 16 个成功传输的最长完整耗时覆盖长尾，含排队和首字节等待。有效吞吐取最近三个至少 16 KiB 批次的中位值。令 r 是播放倍速，D 是已选音视频总码率，G 是实测吞吐，T 是最长批次耗时。目标媒体秒数为 `min(90, 42 + 2T + 8 × min(2, Dr/G)) × r`，还受字节预算约束。42 秒是这组 20 秒延迟注入的保护起点。该经验式需要持续用实网证据校准。
4. 每次离高水位只差约 3 秒观看时间或目标的 10% 时就续填，取更小的差值。高水位上调时立即重算。主动暂停、待确认章节、前台请求、已到片尾、明确拒绝、暂时退避、切换交接和内存不足会推迟新预取。手动指定画质维持用户选择。
5. 每个媒体缓存按物理内存分为 16、24、40 MiB。真机每秒读取进程可用内存，先留 64 MiB 余地，再取余量加现有缓存的四分之一，与设备档位取小。按其中 75% 和轨道码率折算前向时长。压力下优先淘汰已播内容，不为预取挤出正在播放的数据。模拟器和 macOS 测试进程没有真机限额，使用保守的测试预算。每个响应另有 48 MiB 上限，读取前检查声明大小，分块到达时再次检查。切换时最多两路媒体缓存，AVFoundation 解码、网络及解析内存另计。缓存上限不代表进程驻留总量。
6. [AdaptiveQuality](../../apple/Core/Player/AdaptiveQuality.swift) 在自动模式下依据连续两次严重不足或三次持续不足、实际倍速及可播余量判断降档。选取相同音轨，给候选预留链路，旧流缓存命中照常交付。最多 14 秒的限制仅适用于切换期间旧流的新下载，且随原流余量缩短。低画质提前准备解码需要的前置分片，静音待机播放器就绪后再交接。允许向前最多 50 毫秒，禁止向后跳。保留音量、静音、倍速、字幕和原来的显示层。暂停、跳转、手动换档、退出或更换倍速撤销待机。当前只自动降档，恢复更高画质由用户选择或下一次打开时重新评估。
7. [MediaDownload](../../apple/Core/Player/MediaDownload.swift) 用独立的临时会话复用连接，不跟随 HTTP 重定向。408、部分 5xx、超时或断连每次传输最多再试一次，遵守短 Retry-After。403、429 和上游明确拒绝不在这条重试路径内。SABR 响应中的 [状态 3](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/sabr/src/main/proto/sabr/videostreaming/stream_protection_status.proto#L8-L16) 表示要求客户端验证。HTTP 200 只能说明请求有回应。当前不改变认证、应用身份或登录范围，也不自动切换内嵌或外部播放器。

## 对照上游

| 来源与定位 | 观察、取舍和反例 |
| --- | --- |
| SmartTube 33.07 [ExoPlayerInitializer](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/common/src/main/java/com/liskovsoft/smartyoutubetv2/common/exoplayer/other/ExoPlayerInitializer.java#L110-L153)、[TimedLoadControl](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/common/src/main/java/com/liskovsoft/smartyoutubetv2/common/exoplayer/other/TimedLoadControl.java#L119-L168)、[Verba 同名文件](https://github.com/benjamin1108/VerbaTV/blob/c2dab912030bde09327121e9ec70b0a96fc2d9c2/common/src/main/java/com/liskovsoft/smartyoutubetv2/common/exoplayer/other/ExoPlayerInitializer.java#L117-L160) | 33.07 中档的初始最小和最大值均为 30 秒，高档 50 秒，最高档 50–100 秒。其饥饿保护允许有条件再加载至多 10 秒，并检查字节上限。Verba 缩短启动阈值至 1.25 秒，低内存分支使用 8–16 秒和 32 MiB。Apple 保留加载与播放备妥两种判断，直接套用 16 秒无法覆盖测试中的 20 秒中断。 |
| [SabrMediaPeriod](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/SabrMediaPeriod.java#L181-L219)、[CompositeSequenceableLoader](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/source/CompositeSequenceableLoader.java#L32-L82) | 各轨共享定位动作，优先推进较慢轨。Swift 用独立音视频时间轴和较短连续区间。单看音频或最后一个未来区间会掩盖画面断流。 |
| [SabrManifest](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/manifest/SabrManifest.java#L818-L847)、[DefaultSabrChunkSource 选轨](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/DefaultSabrChunkSource.java#L424-L475)及[出错分支](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/DefaultSabrChunkSource.java#L879-L981) | 上游这个请求字段取所选轨道的码率，写入 1 倍速，选轨另有播放位置、已缓冲时长、队列和格式暂时排除逻辑。Apple 将实测吞吐、实际倍速和精确音轨传入独立决策。只根据单次慢请求降档在短时断流中会误切。 |
| 最新快照 [SabrLivePrefetcher](https://github.com/yuliskov/SmartTube/blob/a4e27f4b4b3883a6a0ecb91528cf3b899584708a/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/SabrLivePrefetcher.java#L145-L198)、[SabrProcessor](https://github.com/yuliskov/SmartTube/blob/a4e27f4b4b3883a6a0ecb91528cf3b899584708a/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/parser/SabrProcessor.java#L181-L196) | 对比 Git 树对象，33.07 与 Verba 基线的 SABR 主目录 110 个 Java/Kotlin/proto 文件完全一致。上游新快照在该集合改变两项，分别涉及直播预取以及已选格式映射的键。没有把直播预取直接移到点播。Verba 的 ExoPlayer 核心和界面层另有修改，不能以 SABR 子树相同推断整套播放逻辑相同。 |
| Media3 `c2ad13e` [DefaultLoadControl](https://github.com/androidx/media/blob/c2ad13e8f34b72c4b4bf63bfa0af811e0f129e14/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/DefaultLoadControl.java#L766-L810)、[AdaptiveTrackSelection](https://github.com/androidx/media/blob/c2ad13e8f34b72c4b4bf63bfa0af811e0f129e14/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/trackselection/AdaptiveTrackSelection.java#L530-L565)、[首字节估计](https://github.com/androidx/media/blob/c2ad13e8f34b72c4b4bf63bfa0af811e0f129e14/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/trackselection/AdaptiveTrackSelection.java#L772-L795) | 用时间和大小共同控制，速率选择考虑已有余量。借鉴原则，Apple 以整批可用时间估算，单列首字节，避免重复扣减延迟。 |
| Shaka `cf02fc7` [StreamingEngine](https://github.com/shaka-project/shaka-player/blob/cf02fc75dafc2f7bdd76124f135b7d221c575f5d/lib/media/streaming_engine.js#L1998-L2105)、[轨道偏差](https://github.com/shaka-project/shaka-player/blob/cf02fc75dafc2f7bdd76124f135b7d221c575f5d/lib/media/streaming_engine.js#L2202-L2221)、[SimpleAbrManager](https://github.com/shaka-project/shaka-player/blob/cf02fc75dafc2f7bdd76124f135b7d221c575f5d/lib/abr/simple_abr_manager.js#L553-L575) | 逐轨检查前向缓冲并限制跑得过快的轨道，切换有冷却时间。Apple 合并同一批音视频请求，保留 30 秒冷却，避免并发占满同一条慢链路。 |
| hls.js `f3250ed` [AbrController](https://github.com/video-dev/hls.js/blob/f3250ed4928c972e23340223ede00ee2c75f4893/src/controller/abr-controller.ts#L305-L383) 和 [EWMA 估计](https://github.com/video-dev/hls.js/blob/f3250ed4928c972e23340223ede00ee2c75f4893/src/utils/ewma-bandwidth-estimator.ts#L48-L90) | 比较剩余下载时间与耗尽时间。Apple 不丢弃正在播放的项目，先准备低码率候选，记录实际交接差。早期版本在共享限速下两路同时争用导致超时。 |
| dash.js `5694d9d` [ScheduleController](https://github.com/Dash-Industry-Forum/dash.js/blob/5694d9dc2c538b3296390c248a4b55506ac2fab6/src/streaming/controllers/ScheduleController.js#L323-L342)、[BufferController](https://github.com/Dash-Industry-Forum/dash.js/blob/5694d9dc2c538b3296390c248a4b55506ac2fab6/src/streaming/controllers/BufferController.js#L425-L450) | 整片预算和容量压力反馈独立于时间目标。采用严格追加检查、已播优先回收和接近高水位即续填。 |

## 重跑与判定

在配有 Xcode、Python 3 和 FFmpeg 的 Mac 上，从仓库根目录运行。测试目录须有足够存储空间。每次都使用独立结果目录，不会安装到已配对设备。

```bash
work="$(mktemp -d)"
bash apple/Scripts/check.sh
bash apple/Scripts/test-buffer.sh wave "$work"
bash apple/Scripts/test-buffer-tv.sh "$work" shared
bash apple/Scripts/test-tv.sh continuous
```

- 依次对 `normal`、`wave`、`roaming`、`retry`、`abr`、`shared` 运行首个长测脚本。受控响应在进程内生成，本地 HLS、音视频解码和实时播放由系统完成。另有真实本机 HTTP 请求测试覆盖分块传输、取消、长度、503、429 和重定向。
- `real` 和 `mit` 使用访客路径播放两段非音乐讲课。独立记录，不以合成通过替代。不得把不可用的时间点改短或重复提交被拒请求。真实用户账号和字幕 AI 并发压力须另行实测。
- 首次前进后至少观察 1,800 秒。第 90、480、960、1,420 秒各回退 22、44、74、80 秒。每次应到目标并再前进两秒。禁止临时拖动救回。0.75 秒以上非主动等待、不可恢复错误、未完成跳转、低水位后未恢复、缓存越界、采样缺失都保留失败标记。合成脚本允许短时调试，短跑不会得到长测通过结论。
- 每条记录区分播放器连续缓冲、代理音视频连续终点、首字节、整批耗时、按轨媒体时长、传输大小、估算吞吐、主动暂停/切换/退避、解码帧和错误。仅测试编译条件输出事件。外发只使用匿名数值汇总，不包含原始媒体、账户数据或请求 URL。
