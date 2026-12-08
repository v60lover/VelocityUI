// VideoController+Interaction.swift

#if canImport(UIKit)
extension VideoController {
    /// A shelf drag started. While any drag is active no new playback starts; players that are
    /// already playing keep playing.
    func interactionDidBegin() { interactionCount += 1 }

    /// A shelf drag (and its deceleration) ended. Calls must pair with `interactionDidBegin`.
    func interactionDidEnd() {
        guard interactionCount > 0 else { return }
        interactionCount -= 1
        if interactionCount == 0 { setNeedsCommit() }
    }

    var isInteractionActive: Bool { interactionCount > 0 }
}
#endif
