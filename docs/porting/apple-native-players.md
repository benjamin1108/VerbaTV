# Verba TV · Apple TV 原生播放方案核查

**结论**　保留 Verba 内部的 AVPlayer、遥控器、字幕和章节交互。Apple TV 有 [Google 发布的 YouTube 应用](https://apps.apple.com/us/app/youtube/id544007664?platform=tv)。在 [Google 的公开接口清单](https://developers.google.com/youtube/apis)里，未找到让第三方 tvOS 应用直接集成的 YouTube 官方原生播放 SDK。已有的 Google 登录能读取获准的[视频资料](https://developers.google.com/youtube/v3/docs/videos/list)，无法保证后续每批音视频数据都能取得。没有证据表明个人用户需要购买验证服务或重建 Google Cloud 项目。

## 从开源项目能确认什么

| 项目与核查版本 | Apple TV 怎么播 | 可以借鉴的部分和限制 |
|---|---|---|
| [ReactTube v0.7.0](https://github.com/Duell10111/ReactTube/releases/tag/v0.7.0) | [按可用能力选源](https://github.com/Duell10111/ReactTube/blob/ce5175fc05682176948b7f09c83c17a633972bd0/src/utils/AutomaticPlayback.ts#L14-L34)，可用上游 HLS，也可以[在本机向 AVPlayer 提供分片](https://github.com/Duell10111/ReactTube/blob/ce5175fc05682176948b7f09c83c17a633972bd0/modules/media-server/ios/LocalMediaServer.swift#L1-L17)。 | 与 Verba 的播放结构最接近。需要区分准备超时、缺片和[明确访问错误](https://github.com/Duell10111/ReactTube/blob/ce5175fc05682176948b7f09c83c17a633972bd0/src/utils/AutomaticPlayback.ts#L225-L235)。其[当前实现](https://github.com/Duell10111/ReactTube/blob/ce5175fc05682176948b7f09c83c17a633972bd0/src/utils/SabrPlayback.ts#L268-L273)明确警告，验证状态未确认时，跳转后可能停止。 |
| [SmartTubeIOS](https://github.com/milika/SmartTubeIOS/blob/3eb8063e235f850cd304708f46f8d71600e397e9/SmartTubeIOS/Package.swift#L7-L11) | [直接使用 AVPlayer](https://github.com/milika/SmartTubeIOS/blob/3eb8063e235f850cd304708f46f8d71600e397e9/SmartTubeIOS/Sources/SmartTubeIOS/ViewModels/PlaybackViewModel.swift#L252)，当服务提供可用分轨时，[在本机组合音轨和画面](https://github.com/milika/SmartTubeIOS/blob/3eb8063e235f850cd304708f46f8d71600e397e9/SmartTubeIOS/Sources/SmartTubeIOS/ViewModels/PlaybackViewModel%2BFallback.swift#L1588-L1614)，[跳转调用原生 seek](https://github.com/milika/SmartTubeIOS/blob/3eb8063e235f850cd304708f46f8d71600e397e9/SmartTubeIOS/Sources/SmartTubeIOS/ViewModels/PlaybackViewModel%2BControls.swift#L88-L98)。 | 可以借鉴分轨时长校验和音轨加载。其[更新记录](https://github.com/milika/SmartTubeIOS/blob/3eb8063e235f850cd304708f46f8d71600e397e9/CHANGELOG.md#L36)中的 60 秒等待发生在打开音轨阶段。[两分钟后冻结的用户报告](https://github.com/milika/SmartTubeIOS/issues/108)涉及其他版本，尚无同片同原因证据。 |
| [Invidious TV](https://github.com/leolobato/invidious-tv/blob/5a71782fbfef606fd49add89881c05f96e013651/README.md#L3-L10) | [由 Invidious 实例提供视频信息](https://github.com/leolobato/invidious-tv/blob/5a71782fbfef606fd49add89881c05f96e013651/Packages/InvidiousKit/Sources/InvidiousKit/API/InvidiousClient.swift#L63-L65)，[本地用 mpv 播分轨](https://github.com/leolobato/invidious-tv/blob/5a71782fbfef606fd49add89881c05f96e013651/Shared/Player/PlayerViewModel.swift#L207-L220)。 | 多了第三方或自建服务和实例账号依赖。单换解码器不能解决服务没有交付媒体的问题。 |
| [Yattee 当前架构](https://docs.yattee.stream/docs/overview/what-is-yattee) | Apple 客户端可以配合自建的 Yattee Server，已有直接媒体链接也可以本机播放。 | 可以参考播放与来源分离的设计。采用后端会增加运维和数据处理负担，当前不引入。 |

### ReactTube 的真机缺片案例

[开发记录](https://github.com/Duell10111/ReactTube/blob/ce5175fc05682176948b7f09c83c17a633972bd0/docs/plans/PLAYBACK_REWORK_PLAN.md#L884-L929)显示，Apple TV 会并发拉取音频和视频，两轨片段的起止时间并不一致。若按拉得更远的那条轨道安排下一次请求，可能直接漏掉另一轨的一个片段。该项目改用两轨中较早的结束时间，根据实际索引计算跳转位置，并保护仍有请求等待的片段。[作者公布的 1500 个片段无失败](https://github.com/Duell10111/ReactTube/blob/ce5175fc05682176948b7f09c83c17a633972bd0/docs/plans/PLAYBACK_REWORK_PLAN.md#L936-L945)来自程序模拟压力测试。对应记录仍把第二次真机复测列为待办。

## Verba 的同片对照

- Android SHIELD 0.3.10（2511）使用 SABR、1080p VP9 和 Opus，观察到播放时钟连续通过 64 秒，达到 95.133 秒。遥控器跳至 3:18 后推进到 3:26.213。记录不能证明这次请求使用了哪一种验证信息。
- Apple TV 0.3.5 诊断 Build 12 读取到 13 章，使用 SABR、1080p AVC 和 AAC。第 8 次请求目标为 64.681 秒，收到明确要求验证的状态 3，播放停在 64.541 秒。跳至 3:18 时目标分片从 197.413 秒开始，同样收到状态 3。原位置能继续播放，目标章节仍未通过。两端编码和会话存在差异。
- 这个响应没有交付目标媒体。上面的缺片案例可作为独立回归用例，无法证明它就是此次断播原因。当前片源当次也没有兼容的直接双轨、合并文件或 HLS 可选。仅增加缓存、等待重试、调整跳转按钮均无法补出缺少的数据。

## 后续原生验收

1. 在服务正常提供数据时，核对音视频两条连续缓存范围。模拟两轨长度不齐、跨片并发、重叠请求、远距离跳转及返回。核对旧请求不能提交新位置。分别记录等待、暂时缺片、明确要求验证三类结果。
2. 对原视频仅在相关播放逻辑有实质变化后，再做前台、静音、登录状态下的真机验证。连续播放跨过 64.681 秒并超过 90 秒，跳到 3:18 后继续至少 5 秒，快进和回退均要核实实际音画推进。保住原位置单独计入故障隔离。
3. 继续保留 30 分钟真机稳定性门槛。Apple TV、iPhone 和 iPad 各自出结果。未复测前维持未通过，不能以开源项目的报告、模拟数据或编译结果替代。

本次社区核查只读公开资料和源码，没有运行第三方项目、请求测试视频或操作设备。上文真机数字来自此前已完成的同片对照。
