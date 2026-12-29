import SwiftUI

/// The sign-in service owns authorization. Only the short-lived user-facing code is shown here.
@MainActor
final class DeviceLogin: ObservableObject {
    @Published var issue: String?
    @Published var waiting = false
    @Published var authorized = false
    private var request: Task<Void, Never>?
    let model: VerbaModel
    let close: () -> Void

    init(_ model: VerbaModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
    }

    func begin() {
        guard !waiting && !authorized else { return }
        issue = nil
        waiting = true
        request?.cancel()
        request = Task { [weak self, model] in
            let failure = await model.signIn()
            guard !Task.isCancelled, let self else { return }
            self.waiting = false
            if let message = failure {
                self.issue = message
            } else if model.profile.owner != "guest" {
                self.authorized = true
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled { self.close() }
            } else {
                self.issue = "登录未完成，请重试。"
            }
        }
    }

    func stop() {
        request?.cancel()
        request = nil
        if waiting { model.cancelLogin() }
        waiting = false
    }
    func cancel() { stop(); close() }
}
