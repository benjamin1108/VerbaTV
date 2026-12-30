import Foundation

/// Optional community titles must never hold back the feed. Batch only the
/// cards that have appeared and invalidate the work with the current route.
@MainActor
final class VisibleTitles {
    typealias Fetch = (Feed) async -> Feed
    private let fetch: Fetch
    private var pending = [Clip]()
    private var requested = Set<String>()
    private var replacements = [String: String]()
    private var work: Task<Void, Never>?
    private var generation = UUID()

    init(fetch: @escaping Fetch = DeArrow.apply) { self.fetch = fetch }

    func reset() {
        generation = UUID()
        work?.cancel()
        work = nil
        pending.removeAll()
        requested.removeAll()
        replacements.removeAll()
    }

    func request(_ clip: Clip, model: VerbaModel) {
        guard model.prefs.deArrow, clip.hasVideoID, clip.originalTitle == nil else { return }
        if let title = replacements[clip.id] {
            apply([clip.id: title], to: model)
            return
        }
        guard requested.insert(clip.id).inserted else { return }
        pending.append(clip)
        guard work == nil else { return }
        let id = generation
        let owner = model.profile.owner
        work = Task { [weak self, weak model] in
            guard let self else { return }
            defer { if generation == id { work = nil } }
            while generation == id, !pending.isEmpty, !Task.isCancelled {
                let batch = Array(pending.prefix(4))
                pending.removeFirst(batch.count)
                let output = await fetch(Feed(shelves: [Shelf(id: "visible", title: "", items: batch)]))
                guard !Task.isCancelled, generation == id, let model, model.profile.owner == owner,
                      model.prefs.deArrow else { return }
                var names = [String: String]()
                for card in output.items where card.originalTitle != nil { names[card.id] = card.title }
                if !names.isEmpty {
                    replacements.merge(names) { $1 }
                    apply(names, to: model)
                }
            }
        }
    }

    private func apply(_ names: [String: String], to model: VerbaModel) {
        func replace(_ clips: inout [Clip]) -> Bool {
            var changed = false
            for index in clips.indices {
                guard let title = names[clips[index].id], !title.isEmpty, clips[index].originalTitle == nil,
                      clips[index].title != title else { continue }
                clips[index].originalTitle = clips[index].title
                clips[index].title = title
                changed = true
            }
            return changed
        }
        var rows = model.sections
        var changed = false
        for index in rows.indices where replace(&rows[index].items) { changed = true }
        if changed { model.sections = rows }
        if let player = model.player {
            var related = player.related
            if replace(&related) { player.related = related }
        }
    }

    #if os(macOS)
    func waitForCompletion() async { await work?.value }
    #endif
}
