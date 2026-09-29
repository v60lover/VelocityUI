// MarkdownStreamBackend.swift

import UIKit

/// One third-party streaming-markdown library, adapted to the transcript the full stress
/// scenario drives. The scenario only knows this surface; each library owns its own rendering.
@MainActor
protocol MarkdownStreamBackend: AnyObject {
    /// Short library name — used in the screen title, the HUD label and `[cost]`/`[memory]` logs.
    var label: String { get }
    func makeViewController() -> UIViewController
    func addUserMessage(_ text: String)
    func beginAssistantMessage()
    /// Appends one token (a delta, not a snapshot) to the active assistant message.
    func append(_ token: String)
    func endAssistantMessage()
}

/// Vertical transcript for UIKit-based libraries: a scroll view holding a stack of message views.
@MainActor
final class UIKitTranscriptViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 8
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -16),
        ])
    }

    func appendMessageView(_ messageView: UIView) {
        stack.addArrangedSubview(messageView)
    }

    func appendUserLabel(_ text: String) {
        let label = UILabel()
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .body)
        label.text = text
        stack.addArrangedSubview(label)
    }
}
