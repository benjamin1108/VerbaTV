#if DEBUG && targetEnvironment(simulator)
import Foundation

private actor SimulatedUploads {
    private var calls = 0
    func shouldFail(first: Bool, later: Bool) -> Bool {
        calls += 1
        return calls == 1 ? first : later
    }
}

/// UI test seams for an isolated iOS simulator. Only the feed responses are
/// supplied here. Tapping the sample video uses the regular playback pipeline.
extension VerbaModel {
    func configureReviewAccount() {
        let arguments = ProcessInfo.processInfo.arguments
        guard accounts.isEmpty, arguments.contains("--verba-review-home") else { return }
        let demo = Account(id: "simulated-home-" + UUID().uuidString, name: "订阅样例")
        accounts = [demo]
        switchAccount(demo.id)
        let channel = Clip(id: "channel:UCsample", title: "订阅频道样例", channelID: "UCsample")
        let missing = arguments.contains("--verba-review-no-creator")
        let zoo = Clip(id: "jNQXAC9IVRw", title: "Me at the zoo", channel: "jawed",
                       thumbnail: URL(string: "https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg"),
                       channelID: missing ? "" : "UCsample", duration: "0:19")
        let pages = arguments.contains("--verba-review-pages")
        let unavailable = arguments.contains("--verba-review-outage")
        let slow = arguments.contains("--verba-review-late-account")
        let refreshFailure = arguments.contains("--verba-review-refresh-failure")
        let transport = SimulatedUploads()
        sourceOverride = HomeSources(signedIn: true, browse: { _, _ in Feed() }, channels: { cursor in
            if slow {
                // Emulate an old transport that delivers even after cancellation.
                await withCheckedContinuation { reply in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 8) { reply.resume() }
                }
            }
            let channels = pages ? (1...13).map { i in
                Clip(id: "channel:UC\(i)", title: "订阅频道样例 \(i)", channelID: "UC\(i)")
            } : [channel]
            return Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: channels)])
        }, uploads: { ids in
            if await transport.shouldFail(first: unavailable, later: refreshFailure) { throw VerbaError("unavailable") }
            if !pages || ids.contains("UC13") { return UploadPage(videos: [zoo]) }
            let page = ids.contains("UC1") ? 1 : 2
            let samples = (1...12).map { index in
                Clip(id: String(format: "testing%04d", page * 100 + index),
                     title: "分组 \(page) · \(index)", channelID: ids[0])
            }
            return UploadPage(videos: samples)
        }, popular: { _ in Feed() }, explore: { Feed() })
    }
}
#endif
