#if VERBA_PLAYER_QA
import Foundation
import UIKit
import AVFoundation

/// Compiled only for a developer's opt-in hardware review, never the shipped target.
extension VerbaModel {
    func reviewPlayerIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--verba-player-qa") else { return }
        let output = URL.cachesDirectory.appendingPathComponent("verba-player-check.json")
        let symbols = ProcessInfo.processInfo.arguments.filter { $0.hasPrefix("sf=") }
            .map { String($0.dropFirst(3)) }
        var report: JSON = [
            "symbolCount": symbols.count, "unavailable": symbols.filter { !Self.hasInk($0) },
            "identified": profile.owner != "guest",
        ]
        func save() { try? report.data().write(to: output, options: .atomic) }
        save()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.player == nil else { return }
            // Avoid a translation bill, history entry or modifying the saved profile.
            let original = self.profile
            self.profile.mode = .off
            self.playPrivate(Clip(id: "jNQXAC9IVRw", title: "Me at the zoo", channel: "jawed"))
            self.profile = original
            guard let playback = self.player else { return }
            playback.av.isMuted = true
            var selected = false
            for _ in 0..<300 {
                try? await Task.sleep(for: .milliseconds(100))
                guard self.player === playback else { return }
                if playback.error != nil { report["failure"] = "media"; save(); return }
                if !selected, let track = playback.tracks.first(where: {
                    $0.localizedCaseInsensitiveContains("english") || $0.contains("英语") || $0.contains("英文")
                }) ?? playback.tracks.first {
                    selected = true
                    playback.selectTrack(track)
                }
                guard playback.firstFrame, playback.position >= 2.5, playback.playing else { continue }
                if playback.source.isEmpty && playback.position < 6 { continue }
                playback.toggle()
                try? await Task.sleep(for: .milliseconds(950))
                report["firstFrame"] = playback.firstFrame
                report["paused"] = !playback.playing
                report["caption"] = !playback.source.isEmpty
                report["time"] = playback.position.isFinite ? playback.position : -1
                report["foreground"] = UIApplication.shared.applicationState == .active
                save()
                return
            }
            report["failure"] = "timeout"
            save()
        }
    }

    private static func hasInk(_ name: String) -> Bool {
        let config = UIImage.SymbolConfiguration(pointSize: 36, weight: .medium)
        guard let symbol = UIImage(systemName: name, withConfiguration: config),
              symbol.size.width > 0, symbol.size.height > 0 else { return false }
        let style = UIGraphicsImageRendererFormat()
        style.scale = 1
        style.opaque = false
        let mark = UIGraphicsImageRenderer(size: symbol.size, format: style).image { _ in
            symbol.withTintColor(.white, renderingMode: .alwaysOriginal).draw(at: .zero)
        }
        guard let image = mark.cgImage, let provider = image.dataProvider, let bytes = provider.data else { return false }
        return (bytes as Data).filter { $0 > 100 }.count > 20
    }
}
#endif
