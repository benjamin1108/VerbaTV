# Android 点播续填对照

## 与 SmartTube 的差异

比较基准为 [SmartTube 33.07](https://github.com/yuliskov/SmartTube/tree/553d5f053291603811229c2e489c2fd365f3900b)
和 Verba TV 的 [0.3.6](https://github.com/benjamin1108/VerbaTV/tree/v0.3.6)。
使用 Git 对象比较，未使用本地 SmartTube 工作副本的未提交改动。

- [ExoPlayerInitializer](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/common/src/main/java/com/liskovsoft/smartyoutubetv2/common/exoplayer/other/ExoPlayerInitializer.java#L113-L150)
  的普通档低高水位均为 30 秒，启动 2.5 秒，重新缓冲 5 秒。Verba 将启动门槛降到了
  1.25 秒，给检测到总 RAM 不超过 4 GiB 的普通档加了 8/16 秒和 32 MiB 字节目标。
  因此原版与 Verba 在同一设备上可能等到完全不同的时间点才重新请求。
- [ExoMediaSourceFactory](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/common/src/main/java/com/liskovsoft/smartyoutubetv2/common/exoplayer/ExoMediaSourceFactory.java#L65-L74)
  在 Verba 多了字幕数据源。媒体的 4 秒 SABR 读取超时、每次加载参数 1 和该工厂的
  带宽监听器关闭设置均未变。读取超时不能代表一批请求的总时限。参数 1 也不能说明
  SABR 只回一段，按索引合并的那段逻辑在 SABR 源里已注释。
- [DefaultSabrChunkSource](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/DefaultSabrChunkSource.java#L1437-L1505)
  在两个基线中相同。点播用上一段时长预估下一段，缺省 5 秒。跳转会重置分段状态。
  该源调用轨道选择器，保留针对错误的退避、会话刷新与可用替代轨道的黑名单处理。
  见同文件 471、878–980、1067 行。直播预取和追赶直播边缘有独立逻辑。
- [ChunkSampleStream](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/source/chunk/ChunkSampleStream.java#L245-L261)
  的队列末端取已完成请求的预估终点和样本尾部的较大者，下一次调度也使用请求终点。
  [CompositeSequenceableLoader](https://github.com/yuliskov/SmartTube/blob/553d5f053291603811229c2e489c2fd365f3900b/exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/source/CompositeSequenceableLoader.java#L30-L84)
  取各有效轨道最小值，先拉落后轨道。两个类、DefaultLoadControl、TimedLoadControl、
  AdaptiveTrackSelection 和 DefaultBandwidthMeter 的基线 Git 内容相同。Verba 的
  TrackSelectorManager 另有 SHIELD 视频格式过滤。本次保留它。播放器中有带宽估计代码
  不等于实测时启用了自动码率切换，日志还要看选择原因、编码和码率的变化。

## 其他实现与本次选择

以下是设计对照，没有引入其他播放器、网络实现或复制其源码。

| 参考实现 | 对本次修复的意义 | 边界和反例 |
|---|---|---|
| [Media3 1.5.1 DefaultLoadControl](https://github.com/androidx/media/blob/76088cd6af7f263aba238b7a48d64bd4f060cb8b/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/DefaultLoadControl.java#L383-L406) | 仍由低水位触发、高水位停止并考虑字节目标。14 秒为中间对照。最终版按逐轨实测在高水位前 0.1–1 秒续填。 | 维持 16 秒高水位及 32 MiB 目标。原版 30 秒直接套到旧电视上会改变内存风险。目标是触发条件，单批在途数据可越过目标。 |
| [Media3 AdaptiveTrackSelection](https://github.com/androidx/media/blob/76088cd6af7f263aba238b7a48d64bd4f060cb8b/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/trackselection/AdaptiveTrackSelection.java#L690-L700) 与 [hls.js 1.5.18 AbrController](https://github.com/video-dev/hls.js/blob/3a509a32821a94b31ca01e6253da70d1c8927ded/src/controller/abr-controller.ts#L278-L330) | 比较耗尽时间和下载时间，包括首字节等待。用每批耗时、净媒体增量和两轨最短时长检查余量。 | 5 秒分片连续三批各用 7.15 秒，第三批抵达前需要至少 11.45 秒，另留调度余量。单轨或用户固定画质时不能假定有更低码率可选。本次未新增强制降清晰度、取消或重试。持续吞吐低于消耗会耗尽任何有限缓存。 |
| [Shaka Player 4.12.6 StreamingEngine](https://github.com/shaka-project/shaka-player/blob/6b445313f3aabe15945fb98c2a9f683625d5a23e/lib/media/streaming_engine.js#L1405-L1459) 与 [BufferingObserver](https://github.com/shaka-project/shaka-player/blob/6b445313f3aabe15945fb98c2a9f683625d5a23e/lib/media/buffering_observer.js#L62-L77) | 分开看已缓存时长、调度进度和恢复门槛。SABR 点播以已入队的音视频样本判断水位。在途请求保留调度位置，让另一轨也可并发。 | 如果直接把忙碌轨道的旧队尾当作唯一调度位置，就可能一直选中同一个忙碌轨道。保留传输层原有索引、跳转重试、尾段和直播逻辑。 |

## 如何核验

[固定验收条件](android-buffer-acceptance.md) 和 [重放步骤](../smarttubetv/verba-tests/buffer/README.md)。
VerbaFlow 仅在进程启动前打开调试标记时采集。时间均来自设备单调时钟。首字节为
DataSource.open 到第一次读到有效字节，包含应用栈延迟。吞吐按完整加载耗时计算。
已入队可读区间每秒采样，按未读样本 PTS 前推，遇到超过 500 毫秒的断点停下，
再取两轨更短者。同步允许采样点落后播放时钟至多 1.25 秒。已交给解码器的帧不在
未读队列中。这个数值是保守的样本估计，不能单独证明画面是否停住。结合播放位置、
状态切换、加载错误和帧输出判断。首个跳转响应没有旧队尾，排除它的增量和偏差统计。

## 跨境链路上的调度

在 0.3.6 中，当加载开关因达到 16 秒而关闭后，15、12、9 秒这些值都不会
使它重新打开。14 秒对照版缩短了等待，仍无法区分稳定和长尾请求。

最终候选使用每个播放器自己的 `VodRefill`。它按每轨最近八批的最长耗时和
最低有效下载速率相对所选码率的比值估计风险。计算下载速率时包含首字节
等待。任一轨慢、发生重试或缺少网络样本时，最短等待余量为 100 毫秒。
稳定且吞吐充足时，余量最多为 1 秒。这里的余量是低于上限多少媒体时间后
允许继续加载，实际请求还受在途批次、服务端策略、播放倍速和内存限制。
切换视频和发起跳转时清空窗口，忽略开始于重置之前的回调。已选低档、
普通大内存设备的 30/30 秒、手动高档和直播沿用原有水位。

每次完成请求时同时检查应用堆剩余量，预留 16 MiB 或最大堆的八分之一，
取较大者。以两条轨道各自的近期最大批次之和预留下一批空间。如果堆余量
或分配器的剩余额度不够，撤销提前加载，由原有逻辑处理必要续填。
SABR 和 DASH 的有限点播使用两轨中较短的连续样本队尾。时间戳扫描按样本
增量推进，发生回退或丢弃时重新定位。其他轨道仍走原调度。
