import Foundation

/// Keep a short-lived, in-memory parent page while a channel or playlist is
/// open. A snapshot never contains artwork bytes, user tokens or a player.
struct BrowseSnapshot {
    private let owner: String
    private let epoch: UUID
    private let created: Date
    private let language, region, page, query: String
    private let communityTitles: Bool
    private let blocked: Set<String>
    private let params, notice: String?
    private let shelves: [Shelf]
    private let pager: ShelfPager

    @MainActor init?(_ model: VerbaModel, now: Date = Date()) {
        guard !model.isLoading, !model.sections.isEmpty,
              !["", "history", "watchLater"].contains(model.page) else { return nil }
        owner = model.profile.owner
        epoch = model.browseEpoch
        created = now
        language = model.prefs.language
        region = model.prefs.region
        communityTitles = model.prefs.deArrow
        blocked = model.blockedChannels
        page = model.page
        query = model.query
        params = model.searchParams
        notice = model.feedNotice
        shelves = model.sections
        pager = model.pager
    }

    @MainActor func restore(to model: VerbaModel, now: Date = Date()) -> Bool {
        guard model.profile.owner == owner, epoch == model.browseEpoch,
              now.timeIntervalSince(created) < 900,
              model.prefs.language == language, model.prefs.region == region,
              model.prefs.deArrow == communityTitles, model.blockedChannels == blocked else { return false }
        // Invalidate both a late child response and its in-flight continuations.
        model.clearPage()
        model.page = page
        model.query = query
        model.searchParams = params
        model.pager = pager
        model.feedNotice = notice
        model.sections = shelves
        model.updateLocalRows()
        return true
    }
}
