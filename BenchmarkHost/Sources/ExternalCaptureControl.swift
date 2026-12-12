// ExternalCaptureControl.swift

import UIKit

/// The UI test's handle on an `external` capture. A small Stop button in its own window
/// appears once capture runs; tapping it ends the capture and writes the report to
/// Documents/benchmark-report.json, where run.sh copies it from. The button's value turns
/// "done" when the file is written, so the test knows it may finish.
@MainActor
final class ExternalCaptureControl {
    static let stopIdentifier = "benchmark-stop"
    static let reportFileName = "benchmark-report.json"

    private let orchestrator: BenchmarkOrchestrator
    private var window: UIWindow?
    private let button = UIButton(type: .system)
    private var startOffsetY: CGFloat = 0
    private var jumpMonitor: LayoutJumpMonitor?

    init(orchestrator: BenchmarkOrchestrator) {
        self.orchestrator = orchestrator
        orchestrator.onExternalCaptureStarted = { [weak self] in self?.show() }
        orchestrator.onComplete = { [weak self] report in self?.write(report) }
    }

    static var reportURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(reportFileName)
    }

    private func show() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        try? FileManager.default.removeItem(at: Self.reportURL)
        startOffsetY = orchestrator.externalScrollView?.contentOffset.y ?? 0
        if let sv = orchestrator.externalScrollView {
            let monitor = LayoutJumpMonitor(scrollView: sv, rowTops: orchestrator.rowTops)
            monitor.start()
            jumpMonitor = monitor
        }
        button.setTitle("Stop", for: .normal)
        button.accessibilityIdentifier = Self.stopIdentifier
        button.accessibilityValue = "running"
        button.addAction(UIAction { [weak self] _ in self?.orchestrator.finishExternalCapture() }, for: .touchUpInside)
        let host = UIViewController()
        host.view.addSubview(button)
        button.frame = CGRect(x: scene.screen.bounds.width - 64, y: 54, width: 56, height: 32)
        let w = PassthroughWindow(windowScene: scene)
        w.passthroughView = button
        w.windowLevel = .statusBar
        w.rootViewController = host
        w.isHidden = false
        window = w
    }

    private func write(_ report: BenchmarkReport) {
        // How far the touches moved the feed: tells a gentle run from a hard one.
        let scrolled = (orchestrator.externalScrollView?.contentOffset.y ?? startOffsetY) - startOffsetY
        if let data = try? JSONEncoder().encode(report),
           var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object["scrolledPoints"] = Double(scrolled)
            jumpMonitor?.stop()
            if let jumps = jumpMonitor?.summary { object["layoutJumps"] = jumps }
            if let merged = try? JSONSerialization.data(withJSONObject: object) {
                try? merged.write(to: Self.reportURL, options: .atomic)
            }
        }
        button.accessibilityValue = "done"
        button.setTitle("Done", for: .normal)
    }
}
