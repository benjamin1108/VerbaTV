import SwiftUI

/// Keep credentials local to this edit session until a model is selected and Save succeeds.
@MainActor
final class StudioSession: ObservableObject {
    enum Prompt: Equatable {
        #if os(tvOS)
        case phone
        #endif
        case key, invalidKey, working, choose(StudioField), clear, reset, discard, failed(String), saveFailed(String)
    }
    @Published var draft: Profile
    @Published var key = ""
    @Published var prompt: Prompt?
    @Published var stylePage = false
    @Published var preview = false
    @Published private(set) var choices: [String] = []
    private(set) var catalog = [ModelInfo]()
    private(set) var selectedModel = false
    var currentModel: String { candidate?.model ?? draft.model }
    @Published private(set) var selected = 0
    private var pending: Task<Void, Never>?
    private var candidate: Profile?
    private let original: Profile
    private let model: VerbaModel
    private let close: () -> Void
    init(model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        original = model.profile
        draft = model.profile
    }

    func edit(_ field: StudioField) {
        selectedModel = false
        switch field {
        case .key:
            key = ""
            #if os(tvOS)
            prompt = .phone
            #else
            prompt = .key
            #endif
        case .model:
            #if os(tvOS) && DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--tv-model-samples"), draft.key.isEmpty {
                candidate = draft
                let models = (1...15).map { index in
                    ModelInfo(provider: draft.provider, id: "qwen-demo-\(index)",
                              row: ["capabilities": ["TG"], "features": index == 15 ? ["structured-outputs"] : []])
                }
                presentModels(models, candidate: draft)
                return
            }
            #endif
            if draft.key.isEmpty { edit(.key) }
            else { fetch(draft) }
        default:
            choices = field.choices
            selected = field.index(draft)
            prompt = .choose(field)
        }
    }

    func submitKey() {
        var profile = draft
        profile.key = key
        if draft.key != profile.key { profile.model = "" }
        guard ModelDirectory.validKey(profile.key) else {
            prompt = .invalidKey
            return
        }
        fetch(profile)
    }

    func refresh() {
        fetch(candidate ?? draft)
    }

    private func fetch(_ profile: Profile) {
        pending?.cancel()
        candidate = profile
        prompt = .working
        pending = Task { [weak self, model] in
            do {
                let models = try await model.catalog(profile)
                guard let self, !Task.isCancelled else { return }
                guard profile.owner == model.profile.owner else { self.close(); return }
                self.presentModels(models, candidate: profile)
            } catch {
                guard !Task.isCancelled else { return }
                self?.prompt = .failed(error.localizedDescription)
            }
        }
    }

    #if os(tvOS)
    func received(_ value: String, entries: [ModelDirectory.Entry], original: Profile) {
        guard prompt == .phone, original.owner == model.profile.owner,
              original == draft, ModelDirectory.validKey(value) else { return }
        var next = original
        next.key = value
        if next.key != original.key { next.model = "" }
        candidate = next
        prompt = .working
        pending = Task { [weak self] in
            let items = await ModelInfo.build(entries, for: original.provider)
            guard let self, !Task.isCancelled else { return }
            self.presentModels(items, candidate: next)
        }
    }
    #endif

    private func presentModels(_ models: [ModelInfo], candidate: Profile) {
        guard candidate.owner == model.profile.owner, candidate.provider == draft.provider else { abandon(); return }
        guard !models.isEmpty else { prompt = .failed("没有可用于翻译的模型。"); return }
        catalog = models
        key = ""
        prompt = .choose(.model)
    }

    func selectModel(_ id: String) {
        guard var next = candidate, next.owner == model.profile.owner, next.owner == draft.owner,
              next.provider == draft.provider, ModelDirectory.valid(id, next.provider),
              catalog.contains(where: { $0.id == id }) || ModelInfo.custom(id, provider: next.provider)
        else { cancel(); return }
        next.model = id
        selectedModel = true
        draft = next
        cancel()
    }

    func select(_ index: Int, field: StudioField) {
        guard field != .model, choices.indices.contains(index) else { return }
        field.choose(index, in: &draft)
        cancel()
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        candidate = nil
        catalog = []
        key = ""
        prompt = nil
    }

    func back() {
        if preview { preview = false }
        else if prompt != nil { cancel() }
        else if draft != original { prompt = .discard }
        else { close() }
    }
    func abandon() { cancel(); close() }
    func clearKey() { draft.key = ""; cancel() }
    func resetStyle() { draft.style = CaptionStyle(); cancel() }

    func save() {
        do {
            guard draft.owner == model.profile.owner else { abandon(); return }
            try model.save(draft)
            cancel()
            close()
        } catch {
            prompt = .saveFailed(error.localizedDescription)
        }
    }
}

extension VerbaModel {
    @MainActor
    func catalog(_ p: Profile) async throws -> [ModelInfo] {
        guard p.owner == profile.owner else { throw CancellationError() }
        let records = try await ModelDirectory.catalog(p)
        try Task.checkCancellation()
        let result = await ModelInfo.build(records, for: p.provider)
        guard p.owner == profile.owner else { throw CancellationError() }
        return result
    }
}
