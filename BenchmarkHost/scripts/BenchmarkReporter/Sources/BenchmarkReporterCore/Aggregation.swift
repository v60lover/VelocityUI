// Aggregation.swift
//
// Reduces N RunRecords for a (runtime, mode, profile, scenario) combo into a
// single AggregatedRow. The discipline here matters: we never average across
// scenarios, never average across image modes, and always surface p50 + p99
// + max where the underlying value supports it.

import Foundation

public struct AggregatedRow: Sendable {
    public let runtime: String
    /// `RunEnvironment.label` of the runs in this row, or "unknown" for older reports.
    /// Part of the grouping key, so runs from different devices never share a row.
    public let device: String
    public let mode: String
    public let profile: String
    public let scenario: String
    public let runCount: Int

    /// Hitches per 1000 frames — p50 / p99 across run-level values.
    public let hitchesPer1k_p50: Double
    public let hitchesPer1k_p99: Double

    /// Frame-time stats — each per-run input is already itself a p50/p99/max.
    /// Taking p50 here gives "median run's p50 frame time" — not the same as
    /// pooling raw frames, but pooling raw frames isn't possible because the
    /// app already collapsed them. Documented in the Markdown footnote.
    public let frameTimeMs_p50: Double
    public let frameTimeMs_p99: Double
    public let frameTimeMs_max: Double

    /// Mean footprint burst size (positive-step mean) — p50, p99 across runs.
    /// NOT the Phase 1 contract metric; see netAllocBytesPerFrame_p50/p99.
    public let footprintBurstBytes_p50: Double
    public let footprintBurstBytes_p99: Double

    /// True per-frame allocation rate ((last-first)/(count-1)) — p50, p99 across
    /// runs. This is the metric the `replay` scenario's Q5 gate checks against
    /// the 16 KB/frame budget. See VelocityUI-ah8.4. nil when NONE of the runs
    /// in this bucket carry the field (pre-ah8.4 result JSONs) — never fabricated
    /// as 0, since a fabricated 0 would render as a passing net value.
    public let netAllocBytesPerFrame_p50: Double?
    public let netAllocBytesPerFrame_p99: Double?

    /// Peak resident memory — max across runs (peak-of-peaks is the honest
    /// number for an upper bound).
    public let peakRSSBytes_max: Int

    /// Sustained frame-rate Hz — p50 / p99 across runs.
    public let fps_p50: Double
    public let fps_p99: Double

    /// Per-run Task-spawn counter — max across runs. Phase 1 contract says
    /// VelocityUI must be 0.
    public let taskSpawnCount_max: Int

    /// Gray→image / thumbnail→image transition counters — max across runs.
    /// Used by the `replay` scenario's no-decode invariant check (nonzero here
    /// during a replay capture means a decode fired despite the cache-fitting
    /// bound — the invariant `replay` is meant to exercise). nil-valued source
    /// reports (scenario didn't measure these) contribute 0.
    public let grayToImageTransitionCount_max: Int
    public let thumbnailToImageTransitionCount_max: Int

    /// Coefficient of variation on the headline metric (hitches/1k frames).
    /// > 0.15 ⇒ `⚠ unstable` flag in the Markdown report. Never hidden, never
    /// suppressed — if the run-to-run signal is noisy, the reader needs to know.
    public let hitchesPer1k_cov: Double

    /// Hitch time ratio (ms late per second of frames) — p50 / p99 across runs.
    /// nil when no run in the bucket carries it (older result JSONs).
    public let hitchTimeRatio_p50: Double?
    public let hitchTimeRatio_p99: Double?

    /// Process CPU seconds over the capture — p50 across runs. nil when absent from every run.
    public let cpuTimeSeconds_p50: Double?

    public init(
        runtime: String,
        device: String = AggregatedRow.unknownDevice,
        mode: String,
        profile: String,
        scenario: String,
        runCount: Int,
        hitchesPer1k_p50: Double,
        hitchesPer1k_p99: Double,
        frameTimeMs_p50: Double,
        frameTimeMs_p99: Double,
        frameTimeMs_max: Double,
        footprintBurstBytes_p50: Double,
        footprintBurstBytes_p99: Double,
        netAllocBytesPerFrame_p50: Double?,
        netAllocBytesPerFrame_p99: Double?,
        peakRSSBytes_max: Int,
        fps_p50: Double,
        fps_p99: Double,
        taskSpawnCount_max: Int,
        grayToImageTransitionCount_max: Int,
        thumbnailToImageTransitionCount_max: Int,
        hitchesPer1k_cov: Double,
        hitchTimeRatio_p50: Double? = nil,
        hitchTimeRatio_p99: Double? = nil,
        cpuTimeSeconds_p50: Double? = nil
    ) {
        self.runtime = runtime
        self.device = device
        self.mode = mode
        self.profile = profile
        self.scenario = scenario
        self.runCount = runCount
        self.hitchesPer1k_p50 = hitchesPer1k_p50
        self.hitchesPer1k_p99 = hitchesPer1k_p99
        self.frameTimeMs_p50 = frameTimeMs_p50
        self.frameTimeMs_p99 = frameTimeMs_p99
        self.frameTimeMs_max = frameTimeMs_max
        self.footprintBurstBytes_p50 = footprintBurstBytes_p50
        self.footprintBurstBytes_p99 = footprintBurstBytes_p99
        self.netAllocBytesPerFrame_p50 = netAllocBytesPerFrame_p50
        self.netAllocBytesPerFrame_p99 = netAllocBytesPerFrame_p99
        self.peakRSSBytes_max = peakRSSBytes_max
        self.fps_p50 = fps_p50
        self.fps_p99 = fps_p99
        self.taskSpawnCount_max = taskSpawnCount_max
        self.grayToImageTransitionCount_max = grayToImageTransitionCount_max
        self.thumbnailToImageTransitionCount_max = thumbnailToImageTransitionCount_max
        self.hitchesPer1k_cov = hitchesPer1k_cov
        self.hitchTimeRatio_p50 = hitchTimeRatio_p50
        self.hitchTimeRatio_p99 = hitchTimeRatio_p99
        self.cpuTimeSeconds_p50 = cpuTimeSeconds_p50
    }
}

extension AggregatedRow {
    public static let unknownDevice = "unknown"
}

public enum Aggregator {
    /// Groups records by (runtime, mode, profile, scenario) and reduces each
    /// group to one AggregatedRow. Returns rows in stable lexicographic order
    /// so the CSV diff cleanly across runs.
    public static func aggregate(_ records: [RunRecord]) -> [AggregatedRow] {
        struct Key: Hashable {
            let runtime, device, mode, profile, scenario: String
        }
        var buckets: [Key: [RunRecord]] = [:]
        for r in records {
            let device = r.report.environment?.label ?? AggregatedRow.unknownDevice
            let key = Key(runtime: r.runtime, device: device, mode: r.mode, profile: r.profile, scenario: r.scenario)
            buckets[key, default: []].append(r)
        }
        return buckets
            .map { key, runs -> AggregatedRow in
                let hitches = runs.map(\.report.frameStats.hitchesPerThousand)
                let p50FT = runs.map(\.report.frameStats.p50FrameTimeMs)
                let p99FT = runs.map(\.report.frameStats.p99FrameTimeMs)
                let maxFT = runs.map(\.report.frameStats.maxFrameTimeMs)
                let allocs = runs.map(\.report.memoryStats.avgAllocDeltaPerFrameBytes)
                // compactMap, not map — pre-ah8.4 result JSONs decode this field as
                // nil (see Report.swift). Runs missing it are excluded from the
                // percentile, not coerced to 0 (a fabricated 0 would read as a
                // passing net-alloc value in the Q5 gate).
                let netAllocs = runs.compactMap(\.report.memoryStats.netAllocDeltaPerFrameBytes)
                let peakRSS = runs.map(\.report.memoryStats.peakPhysFootprintBytes)
                let fps = runs.map(\.report.frameStats.sustainedFrameRateHz)
                let taskSpawns = runs.map(\.report.taskSpawnCount)
                let grayTransitions = runs.map { $0.report.grayToImageTransitionCount ?? 0 }
                let thumbnailTransitions = runs.map { $0.report.thumbnailToImageTransitionCount ?? 0 }
                let hitchRatios = runs.compactMap(\.report.frameStats.hitchTimeRatioMsPerSec)
                let cpuTimes = runs.compactMap(\.report.cpuTimeSeconds)
                return AggregatedRow(
                    runtime: key.runtime,
                    device: key.device,
                    mode: key.mode,
                    profile: key.profile,
                    scenario: key.scenario,
                    runCount: runs.count,
                    hitchesPer1k_p50: Stats.percentile(hitches, 50),
                    hitchesPer1k_p99: Stats.percentile(hitches, 99),
                    frameTimeMs_p50: Stats.percentile(p50FT, 50),
                    frameTimeMs_p99: Stats.percentile(p99FT, 99),
                    frameTimeMs_max: maxFT.max() ?? 0,
                    footprintBurstBytes_p50: Stats.percentile(allocs, 50),
                    footprintBurstBytes_p99: Stats.percentile(allocs, 99),
                    netAllocBytesPerFrame_p50: netAllocs.isEmpty ? nil : Stats.percentile(netAllocs, 50),
                    netAllocBytesPerFrame_p99: netAllocs.isEmpty ? nil : Stats.percentile(netAllocs, 99),
                    peakRSSBytes_max: peakRSS.max() ?? 0,
                    fps_p50: Stats.percentile(fps, 50),
                    fps_p99: Stats.percentile(fps, 99),
                    taskSpawnCount_max: taskSpawns.max() ?? 0,
                    grayToImageTransitionCount_max: grayTransitions.max() ?? 0,
                    thumbnailToImageTransitionCount_max: thumbnailTransitions.max() ?? 0,
                    hitchesPer1k_cov: Stats.coefficientOfVariation(hitches),
                    hitchTimeRatio_p50: hitchRatios.isEmpty ? nil : Stats.percentile(hitchRatios, 50),
                    hitchTimeRatio_p99: hitchRatios.isEmpty ? nil : Stats.percentile(hitchRatios, 99),
                    cpuTimeSeconds_p50: cpuTimes.isEmpty ? nil : Stats.percentile(cpuTimes, 50)
                )
            }
            .sorted { (a, b) in
                if a.runtime != b.runtime { return a.runtime < b.runtime }
                if a.device != b.device { return a.device < b.device }
                if a.mode != b.mode { return a.mode < b.mode }
                if a.profile != b.profile { return a.profile < b.profile }
                return a.scenario < b.scenario
            }
    }
}

enum Stats {
    /// Nearest-rank percentile. For N=1 returns the only value; for N=2 and
    /// percentile=99 returns the larger of the two (which is the honest answer
    /// — we don't have enough data to interpolate).
    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        if sorted.count == 1 { return sorted[0] }
        let rank = Int(ceil(p / 100.0 * Double(sorted.count)))
        let idx = max(1, min(sorted.count, rank)) - 1
        return sorted[idx]
    }

    /// Coefficient of variation = stddev / |mean|. Returns 0 when mean is 0
    /// or sample size < 2 — both cases mean "no useful spread signal", and
    /// flagging a perfect-zero series as unstable would be silly.
    static func coefficientOfVariation(_ values: [Double]) -> Double {
        guard values.count >= 2 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        guard abs(mean) > .ulpOfOne else { return 0 }
        let variance = values.map { pow($0 - mean, 2) }.reduce(0, +) / Double(values.count - 1)
        return sqrt(variance) / abs(mean)
    }
}
