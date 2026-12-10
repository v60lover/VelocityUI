// LiveLayerMountCostTests.swift

import QuartzCore
import UIKit
import XCTest

/// Measures on the main thread what mounting a Lottie-sized live layer tree costs: building shape
/// layers with keyframe animations, then attaching to a window and committing the transaction.
/// Measurement only: it prints the numbers and asserts nothing about them.
@MainActor
final class LiveLayerMountCostTests: XCTestCase {
    private static let sizes = [10, 50, 150]
    private static let warmup = 5
    private static let samples = 50

    func testReportMountCostOfSyntheticLiveLayerTrees() throws {
        let window = try XCTUnwrap(Self.hostWindow(), "test host has no window")
        for size in Self.sizes {
            var build: [Double] = []
            var commit: [Double] = []
            var teardown: [Double] = []
            for run in 0..<(Self.warmup + Self.samples) {
                let t0 = CACurrentMediaTime()
                let tree = Self.makeTree(layerCount: size, seed: run)
                let t1 = CACurrentMediaTime()
                window.layer.addSublayer(tree)
                CATransaction.flush()
                let t2 = CACurrentMediaTime()
                tree.removeFromSuperlayer()
                CATransaction.flush()
                let t3 = CACurrentMediaTime()
                guard run >= Self.warmup else { continue }
                build.append((t1 - t0) * 1000)
                commit.append((t2 - t1) * 1000)
                teardown.append((t3 - t2) * 1000)
            }
            let total = zip(build, commit).map { $0 + $1 }
            print(String(
                format: "LIVE-LAYER-MOUNT layers=%d build=%@ attach+commit=%@ mount-total=%@ teardown=%@",
                size, Self.stats(build), Self.stats(commit), Self.stats(total), Self.stats(teardown)))
            XCTAssertEqual(build.count, Self.samples)
        }
    }

    /// Groups of five shapes under container layers, like a Lottie precomp; every shape gets its own
    /// path and a scale + opacity keyframe animation, as the Core Animation engine builds them.
    private static func makeTree(layerCount: Int, seed: Int) -> CALayer {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 96, height: 96)
        var group = CALayer()
        for index in 0..<layerCount {
            if index % 5 == 0 {
                group = CALayer()
                group.frame = root.bounds
                root.addSublayer(group)
            }
            let shape = CAShapeLayer()
            shape.frame = root.bounds
            shape.path = starPath(points: 5 + (index + seed) % 4, center: CGPoint(x: 48, y: 48),
                                  radius: 8 + CGFloat(index % 30))
            shape.fillColor = UIColor(hue: CGFloat(index % 12) / 12, saturation: 0.8, brightness: 0.9, alpha: 1).cgColor
            shape.strokeColor = UIColor.white.cgColor
            shape.lineWidth = 1
            shape.add(keyframes("transform.scale", [0.2, 1.3, 1.0]), forKey: "scale")
            shape.add(keyframes("opacity", [0, 1, 0]), forKey: "opacity")
            group.addSublayer(shape)
        }
        return root
    }

    private static func keyframes(_ keyPath: String, _ values: [Double]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = [0, 0.5, 1]
        animation.duration = 1.5
        animation.beginTime = CACurrentMediaTime()
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        return animation
    }

    private static func starPath(points: Int, center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for step in 0..<(points * 2) {
            let angle = CGFloat(step) * .pi / CGFloat(points) - .pi / 2
            let r = step.isMultiple(of: 2) ? radius : radius * 0.45
            let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if step == 0 { path.move(to: point) } else { path.addCurve(to: point, control1: point, control2: center) }
        }
        path.closeSubpath()
        return path
    }

    private static func stats(_ values: [Double]) -> String {
        let sorted = values.sorted()
        let median = sorted[sorted.count / 2]
        let p99 = sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.99).rounded(.up)) - 1)]
        return String(format: "median %.3fms p99 %.3fms", median, p99)
    }

    private static func hostWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first
    }
}
