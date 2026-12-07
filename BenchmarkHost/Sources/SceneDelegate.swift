// SceneDelegate.swift

import UIKit

/// Hosts the root view controller that `AppDelegate` builds at launch.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene,
              let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = appDelegate.rootViewController
        window.makeKeyAndVisible()
        self.window = window
    }
}
