// PostFeedFactory.swift

import UIKit

/// Builds the `--cell post` screen for a runtime. Shared by the headless launch path and the picker.
@MainActor
enum PostFeedFactory {
    static func make(
        runtime: LaunchArguments.Runtime,
        posts: [PostItem],
        imageSource: any ImageSource,
        harness: BenchmarkHarness,
        orchestrator: BenchmarkOrchestrator? = nil
    ) -> UIViewController {
        switch runtime {
        case .velocityUI:
            VelocityUIPostFeedViewController(posts: posts, harness: harness, orchestrator: orchestrator)
        case .swiftUILazyVStack:
            SwiftUIPostFeedViewController(container: .lazyVStack, posts: posts, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .swiftUIList:
            SwiftUIPostFeedViewController(container: .list, posts: posts, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .uiCollectionView:
            UICollectionViewPostFeedViewController(posts: posts, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .texture:
            TexturePostFeedViewController(posts: posts, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        }
    }
}
