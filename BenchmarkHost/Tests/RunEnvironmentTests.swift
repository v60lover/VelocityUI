// RunEnvironmentTests.swift

import XCTest
@testable import BenchmarkHost

@MainActor
final class RunEnvironmentTests: XCTestCase {

    func testSimulatorModelWinsOverHostCPU() {
        XCTAssertEqual(benchmarkModelIdentifier(machine: "arm64", simulatorModel: "iPhone17,1"), "iPhone17,1")
        XCTAssertEqual(benchmarkModelIdentifier(machine: "iPhone17,1", simulatorModel: nil), "iPhone17,1")
        XCTAssertEqual(benchmarkModelIdentifier(machine: "iPhone17,1", simulatorModel: ""), "iPhone17,1")
    }

    func testThermalStateNames() {
        XCTAssertEqual(benchmarkThermalStateName(.nominal), "nominal")
        XCTAssertEqual(benchmarkThermalStateName(.fair), "fair")
        XCTAssertEqual(benchmarkThermalStateName(.serious), "serious")
        XCTAssertEqual(benchmarkThermalStateName(.critical), "critical")
    }

    func testCaptureDescribesThisDevice() {
        let env = RunEnvironmentProbe.capture()
        XCTAssertFalse(env.modelIdentifier.isEmpty)
        XCTAssertNotEqual(env.modelIdentifier, "arm64", "simulator must report the simulated model, not the Mac CPU")
        XCTAssertEqual(env.isSimulator, benchmarkIsSimulator)
        XCTAssertEqual(env.osVersion, UIDevice.current.systemVersion)
        XCTAssertGreaterThanOrEqual(env.maxFramesPerSecond, 60, "test host has a window scene with a screen")
        XCTAssertTrue(["Debug", "Release"].contains(env.buildConfiguration))
    }

    func testHarnessReportCarriesEnvironment() {
        let harness = BenchmarkHarness()
        harness.startCapture(discardFirstSeconds: 0)
        let report = harness.stopCapture()
        XCTAssertEqual(report.environment?.modelIdentifier, RunEnvironmentProbe.capture().modelIdentifier)
        XCTAssertNotNil(report.cpuTimeSeconds)
    }

    func testReportJSONRoundTripKeepsEnvironment() throws {
        let env = RunEnvironment(
            modelIdentifier: "iPhone17,1", isSimulator: false, osVersion: "27.2",
            maxFramesPerSecond: 120, buildConfiguration: "Release", lowPowerModeEnabled: false,
            thermalStateAtStart: "nominal", thermalStateAtEnd: "fair"
        )
        let report = BenchmarkReport(
            runtime: "velocityui", captureDurationSeconds: 1,
            frameStats: .init(totalFrames: 0, hitchCount: 0, hitchesPerThousand: 0, p50FrameTimeMs: 0,
                              p99FrameTimeMs: 0, maxFrameTimeMs: 0, sustainedFrameRateHz: 0),
            memoryStats: .init(peakPhysFootprintBytes: 0, avgAllocDeltaPerFrameBytes: 0, netAllocDeltaPerFrameBytes: 0),
            taskSpawnCount: 0, metricKitSnapshots: [], environment: env
        )
        let decoded = try JSONDecoder().decode(BenchmarkReport.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(decoded.environment, env)
    }
}
