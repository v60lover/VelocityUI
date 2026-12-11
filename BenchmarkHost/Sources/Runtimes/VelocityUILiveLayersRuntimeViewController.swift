// VelocityUILiveLayersRuntimeViewController.swift

import QuartzCore
import SwiftUI
import UIKit
import VelocityUI

/// Live-only demo for `LiveLayerNode`: every card has a heart that bursts once per like tap, and
/// every fourth card a spinner that loops while on screen and keeps its phase across scrolling.
@MainActor
final class VelocityUILiveLayersRuntimeViewController: UIViewController {
    private let items: [BenchmarkItem]
    private let harness: BenchmarkHarness
    private let environment = RenderEnvironment()
    private var liveMetrics: LiveMetricsController?

    init(items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.items = items
        self.harness = harness
        super.init(nibName: nil, bundle: nil)
        title = "Live layers"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let root = LiveCardFeedView(initial: LiveCard.make(items), environment: environment)
        let hostVC = UIHostingController(rootView: root)
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard liveMetrics == nil, let scrollView = view.firstScrollView else { return }
        let c = LiveMetricsController(
            scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode,
            runtimeLabel: "VelocityUI-live-layers")
        c.start()
        liveMetrics = c
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        liveMetrics?.stop()
        liveMetrics = nil
    }
}

// MARK: - Data

struct LiveCard: Identifiable, Sendable, Equatable {
    let id: Int
    let item: BenchmarkItem
    var likes: Int
    var liked: Bool
    /// Bumped on every like (not on unlike), so the burst plays only when liking.
    var likeTaps: Int
    /// Bumped on every share tap; drives a plain `.animation` pulse, no live layer.
    var shareTaps = 0
    /// Toggled by the bookmark icon; only its glyph and tint change, so it is an appearance-only edit.
    var saved = false
    let hasSpinner: Bool

    static func make(_ items: [BenchmarkItem]) -> [LiveCard] {
        items.enumerated().map { index, item in
            LiveCard(
                id: item.id, item: item, likes: (index * 37) % 120, liked: false, likeTaps: 0,
                hasSpinner: index % 4 == 0)
        }
    }

    mutating func toggleLike() {
        liked.toggle()
        likes += liked ? 1 : -1
        if liked { likeTaps += 1 }
    }

    static func == (a: LiveCard, b: LiveCard) -> Bool {
        a.id == b.id && a.likes == b.likes && a.liked == b.liked && a.likeTaps == b.likeTaps
            && a.shareTaps == b.shareTaps && a.saved == b.saved
    }
}

// MARK: - SwiftUI feed view

private struct LiveCardFeedView: View {
    @State private var cards: [LiveCard]
    let environment: RenderEnvironment

    init(initial: [LiveCard], environment: RenderEnvironment) {
        _cards = State(initialValue: initial)
        self.environment = environment
    }

    var body: some View {
        AsyncFeed(items: cards, environment: environment) { card in
            LiveCardCell(card: card)
        }
        .onNodeTap { card, action, _ in
            guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
            if action == ActionID("like") { cards[index].toggleLike() }
            if action == ActionID("share") { cards[index].shareTaps += 1 }
            if action == ActionID("save") { cards[index].saved.toggle() }
        }
    }
}

// MARK: - Cell DSL

private struct LiveCardCell: RenderView {
    let card: LiveCard

    private static let titleFont = VFontDescriptor(size: 16, weight: VFontDescriptor.boldWeight)
    private static let countFont = VFontDescriptor(size: 15, weight: VFontDescriptor.regularWeight)
    private static let savedColor = VColorDescriptor(red: 0.95, green: 0.55, blue: 0.1, alpha: 1)
    private static let unsavedColor = VColorDescriptor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 8) {
            AsyncImageNode(url: card.item.imageURL, aspectRatio: 16.0 / 9.0, contentMode: .fill)
                .placeholder(blurHash: card.item.blurHash)
            HStackNode(alignment: .center, spacing: 8) {
                LiveLayerNode(HeartBurst(liked: card.liked), size: CGSize(width: 36, height: 36),
                              playback: .once, trigger: card.likeTaps)
                    .renderID("heart")
                    .action("like")
                TextNode("\(card.likes) likes", font: Self.countFont)
                SpacerNode()
                IconNode(systemName: card.saved ? "bookmark.fill" : "bookmark", size: 22, weight: .semibold,
                         tint: card.saved ? Self.savedColor : Self.unsavedColor)
                    .padding(6)
                    .renderID("save")
                    .action("save")
                TextNode("Share", font: Self.countFont, color: VColorDescriptor(red: 0.1, green: 0.45, blue: 0.95, alpha: 1))
                    .padding(6)
                    .animation(.pulse(scale: 1.35, duration: 0.35), trigger: card.shareTaps)
                    .renderID("share")
                    .action("share")
                if card.hasSpinner {
                    LiveLayerNode(Spinner(), size: CGSize(width: 24, height: 24), playback: .loop)
                        .renderID("spinner")
                }
            }
            TextNode(card.item.caption, font: Self.titleFont, lineLimit: 2)
        }
    }
}

// MARK: - Live contents

/// A heart that pops (scale 0.6 -> 1.3 -> 1) with six dots flying out. Gray when not liked.
struct HeartBurst: LiveLayerContent {
    var liked: Bool
    var duration: TimeInterval { 0.6 }

    private var color: CGColor {
        liked ? CGColor(red: 0.95, green: 0.2, blue: 0.3, alpha: 1) : CGColor(gray: 0.6, alpha: 1)
    }

    @MainActor func makeLayer(size: CGSize) -> CALayer {
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for i in 0..<6 {
            let dot = CAShapeLayer()
            dot.path = CGPath(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4), transform: nil)
            dot.fillColor = color
            dot.position = center
            dot.opacity = 0
            let angle = CGFloat(i) * .pi / 3
            let end = CGPoint(x: center.x + cos(angle) * size.width * 0.5, y: center.y + sin(angle) * size.height * 0.5)
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = center
            move.toValue = end
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0]
            fade.keyTimes = [0, 0.3, 1]
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = duration
            dot.add(group, forKey: "burst")
            root.addSublayer(dot)
        }
        let heart = CAShapeLayer()
        heart.frame = root.bounds
        heart.path = Self.heartPath(in: root.bounds.insetBy(dx: size.width * 0.18, dy: size.height * 0.18))
        heart.fillColor = color
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.6, 1.3, 1.0]
        pop.keyTimes = [0, 0.45, 1]
        pop.duration = duration
        heart.add(pop, forKey: "pop")
        root.addSublayer(heart)
        return root
    }

    /// The final frame: the heart at rest, dots gone.
    func poster(progress: Double, size: CGSize, scale: CGFloat) -> CGImage? {
        drawBitmap(size: size, scale: scale) { ctx, rect in
            ctx.addPath(Self.heartPath(in: rect.insetBy(dx: rect.width * 0.18, dy: rect.height * 0.18)))
            ctx.setFillColor(color)
            ctx.fillPath()
        }
    }

    /// Heart in a UIKit-style (y down) rect.
    static func heartPath(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.midX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.3),
                   control1: CGPoint(x: r.midX - r.width * 0.1, y: r.maxY - r.height * 0.15),
                   control2: CGPoint(x: r.minX, y: r.minY + r.height * 0.6))
        p.addArc(center: CGPoint(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.3), radius: r.width * 0.25,
                 startAngle: .pi, endAngle: 0, clockwise: false)
        p.addArc(center: CGPoint(x: r.minX + r.width * 0.75, y: r.minY + r.height * 0.3), radius: r.width * 0.25,
                 startAngle: .pi, endAngle: 0, clockwise: false)
        p.addCurve(to: CGPoint(x: r.midX, y: r.maxY),
                   control1: CGPoint(x: r.maxX, y: r.minY + r.height * 0.6),
                   control2: CGPoint(x: r.midX + r.width * 0.1, y: r.maxY - r.height * 0.15))
        p.closeSubpath()
        return p
    }
}

/// A three-quarter arc turning once per second.
struct Spinner: LiveLayerContent {
    var duration: TimeInterval { 1 }

    @MainActor func makeLayer(size: CGSize) -> CALayer {
        let arc = CAShapeLayer()
        arc.frame = CGRect(origin: .zero, size: size)
        arc.path = Self.arcPath(in: arc.bounds)
        arc.strokeColor = CGColor(red: 0.05, green: 0.45, blue: 0.95, alpha: 1)
        arc.fillColor = nil
        arc.lineWidth = 3
        arc.lineCap = .round
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = 2 * Double.pi
        turn.duration = duration
        turn.repeatCount = .infinity
        arc.add(turn, forKey: "turn")
        return arc
    }

    func poster(progress: Double, size: CGSize, scale: CGFloat) -> CGImage? {
        drawBitmap(size: size, scale: scale) { ctx, rect in
            ctx.addPath(Self.arcPath(in: rect))
            ctx.setStrokeColor(CGColor(red: 0.05, green: 0.45, blue: 0.95, alpha: 1))
            ctx.setLineWidth(3)
            ctx.setLineCap(.round)
            ctx.strokePath()
        }
    }

    static func arcPath(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: min(r.width, r.height) / 2 - 2,
                 startAngle: 0, endAngle: .pi * 1.5, clockwise: false)
        return p
    }
}

/// Draws into a y-down sRGB bitmap of `size` points at `scale`.
private func drawBitmap(size: CGSize, scale: CGFloat, _ draw: (CGContext, CGRect) -> Void) -> CGImage? {
    let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
    guard w > 0, h > 0, let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: scale, y: -scale)
    draw(ctx, CGRect(origin: .zero, size: size))
    return ctx.makeImage()
}
