// FeedScrollView+Refresh.swift

#if canImport(UIKit)
import UIKit

/// Owns the pull-to-refresh control and its running Task. A separate NSObject because a generic
/// `FeedScrollView` extension cannot declare the `@objc` action the control targets.
@MainActor
final class FeedRefreshDriver: NSObject {
    private(set) var control: UIRefreshControl?
    private(set) var task: Task<Void, Never>?
    var handler: (@MainActor () async -> Void)?
    private var generation = 0
    private var bounceBeforeInstall = false

    var isRunning: Bool { task != nil }

    func install(on scrollView: UIScrollView) {
        guard control == nil else { return }
        let control = UIRefreshControl()
        control.addTarget(self, action: #selector(valueChanged), for: .valueChanged)
        bounceBeforeInstall = scrollView.alwaysBounceVertical
        // A feed shorter than the screen must still be pullable.
        scrollView.alwaysBounceVertical = true
        scrollView.refreshControl = control
        self.control = control
    }

    func uninstall(from scrollView: UIScrollView) {
        cancel()
        guard let control else { return }
        control.endRefreshing()
        control.removeTarget(self, action: #selector(valueChanged), for: .valueChanged)
        scrollView.refreshControl = nil
        scrollView.alwaysBounceVertical = bounceBeforeInstall
        self.control = nil
    }

    func cancel() {
        task?.cancel()
        task = nil
        generation += 1
    }

    /// Starts one refresh per pull; a second `valueChanged` while one runs is ignored.
    @objc func valueChanged() {
        guard task == nil, let handler else { return }
        generation += 1
        let current = generation
        task = Task { [weak self] in
            await handler()
            self?.finish(current)
        }
    }

    private func finish(_ finished: Int) {
        // A late Task from a cancelled or replaced refresh must not end the current one.
        guard finished == generation else { return }
        task = nil
        control?.endRefreshing()
    }
}

extension FeedScrollView {
    /// Installs the refresh control while `onRefresh` is set and removes it when cleared.
    func syncRefreshControl() {
        refreshDriver.handler = onRefresh
        if onRefresh == nil {
            refreshDriver.uninstall(from: self)
        } else {
            refreshDriver.install(on: self)
        }
    }
}
#endif
