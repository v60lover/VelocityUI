// VelocityUIHostedViewsRuntimeViewController.swift

import MapKit
import SwiftUI
import UIKit
import VelocityUI
import WebKit

/// Live-only demo for HostingNode (VelocityUI-kuhp.7): real UIKit and SwiftUI views inside the
/// feed. Maps (vertical drags scroll the feed, horizontal and two-finger drags move the map),
/// a web page with its own scrolling (.inner), a SwiftUI card that opens a sheet, and a shelf
/// of map cards.
@MainActor
final class VelocityUIHostedViewsRuntimeViewController: UIViewController {
    private let environment = RenderEnvironment()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "VelocityUI — Hosted views"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hostVC = UIHostingController(rootView: HostedViewsFeed(environment: environment) { [weak self] text in
            self?.showTapToast(text)
        })
        addChild(hostVC)
        hostVC.view.frame = view.bounds
        hostVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostVC.view)
        hostVC.didMove(toParent: self)
    }
}

// MARK: - Data

private struct City: Hashable, Sendable {
    let name: String
    let lat: Double
    let lon: Double

    static let all = [
        City(name: "Paris", lat: 48.8566, lon: 2.3522), City(name: "Tokyo", lat: 35.6762, lon: 139.6503),
        City(name: "New York", lat: 40.7128, lon: -74.0060), City(name: "Cape Town", lat: -33.9249, lon: 18.4241),
        City(name: "Sydney", lat: -33.8688, lon: 151.2093), City(name: "Reykjavik", lat: 64.1466, lon: -21.9426),
    ]
}

private enum HostedRow: Identifiable, Sendable, Equatable {
    case text(id: Int)
    case map(id: Int, city: City)
    case web(id: Int)
    case poll(id: Int, votes: Int)
    case shelf(id: Int)

    var id: Int {
        switch self {
        case .text(let id), .map(let id, _), .web(let id), .poll(let id, _), .shelf(let id): id
        }
    }

    static func make() -> [HostedRow] {
        (0..<60).map { i in
            switch i % 6 {
            case 1: .map(id: i, city: City.all[(i / 6) % City.all.count])
            case 2: .poll(id: i, votes: i * 3)
            case 3: .web(id: i)
            case 5: .shelf(id: i)
            default: .text(id: i)
            }
        }
    }
}

// MARK: - Hosted content

private struct MapContent: HostedViewContent {
    let city: City

    @MainActor func makeView() -> UIView {
        let map = MKMapView()
        _ = update(map)
        return map
    }

    @MainActor func update(_ view: UIView) -> Bool {
        guard let map = view as? MKMapView else { return false }
        map.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: city.lat, longitude: city.lon),
            latitudinalMeters: 20_000, longitudinalMeters: 20_000), animated: false)
        return true
    }
}

private struct WebContent: HostedViewContent {
    let post: Int

    @MainActor func makeView() -> UIView {
        let web = WKWebView()
        let paragraphs = (1...30).map { "<p>Paragraph \($0) of post \(post). Scroll me inside the card; at my edge the feed takes over.</p>" }
        web.loadHTMLString("""
            <html><head><meta name="viewport" content="width=device-width"></head>
            <body style="font: -apple-system-body; padding: 12px">\(paragraphs.joined())</body></html>
            """, baseURL: nil)
        return web
    }
}

/// Hashable/Sendable wrapper; the interactive state lives in `PollBody`.
private struct PollCard: View, Hashable, Sendable {
    let post: Int
    let votes: Int
    var body: some View { PollBody(post: post, votes: votes) }
}

private struct PollBody: View {
    let post: Int
    let votes: Int
    @State private var showsSheet = false
    @State private var picked: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SwiftUI poll #\(post)").font(.headline)
            HStack {
                ForEach(0..<3) { option in
                    Button("Option \(option + 1)") { picked = option }
                        .buttonStyle(.bordered)
                        .tint(picked == option ? .blue : .gray)
                }
            }
            Button("Details (\(votes) votes)") { showsSheet = true }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemBackground))
        .sheet(isPresented: $showsSheet) {
            Text("Poll #\(post): \(votes) votes").font(.title2).presentationDetents([.medium])
        }
    }
}

// MARK: - Feed

private struct HostedViewsFeed: View {
    let environment: RenderEnvironment
    let toast: @MainActor (String) -> Void
    @State private var rows = HostedRow.make()

    var body: some View {
        AsyncFeed(items: rows, environment: environment) { row in HostedRowCell(row: row) }
            .onTap { row, _ in toast("tap: row \(row.id)") }
            .onLongPress { row, _, _ in toast("long press: row \(row.id)") }
    }
}

private struct HostedRowCell: RenderView {
    let row: HostedRow
    private static let headline = VFontDescriptor(size: 17, weight: VFontDescriptor.boldWeight)

    var renderBody: VStackNode {
        VStackNode(alignment: .leading, spacing: 8) {
            switch row {
            case .text(let id):
                TextNode("Post \(id): plain text between hosted views. Long press here selects text.", font: .body)
                    .padding(12)
            case .map(let id, let city):
                TextNode("Post \(id): map of \(city.name)", font: Self.headline).padding(12)
                HostingNode(MapContent(city: city), height: 220)
            case .web(let id):
                TextNode("Post \(id): web page with its own scrolling", font: Self.headline).padding(12)
                HostingNode(WebContent(post: id), height: 300).verticalScroll(.inner)
            case .poll(let id, let votes):
                HostingNode(swiftUI: PollCard(post: id, votes: votes), height: 140)
            case .shelf(let id):
                TextNode("Post \(id): shelf of maps", font: Self.headline).padding(12)
                ShelfNode(items: City.all, id: \.name) { city in
                    HostingNode(MapContent(city: city), height: 120)
                    TextNode(city.name, font: VFontDescriptor(size: 12, weight: VFontDescriptor.regularWeight))
                }
                .shelfHeight(150)
                .cardWidth(160)
            }
        }
    }
}
