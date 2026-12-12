// AppDelegate.swift

import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// Built at launch, installed into a window by `SceneDelegate` (iOS 27 requires UIScene lifecycle).
    private(set) var rootViewController: UIViewController?

    private var dataset: [BenchmarkItem] = []
    private let harness = BenchmarkHarness()
    private var externalControl: ExternalCaptureControl?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let args = LaunchArguments()
        // All runtimes share this app's disk caches (Nuke's, URLCache's). Without a wipe, each
        // measured run would start with photos an earlier run, maybe another runtime, downloaded.
        if args.scenario == .external { ColdStart.wipeCaches() }
        dataset = BenchmarkDataset.generate(count: args.itemCount)

        let imageSource: any ImageSource
        switch args.imageMode {
        case .idiomatic:
            imageSource = IdiomaticImageSource()
        case .raw:
            imageSource = RawImageSource()
        }

        let rootVC: UIViewController
        if args.scenario == .cacheHorizon {
            let vc = CacheHorizonViewController(
                itemCount: args.itemCount >= 2_000 ? args.itemCount : CacheHorizonDataset.defaultItemCount,
                backstop: args.measurementDuration
            )
            vc.onComplete = { report in
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
                    print("<<<CACHE_HORIZON_REPORT_BEGIN>>>")
                    print(json)
                    print("<<<CACHE_HORIZON_REPORT_END>>>")
                }
                exit(0)
            }
            rootVC = vc
        } else if let runtime = args.runtime, args.liveHUD {
            // Interactive live-HUD mode: open this runtime directly with no orchestrator,
            // so its LiveMetricsHUD attaches for hand-scroll profiling (no measured pass).
            harness.runtimeLabel = runtime.rawValue
            rootVC = makeRuntimeVC(runtime: runtime, cell: args.cellKind, imageSource: imageSource)
        } else if let runtime = args.runtime {
            harness.runtimeLabel = runtime.rawValue
            let orchestrator = BenchmarkOrchestrator(args: args, harness: harness)
            if args.scenario == .external {
                harness.requestsFullFrameRate = false
                harness.injectedStallMilliseconds = args.injectedStallMilliseconds
                rootVC = makeRuntimeVC(runtime: runtime, cell: args.cellKind, imageSource: imageSource, orchestrator: orchestrator)
                externalControl = ExternalCaptureControl(orchestrator: orchestrator)
                rootViewController = UINavigationController(rootViewController: rootVC)
                return true
            }
            orchestrator.onComplete = { report in
                // Delimiters let the orchestrator extract the JSON from a console stream
                // that also contains UIKit chatter, harness warnings, and MetricKit noise.
                if let data = try? JSONEncoder().encode(report),
                   let json = String(data: data, encoding: .utf8) {
                    print("<<<BENCHMARK_REPORT_BEGIN>>>")
                    print(json)
                    print("<<<BENCHMARK_REPORT_END>>>")
                }
                exit(0)
            }
            orchestrator.onAbort = { message in
                FileHandle.standardError.write(Data("BenchmarkOrchestrator abort: \(message)\n".utf8))
                exit(1)
            }
            rootVC = makeRuntimeVC(runtime: runtime, cell: args.cellKind, imageSource: imageSource, orchestrator: orchestrator)
        } else {
            rootVC = RuntimePickerViewController(items: dataset, imageSource: imageSource, harness: harness)
        }

        rootViewController = UINavigationController(rootViewController: rootVC)
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    private func makeRuntimeVC(
        runtime: LaunchArguments.Runtime,
        cell: LaunchArguments.CellKind,
        imageSource: any ImageSource,
        orchestrator: BenchmarkOrchestrator? = nil
    ) -> UIViewController {
        let items = dataset
        if cell != .light {
            return PostFeedFactory.make(
                runtime: runtime, posts: PostDataset.generate(count: items.count, heavy: cell == .heavy),
                imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        }
        switch runtime {
        case .velocityUI:        return VelocityUIRuntimeViewController(items: items, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .swiftUILazyVStack: return SwiftUILazyVStackRuntimeViewController(items: items, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .swiftUIList:       return SwiftUIListRuntimeViewController(items: items, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .uiCollectionView:  return UICollectionViewRuntimeViewController(items: items, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        case .texture:           return TextureRuntimeViewController(items: items, imageSource: imageSource, harness: harness, orchestrator: orchestrator)
        }
    }
}
