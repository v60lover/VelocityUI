// VideoAudioPolicy.swift

#if canImport(UIKit)
import AVFoundation

/// How `VideoController` treats the shared `AVAudioSession`. Applied once, off the main thread,
/// when the first video registers; the controller never calls `setActive(false)`.
///
/// Sound-on playback is the app's job: set your own session category (for example `.playback`)
/// before unmuting a video.
public enum VideoAudioPolicy: Sendable {
    /// Never touch the audio session. Device test: muted playback then stops the user's music.
    case leaveAlone
    /// `.ambient` + `.mixWithOthers`, so muted video keeps the user's music going. This is a
    /// process-wide setting, not scoped to the feed.
    case ambientMixWithOthers
}

/// Applies a `VideoAudioPolicy`. Injected so tests never touch the real session. Called on the
/// controller's audio queue, never on main.
protocol VideoAudioSessionConfiguring: Sendable {
    func apply(_ policy: VideoAudioPolicy)
}

struct SystemAudioSessionConfigurator: VideoAudioSessionConfiguring {
    func apply(_ policy: VideoAudioPolicy) {
        switch policy {
        case .leaveAlone:
            return
        case .ambientMixWithOthers:
            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        }
    }
}
#endif
