// PostFeedFlingTests.swift

import XCTest

/// Flings one runtime's post feed with real touches while iOS records the scroll hitch metrics
/// (hitch time ratio, frame rate, hitch count, all measured by the system, render server
/// included). run.sh picks the runtime and speed through TEST_RUNNER_ environment variables.
@MainActor
final class PostFeedFlingTests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testFlingPostFeed() throws {
        let runtime = env["BENCH_RUNTIME"] ?? "velocityui"
        let flings = Int(env["BENCH_FLINGS"] ?? "") ?? 5
        // Points per second at release: a relaxed flick and a hard one. XCTest's own .fast is
        // gentler than a hard finger flick, which is where feeds stutter.
        let velocity = XCUIGestureVelocity(rawValue: env["BENCH_SPEED"] == "medium" ? 2_500 : 6_000)

        let app = XCUIApplication()
        app.launchArguments = ["--runtime", runtime, "--cell", env["BENCH_CELL"] ?? "post", "--scenario", "external", "--items", "1000",
                               "--inject-stall-ms", env["BENCH_STALL_MS"] ?? "0"]
        app.launch()

        let stop = app.buttons["benchmark-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 30), "the feed never started its capture")

        // The scroll metric covers one drag-and-deceleration per measured block, so each fling
        // is its own iteration: flick, then let the feed coast to a stop before the next one.
        let options = XCTMeasureOptions()
        options.iterationCount = flings
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: velocity)
            Thread.sleep(forTimeInterval: 3)
        }

        stop.tap()
        let done = NSPredicate(format: "value == 'done'")
        expectation(for: done, evaluatedWith: stop)
        waitForExpectations(timeout: 15)
    }
}
