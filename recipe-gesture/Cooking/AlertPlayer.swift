import AudioToolbox
import AVFoundation
import os

/// Plays the bundled timer chime. Uses the `.playback` audio category so a kitchen
/// timer is audible even with the ring/silent switch on silent. Other audio (music,
/// podcasts) is ducked while the chime plays and restored afterwards.
final class AlertPlayer: NSObject, AVAudioPlayerDelegate {
    private nonisolated static let logger = Logger(subsystem: "aut.recipe-gesture", category: "AlertPlayer")
    private static let chimeResource = "timer-chime"
    /// The chime plays this many extra times (3 in total).
    private static let repeatCount = 2
    /// Fallback if the bundled chime cannot be played.
    private static let fallbackSystemSound: SystemSoundID = 1005

    private var player: AVAudioPlayer?

    func playTimerFinished() {
        do {
            let player = try loadPlayer()
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.duckOthers])
            try session.setActive(true)
            player.currentTime = 0
            player.numberOfLoops = Self.repeatCount
            player.play()
        } catch {
            Self.logger.error("Timer chime failed, using system sound: \(error.localizedDescription, privacy: .public)")
            AudioServicesPlayAlertSound(Self.fallbackSystemSound)
        }
    }

    // MARK: - AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Self.logger.error("Could not deactivate audio session after chime: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Private

    private func loadPlayer() throws -> AVAudioPlayer {
        if let player { return player }
        guard let url = Bundle.main.url(forResource: Self.chimeResource, withExtension: "wav") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "\(Self.chimeResource).wav is missing from the bundle"])
        }
        let player = try AVAudioPlayer(contentsOf: url)
        player.delegate = self
        player.prepareToPlay()
        self.player = player
        return player
    }
}
