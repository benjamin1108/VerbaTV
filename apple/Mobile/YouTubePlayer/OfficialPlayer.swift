import SwiftUI
import WebKit

/// A separate official player for videos requiring YouTube to handle playback.
struct OfficialPlayer: UIViewRepresentable {
    let playback: Playback

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var playback: Playback?
        var issued: UUID?
        init(_ playback: Playback) { self.playback = playback }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let event = message.body as? JSON,
                  let playback, playback.official else { return }
            if let code = event["error"] as? Int {
                playback.error = "YouTube 无法在应用内播放此视频（\(code)）。请在 YouTube 中打开。"
                return
            }
            guard let time = event["time"] as? Double, let length = event["length"] as? Double,
                  let state = event["state"] as? Int else { return }
            playback.officialTime(time, length: length, state: state)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as? URLError)?.code != .cancelled else { return }
            playback?.error = "无法连接 YouTube 播放器，请检查网络。"
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            playback?.error = "YouTube 播放器已停止，请重试。"
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame != false,
               let url = action.request.url, url.scheme == "https" {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(playback) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: "verba")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        let origin = "https://" + (Bundle.main.bundleIdentifier ?? "dev.luma.verba.mobile").lowercased()
        let id = playback.clip.id
        guard id.matchesPattern("^[A-Za-z0-9_-]{11}$") else { return view }
        let start = Int(max(0, min(100_000_000, playback.officialStart ?? playback.position)))
        let muted = playback.av.isMuted
        let html = """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body,#player{width:100%;height:100%;margin:0;border:0;background:#000;overflow:hidden}</style>
        </head><body><div id="player"></div>
        <script>
        const send = event => window.webkit.messageHandlers.verba.postMessage(event);
        let initialized = false;
        function onYouTubeIframeAPIReady() {
          const player = new YT.Player('player', {
            width:'100%',height:'100%',videoId:'\(id)',
            playerVars:{playsinline:1,controls:1,autoplay:\(muted ? 0 : 1),start:\(start),origin:'\(origin)'},
            events:{
              onReady: () => {
                initialized = true;
                if (\(muted ? "true" : "false")) { player.mute(); player.playVideo(); }
                window.verbaSeek = seconds => { player.seekTo(seconds, true); return true; };
                setInterval(() => send({state:player.getPlayerState(),time:player.getCurrentTime() || 0,
                  length:player.getDuration() || 0}), 150);
              },
              onError: e => { initialized = true; send({error:e.data}); }
            }
          });
        }
        setTimeout(() => { if (!initialized) send({error:408}); }, 20000);
        </script><script src="https://www.youtube.com/iframe_api"></script></body></html>
        """
        view.loadHTMLString(html, baseURL: URL(string: origin))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        guard let request = playback.officialJump, request.id != coordinator.issued else { return }
        coordinator.issued = request.id
        view.callAsyncJavaScript("return window.verbaSeek(seconds)", arguments: ["seconds": request.target],
                                 in: nil, in: .page) { [weak coordinator] result in
            let sent = (try? result.get() as? Bool) == true
            coordinator?.playback?.issuedOfficialSeek(request.id, sent: sent)
        }
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.playback = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "verba")
        view.navigationDelegate = nil
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }
}
