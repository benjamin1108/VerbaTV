#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Dedicated, disposable tvOS test installations only. The media and creator
/// requests still go through the normal player and discovery services.
extension VerbaModel {
    func configureTVReview() {
        let args = ProcessInfo.processInfo.arguments
        let empty = args.contains("--tv-empty-home")
        let delayed = args.contains("--tv-slow-home")
        guard accounts.isEmpty, empty || delayed || args.contains("--tv-review-home") else { return }
        if !empty {
            let account = Account(id: "tv-review-" + UUID().uuidString, name: "订阅样例")
            accounts = [account]
            switchAccount(account.id)
        }
        prefs.autoUpdate = false
        let film = Clip(id: "jNQXAC9IVRw", title: "Me at the zoo", channel: "jawed",
                        thumbnail: URL(string: "https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg"),
                        duration: "0:19")
        if args.contains("--tv-review-history") { history = [film] }
        let paged = args.contains("--tv-review-pages")
        let channels = (1...(paged ? 13 : 1)).map { index in
            Clip(id: "channel:UCdemo\(index)", title: "订阅频道样例", channelID: "UCdemo\(index)")
        }
        let deep = args.contains("--tv-review-deep")
        sourceOverride = HomeSources(signedIn: !empty, browse: { _, tv in
            if delayed && tv { try await Task.sleep(for: .seconds(12)) }
            if deep {
                return Feed(shelves: (1...8).map { i in
                    let item = i == 8 ? film : Clip(id: String(format: "sample%05d", i), title: "栏目样例 \(i)")
                    return Shelf(id: "sample-\(i)", title: "栏目 \(i)", items: [item])
                })
            }
            return Feed()
        }, channels: { _ in
            if deep { return Feed() }
            return Feed(shelves: [Shelf(id: "subscriptions", title: "订阅频道", items: channels)])
        }, uploads: { ids in
            if !paged || ids.contains("UCdemo13") { return UploadPage(videos: [film]) }
            return UploadPage(videos: ids.compactMap { id -> Clip? in
                guard let i = Int(id.dropFirst(6)) else { return nil }
                return Clip(id: String(format: "sample%05d", i), title: "翻页样例 \(i)", channelID: id)
            })
        }, popular: { _ in Feed() }, explore: { Feed() })
    }
}
#endif
