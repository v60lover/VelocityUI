// TestWindow.swift

#if canImport(UIKit)
import UIKit

/// A visible window attached to the host app's scene. Under the UIScene life cycle a
/// `UIWindow(frame:)` has no scene and never reaches the render server, so Core Animation
/// records no animations for its layers.
@MainActor
func makeSceneWindow(frame: CGRect) -> UIWindow {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
    window.frame = frame
    window.isHidden = false
    return window
}
#endif
