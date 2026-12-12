// VelocityUIShelvesRuntimeViewController.swift

import SwiftUI
import UIKit
@_spi(Diagnostics) import VelocityUI

/// Live-only demo for shelves (VelocityUI-t9dy): a vertical feed of normal rows with a
/// horizontally scrolling shelf every few rows. Each card has a bookmark icon whose toggle is
/// an appearance-only change. Not part of the headless runtime matrix.
@MainActor
final class VelocityUIShelvesRuntimeViewController: UIViewController {
    private let rows: [ShelvesFeedRow]
    private let harness: BenchmarkHarness
    private let environment: RenderEnvironment
    private var liveMetrics: LiveMetricsController?

    init(items: [BenchmarkItem], harness: BenchmarkHarness) {
        self.rows = ShelvesFeedRow.mix(items)
        self.harness = harness
        self.environment = RenderEnvironment(diagnostics: RenderDiagnostics(
            contentDelivery: { kind in
                switch kind {
                case .fromGrayPlaceholder: harness.recordGrayToImageTransition()
                case .fromThumbnailPlaceholder: harness.recordThumbnailToImageTransition()
                }
            },
            pipelineTaskSpawn: { harness.recordPipelineTaskSpawn() }
        ))
        super.init(nibName: nil, bundle: nil)
        title = "VelocityUI — Shelves"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hostVC = UIHostingController(rootView: VelocityUIShelvesFeedView(rows: rows, environment: environment) { [weak self] text in
            self?.showTapToast(text)
        })
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let scrollView = view.firstScrollView, liveMetrics == nil else { return }
        let c = LiveMetricsController(
            scrollView: scrollView, harness: harness, imageMode: LaunchArguments().imageMode,
            runtimeLabel: "VelocityUI-shelves")
        c.start()
        liveMetrics = c
    }
}

// MARK: - Data

/// A normal row, or a shelf of cards. Ids are disjoint: rows use the item id, shelves 1_000_000+.
enum ShelvesFeedRow: Identifiable, Sendable, Equatable {
    case row(BenchmarkItem)
    case shelf(id: Int, title: String, cards: [BenchmarkItem], saved: Set<Int> = [])

    var id: Int {
        switch self {
        case .row(let item): return item.id
        case .shelf(let id, _, _, _): return id
        }
    }

    /// "row 12" or "Shelf 3", for the tap toast.
    var tapLabel: String {
        switch self {
        case .row(let item): return "row \(item.id)"
        case .shelf(_, let title, _, _): return title
        }
    }

    static let shelfEvery = 4
    static let cardWidth: CGFloat = 140

    /// Square card image (`.fill` crops any ratio) plus room for the two-line caption and the bookmark.
    static let shelfHeight: CGFloat = cardWidth + 76
    static let cardsPerShelf = 20

    /// Cycles snap modes by shelf index so they can be compared on device.
    static func snap(forShelf n: Int) -> ShelfSnap { [.continuous, .leadingBoundary, .paging][n % 3] }

    /// A shelf after every `shelfEvery` rows; shelf cards are windows of the same item list.
    static func mix(_ items: [BenchmarkItem]) -> [ShelvesFeedRow] {
        guard !items.isEmpty else { return [] }
        var result: [ShelvesFeedRow] = []
        var shelfNumber = 0
        for (index, item) in items.enumerated() {
            result.append(.row(item))
            if (index + 1) % shelfEvery == 0 {
                let start = (shelfNumber * cardsPerShelf) % items.count
                let cards = (0..<cardsPerShelf).map { items[(start + $0) % items.count] }
                result.append(.shelf(id: 1_000_000 + shelfNumber, title: "Shelf \(shelfNumber + 1) · \(snap(forShelf: shelfNumber))", cards: cards))
                shelfNumber += 1
            }
        }
        return result
    }
}

// MARK: - SwiftUI feed view

private struct VelocityUIShelvesFeedView: View {
    @State private var rows: [ShelvesFeedRow]
    let environment: RenderEnvironment
    let toast: @MainActor (String) -> Void

    init(rows: [ShelvesFeedRow], environment: RenderEnvironment, toast: @escaping @MainActor (String) -> Void) {
        _rows = State(initialValue: rows)
        self.environment = environment
        self.toast = toast
    }

    var body: some View {
        AsyncFeed(items: rows, environment: environment) { row in
            ShelvesBenchmarkCell(row: row)
        }
        .onTap { row, _ in toast("tap: \(row.tapLabel)") }
        .onNodeTap { row, action, _ in
            if let cardID = ShelvesBenchmarkCell.savedCardID(action) {
                toggleSaved(cardID, in: row.id)
                return
            }
            toast("tap: card \(action.rawValue) in \(row.tapLabel) (action \(action.rawValue))")
        }
        .onLongPress { row, target, _ in toast("long press: \(row.tapLabel) \(target)") }
        .prefetchWindow(ahead: 10, behind: 5)
    }

    private func toggleSaved(_ cardID: Int, in rowID: Int) {
        guard let index = rows.firstIndex(where: { $0.id == rowID }),
              case .shelf(let id, let title, let cards, var saved) = rows[index] else { return }
        if saved.remove(cardID) == nil { saved.insert(cardID) }
        rows[index] = .shelf(id: id, title: title, cards: cards, saved: saved)
    }
}

// MARK: - Cell DSL

private struct ShelvesBenchmarkCell: RenderView {
    let row: ShelvesFeedRow

    private static let savedColor = VColorDescriptor(red: 0.95, green: 0.55, blue: 0.1, alpha: 1)
    private static let unsavedColor = VColorDescriptor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)

    static func saveAction(_ cardID: Int) -> String { "save-\(cardID)" }

    /// The card id of a bookmark tap, or `nil` for any other action.
    static func savedCardID(_ action: ActionID) -> Int? {
        guard let raw = action.rawValue.base as? String, raw.hasPrefix("save-") else { return nil }
        return Int(raw.dropFirst(5))
    }

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 8) {
            if case .row(let item) = row {
                AsyncImageNode(url: item.imageURL, aspectRatio: CGFloat(item.aspectRatio), contentMode: .fill)
                    .cornerRadius(CGFloat(item.cornerRadius))
                    .placeholder(thumbnail: item.thumbnailData)
                    .placeholder(blurHash: item.blurHash)
                TextNode("random string \n random string", font: .body).lineLimit(2)
            }
            if case .shelf(let id, let title, let cards, let saved) = row {
                TextNode(title, font: VFontDescriptor(size: 20, weight: VFontDescriptor.boldWeight))
                ShelfNode(items: cards, id: \.id) { card in
                    AsyncImageNode(url: card.imageURL, aspectRatio: 1, contentMode: .fill)
                        .cornerRadius(8)
                        .placeholder(thumbnail: card.thumbnailData)
                        .placeholder(blurHash: card.blurHash)
                        .action(card.id)
                    TextNode(card.caption, font: VFontDescriptor(size: 12, weight: VFontDescriptor.regularWeight))
                        .lineLimit(2)
                        .action(card.id)
                    IconNode(systemName: saved.contains(card.id) ? "bookmark.fill" : "bookmark", size: 20,
                             weight: .semibold, tint: saved.contains(card.id) ? Self.savedColor : Self.unsavedColor)
                        .padding(4)
                        .action(Self.saveAction(card.id))
                }
                .shelfHeight(ShelvesFeedRow.shelfHeight)
                .cardWidth(ShelvesFeedRow.cardWidth)
                .snap(ShelvesFeedRow.snap(forShelf: id - 1_000_000))
            }
        }
    }
}
