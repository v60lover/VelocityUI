// RunEnvironment.swift

import Foundation
import UIKit

/// Where and how a run was captured. Without it a result file cannot tell a 120 Hz
/// device run from a 60 Hz simulator run, so its numbers cannot be trusted or compared.
struct RunEnvironment: Sendable, Codable, Equatable {
    /// Hardware model, e.g. "iPhone17,1". On the simulator, the simulated model.
    let modelIdentifier: String
    let isSimulator: Bool
    let osVersion: String
    /// Highest refresh rate the screen supports: 120 on ProMotion, 60 otherwise.
    let maxFramesPerSecond: Int
    /// "Release" or "Debug". Debug numbers are not comparable with Release.
    let buildConfiguration: String
    let lowPowerModeEnabled: Bool
    let thermalStateAtStart: String
    let thermalStateAtEnd: String
}

@MainActor
enum RunEnvironmentProbe {
    /// Everything except the end thermal state, which `finish` fills in at stopCapture.
    static func capture() -> RunEnvironment {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let thermal = benchmarkThermalStateName(ProcessInfo.processInfo.thermalState)
        let screenFPS = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }
            .max()
        return RunEnvironment(
            modelIdentifier: benchmarkModelIdentifier(
                machine: machine,
                simulatorModel: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
            ),
            isSimulator: benchmarkIsSimulator,
            osVersion: UIDevice.current.systemVersion,
            maxFramesPerSecond: screenFPS ?? 0,
            buildConfiguration: benchmarkBuildConfiguration,
            lowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalStateAtStart: thermal,
            thermalStateAtEnd: thermal
        )
    }

    static func finish(_ start: RunEnvironment) -> RunEnvironment {
        RunEnvironment(
            modelIdentifier: start.modelIdentifier,
            isSimulator: start.isSimulator,
            osVersion: start.osVersion,
            maxFramesPerSecond: start.maxFramesPerSecond,
            buildConfiguration: start.buildConfiguration,
            lowPowerModeEnabled: start.lowPowerModeEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalStateAtStart: start.thermalStateAtStart,
            thermalStateAtEnd: benchmarkThermalStateName(ProcessInfo.processInfo.thermalState)
        )
    }
}

// MARK: - Pure helpers (internal for unit tests)

/// On the simulator `uname` reports the Mac's CPU ("arm64"); the simulated model lives in an env var.
func benchmarkModelIdentifier(machine: String, simulatorModel: String?) -> String {
    if let simulatorModel, !simulatorModel.isEmpty { return simulatorModel }
    return machine
}

func benchmarkThermalStateName(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: "nominal"
    case .fair: "fair"
    case .serious: "serious"
    case .critical: "critical"
    @unknown default: "unknown"
    }
}

#if targetEnvironment(simulator)
let benchmarkIsSimulator = true
#else
let benchmarkIsSimulator = false
#endif

#if DEBUG
let benchmarkBuildConfiguration = "Debug"
#else
let benchmarkBuildConfiguration = "Release"
#endif
