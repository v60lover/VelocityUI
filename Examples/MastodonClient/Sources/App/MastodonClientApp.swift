// MastodonClientApp.swift

import SwiftUI

@main
struct MastodonClientApp: App {
    /// Unit tests run inside this app; they must not start network loads.
    private let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if isTestHost {
                Color.clear
            } else {
                HomeScreen()
            }
        }
    }
}
