// EnvironmentCheck.swift
//
// Looks at where each run was captured and says, in plain words, why the
// numbers might not be comparable or publishable. A run from the simulator,
// a Debug build or a 120 Hz phone stuck at 60 Hz can produce a clean-looking
// table that means nothing — the banner makes that impossible to miss.

import Foundation

public struct EnvironmentSummary: Sendable, Equatable {
    public struct Device: Sendable, Equatable {
        public let label: String
        public let runCount: Int
    }

    /// Distinct devices, most runs first.
    public let devices: [Device]
    /// Empty when every run is a Release build on a real device at its full refresh rate.
    public let warnings: [String]
}

public enum EnvironmentChecker {
    /// A ProMotion run whose sustained frame rate is below this did not actually scroll at 120 Hz.
    static let promotionMinimumSustainedHz: Double = 90

    public static func check(_ records: [RunRecord]) -> EnvironmentSummary {
        var counts: [String: Int] = [:]
        for r in records {
            counts[r.report.environment?.label ?? AggregatedRow.unknownDevice, default: 0] += 1
        }
        let devices = counts
            .map { EnvironmentSummary.Device(label: $0.key, runCount: $0.value) }
            .sorted { $0.runCount != $1.runCount ? $0.runCount > $1.runCount : $0.label < $1.label }

        let total = records.count
        func count(_ predicate: (RunRecord, BenchmarkReport.RunEnvironment) -> Bool) -> Int {
            records.filter { r in r.report.environment.map { predicate(r, $0) } ?? false }.count
        }
        let unknown = records.filter { $0.report.environment == nil }.count
        let simulator = count { _, e in e.isSimulator }
        let debug = count { _, e in e.buildConfiguration != "Release" }
        let lowPower = count { _, e in e.lowPowerModeEnabled }
        let slowPromotion = count { r, e in
            e.maxFramesPerSecond >= 120 && r.report.frameStats.sustainedFrameRateHz < promotionMinimumSustainedHz
        }
        let hot = count { _, e in
            [e.thermalStateAtStart, e.thermalStateAtEnd].contains { $0 == "serious" || $0 == "critical" }
        }

        var warnings: [String] = []
        if unknown > 0 {
            warnings.append("\(unknown) of \(total) runs have no device info (older result files) — cannot tell simulator from device.")
        }
        if simulator > 0 {
            warnings.append("\(simulator) of \(total) runs are from the simulator — they measure the Mac, not an iPhone.")
        }
        if debug > 0 {
            warnings.append("\(debug) of \(total) runs are Debug builds — not comparable with Release.")
        }
        if lowPower > 0 {
            warnings.append("\(lowPower) of \(total) runs had Low Power Mode on — iOS caps the frame rate and CPU.")
        }
        if slowPromotion > 0 {
            warnings.append("\(slowPromotion) of \(total) runs are on a 120 Hz screen but sustained under \(Int(promotionMinimumSustainedHz)) Hz — the 8.3 ms frame budget was not exercised.")
        }
        if hot > 0 {
            warnings.append("\(hot) of \(total) runs hit thermal state serious/critical — iOS may have throttled the CPU/GPU.")
        }
        if devices.count > 1 {
            warnings.append("Runs come from \(devices.count) different devices — rows are split per device (see the `device` column in report.csv).")
        }
        return EnvironmentSummary(devices: devices, warnings: warnings)
    }
}
