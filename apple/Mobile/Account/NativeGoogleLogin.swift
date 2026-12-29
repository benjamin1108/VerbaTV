import AuthenticationServices
import UIKit

/// Present Google's consent page outside the app's web views, anchored to the active scene.
@MainActor
final class NativeGoogleLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = NativeGoogleLogin()
    private var pending: CheckedContinuation<URL, Error>?
    private var session: ASWebAuthenticationSession?
    private var anchor: UIWindow?
    private var generation: UUID?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // The window is retained for the entire presentation.
        anchor!
    }

    func start(clientID: String) async throws -> [String: String] {
        try Task.checkCancellation()
        let request = NativeAuthorization(clientID: clientID)
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow else {
            throw VerbaError("请回到应用前台后重试。")
        }
        if let previous = generation { cancel(previous) }
        let id = UUID()
        generation = id
        anchor = window
        let url: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                let browser = ASWebAuthenticationSession(url: request.url, callbackURLScheme: request.scheme) {
                    [weak self] callback, _ in
                    Task { @MainActor in self?.finish(id, callback: callback) }
                }
                browser.presentationContextProvider = self
                session = browser
                if !browser.start() { finish(id, callback: nil) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
        try Task.checkCancellation()
        return try request.exchange(url)
    }

    private func cancel(_ id: UUID) {
        guard id == generation else { return }
        session?.cancel()
        finish(id, callback: nil)
    }

    private func finish(_ id: UUID, callback: URL?) {
        guard id == generation, let pending else { return }
        generation = nil
        self.pending = nil
        session = nil
        anchor = nil
        if let callback { pending.resume(returning: callback) }
        else { pending.resume(throwing: VerbaError("已取消 Google 登录。")) }
    }
}
