// LaunchArguments.swift

import Foundation

struct LaunchArguments {
    enum Runtime: String {
        case velocityUI = "velocityui"
        case swiftUILazyVStack = "swiftui-lazyvstack"
        case swiftUIList = "swiftui-list"
        case uiCollectionView = "uicollectionview"
        case texture = "texture"
    }

    enum ImageMode: String {
        case idiomatic
        case raw
    }

    /// `light`: one photo per row (the original feed). `post`: a social-feed post with avatar,
    /// rich text, a 0-4 photo grid and an actions row, identical in every runtime.
    enum CellKind: String {
        case light, post
        /// The post cell plus a photo/video shelf, rich text and reaction chips.
        case heavy
    }

    enum VelocityProfile: String {
        case slow, medium, max
    }

    enum Scenario: String {
        case cold, warm
        case slowScrollFirstThreeItems = "slow-scroll-first-three-items"
        /// Physics-limited regime: prefetch cannot keep up at ScrollDriver.maxFling velocity.
        /// grayToImageTransitionCount must be 0 (decode-guaranteed placeholders always paint
        /// something image-shaped); thumbnailToImageTransitionCount documents how often the
        /// physics fallback engaged. See VelocityUI-1su.3.
        case maxFlingNoGray = "max-fling-no-gray"
        /// The Phase 1 contract scenario (VelocityUI-ah8.4): warm-up pass over a
        /// range bounded to fit inside the image cache, return to top, wait for
        /// footprint quiesce, then measure the SAME range a second time — a
        /// cache-hit replay where no decode is expected. This is what Q5 gates on.
        case replay
        /// A UI test scrolls with real touches; the app only captures until the test taps
        /// `ExternalCaptureControl`'s stop button, then writes the report to Documents.
        case external
        /// >2,000-item mixed transcript scrolled to the bottom and back, counting every cache
        /// transition (VelocityUI-fc9e.4). `--items` overrides the item count (default 2400);
        /// `--duration` is the backstop for the reverse pass.
        case cacheHorizon = "cache-horizon"
    }

    var runtime: Runtime?
    var cellKind: CellKind
    var imageMode: ImageMode
    var velocityProfile: VelocityProfile
    var scenario: Scenario
    var itemCount: Int
    /// Seconds the measurement pass runs before auto-terminating. Defaults to 30 s.
    var measurementDuration: TimeInterval
    /// Items to prefetch ahead of visible cells. UICollectionView prefetch only; default matches VelocityUI's working range for fairness.
    var prefetchWindow: Int
    /// When true (`--live`) and a `--runtime` is set, the app opens that runtime
    /// directly in interactive live-HUD mode — no BenchmarkOrchestrator, no measured
    /// pass, no self-terminate. Lets you jump straight into one runtime's LiveMetricsHUD
    /// for hand-scroll profiling. Ignored in the headless matrix (which never passes it).
    var liveHUD: Bool
    /// Extra scroll speed multiplier applied on top of real finger movement
    /// (`--touch-speed <N>`, e.g. 3 for 3x). 1 (the default) means no amplification.
    /// Only the direct-drag portion is affected — momentum after the finger lifts
    /// still decelerates at native release velocity. See TouchSpeedMultiplier /
    /// VelocityUI-hbe item 5. Works in both `--live` and the plain manual/picker
    /// flow, since both attach a LiveMetricsController.
    var touchSpeedMultiplier: Double
    /// `--inject-stall-ms N`: calibration stall, see `BenchmarkHarness.injectedStallMilliseconds`.
    var injectedStallMilliseconds = 0
    init() {
        let args = ProcessInfo.processInfo.arguments
        runtime = Self.value(for: "--runtime", in: args).flatMap(Runtime.init)
        cellKind = Self.value(for: "--cell", in: args).flatMap(CellKind.init) ?? .light
        imageMode = Self.value(for: "--image-mode", in: args).flatMap(ImageMode.init) ?? .idiomatic
        velocityProfile = Self.value(for: "--velocity-profile", in: args).flatMap(VelocityProfile.init) ?? .medium
        scenario = Self.value(for: "--scenario", in: args).flatMap(Scenario.init) ?? .warm
        itemCount = Self.value(for: "--items", in: args).flatMap(Int.init) ?? 100
        measurementDuration = Self.value(for: "--duration", in: args).flatMap(TimeInterval.init) ?? 30
        prefetchWindow = Self.value(for: "--prefetch-window", in: args).flatMap(Int.init) ?? 10
        liveHUD = args.contains("--live")
        touchSpeedMultiplier = Self.value(for: "--touch-speed", in: args).flatMap(Double.init) ?? 1.0
        injectedStallMilliseconds = Self.value(for: "--inject-stall-ms", in: args).flatMap(Int.init) ?? 0
    }

    /// Explicit-value init for unit tests — does not read from ProcessInfo.
    init(
        scenario: Scenario,
        velocityProfile: VelocityProfile = .medium,
        runtime: Runtime? = nil,
        cellKind: CellKind = .light,
        imageMode: ImageMode = .idiomatic,
        itemCount: Int = 300,
        measurementDuration: TimeInterval = 30,
        prefetchWindow: Int = 10,
        liveHUD: Bool = false,
        touchSpeedMultiplier: Double = 1.0
    ) {
        self.scenario = scenario
        self.velocityProfile = velocityProfile
        self.runtime = runtime
        self.cellKind = cellKind
        self.imageMode = imageMode
        self.itemCount = itemCount
        self.measurementDuration = measurementDuration
        self.prefetchWindow = prefetchWindow
        self.liveHUD = liveHUD
        self.touchSpeedMultiplier = touchSpeedMultiplier
    }

    private static func value(for flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), args.indices.contains(idx + 1) else { return nil }
        return args[idx + 1]
    }
}
