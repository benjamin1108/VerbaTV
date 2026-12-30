import SwiftUI

/// Opt-in, single-run verification for a locally provisioned device. The
/// launching developer supplies a fresh UUID. Normal launches never write a
/// receipt. No IDs, video titles, searches, account names or tokens are saved.
enum MobileHomeReceipt {
    @MainActor static func capture(_ model: VerbaModel, browse: BrowseState, phase: ScenePhase, mounted: Bool) {
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "--verba-home-receipt"), args.indices.contains(flag + 1),
              let nonce = UUID(uuidString: args[flag + 1]), browse.route == .home,
              !model.isLoading, model.page == "home" else { return }
        let rows = browse.shelves(model)
        let fresh = rows.filter { $0.id != "recent-local" && $0.items.contains(where: \.hasVideoID) }
        let report: JSON = [
            "run": nonce.uuidString, "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            "signedIn": model.profile.owner != "guest", "sceneActive": phase == .active, "contentMounted": mounted,
            "videoRow": !fresh.isEmpty, "subscriptionUploads": fresh.contains { $0.id == "recent-uploads" },
            "watchSuggestions": fresh.contains { $0.id == "viewing-suggestions" },
            "error": model.error != nil || model.feedNotice != nil,
        ]
        let url = URL.cachesDirectory.appendingPathComponent("verba-home-check.json")
        try? report.data().write(to: url, options: .atomic)
    }
}
