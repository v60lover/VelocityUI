// RasterRepairScheduler.swift

import Foundation

/// Coalesces async raster repair for a set of indices: one in-flight job at a time, and
/// repeated `startIfNeeded` calls while it runs spawn nothing. Shared by `FeedScrollView` (outer
/// ring) and shelf residency slots (inner ring); the repair work itself is supplied by the owner.
@MainActor
final class RasterRepairScheduler {
    /// Runs the repair and returns the indices whose measure was dropped as stale, or `nil` when
    /// the owner is already gone (nothing is cleaned up then).
    typealias Job = @MainActor () async -> Set<Int>?

    /// How long a stale-dropped index waits before being re-queued. Caps re-measures at about
    /// four a second during an update burst.
    static let retryDelay: Duration = .milliseconds(250)

    private(set) var pendingIndices: Set<Int> = []
    private(set) var task: Task<Void, Never>?
    private(set) var spawnCount = 0
    private var staleRetryIndices: Set<Int> = []
    private var staleRetryTask: Task<Void, Never>?

    /// A Set insert only, so it is safe on the synchronous scroll path.
    func enqueue(_ index: Int) {
        pendingIndices.insert(index)
    }

    /// No-op while a job is in flight or nothing is pending. `prepare` runs synchronously with the
    /// pending snapshot, so the owner captures its state before the Task starts.
    /// `shouldRetry` filters stale indices when the retry delay ends; `requestLayout` runs after
    /// each job and each retry.
    func startIfNeeded(
        prepare: (Set<Int>) -> Job,
        shouldRetry: @escaping @MainActor (Int) -> Bool,
        requestLayout: @escaping @MainActor () -> Void
    ) {
        guard task == nil, !pendingIndices.isEmpty else { return }
        let indices = pendingIndices
        let job = prepare(indices)
        spawnCount += 1
        task = Task { [weak self] in
            let stale = await job()
            guard let self, let stale else { return }
            pendingIndices.subtract(indices)
            scheduleStaleRetry(stale, shouldRetry: shouldRetry, requestLayout: requestLayout)
            task = nil
            requestLayout()
        }
    }

    /// Cancels the in-flight job. Pending indices are kept; the retry timer is left alone.
    func cancel() {
        task?.cancel()
        task = nil
    }

    private func scheduleStaleRetry(
        _ stale: Set<Int>,
        shouldRetry: @escaping @MainActor (Int) -> Bool,
        requestLayout: @escaping @MainActor () -> Void
    ) {
        guard !stale.isEmpty else { return }
        staleRetryIndices.formUnion(stale)
        guard staleRetryTask == nil else { return }
        staleRetryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.retryDelay)
            guard !Task.isCancelled, let self else { return }
            for index in staleRetryIndices where shouldRetry(index) {
                pendingIndices.insert(index)
            }
            staleRetryIndices.removeAll()
            staleRetryTask = nil
            requestLayout()
        }
    }
}
