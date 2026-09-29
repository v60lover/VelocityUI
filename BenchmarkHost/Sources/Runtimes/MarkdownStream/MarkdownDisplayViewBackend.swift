// MarkdownDisplayViewBackend.swift

import MarkdownDisplayView
import UIKit

@MainActor
final class MarkdownDisplayViewBackend: MarkdownStreamBackend {
    let label = "MarkdownDisplayView"
    private let transcript = UIKitTranscriptViewController()
    private var active: MarkdownViewTextKit?

    func makeViewController() -> UIViewController { transcript }

    func addUserMessage(_ text: String) { transcript.appendUserLabel(text) }

    func beginAssistantMessage() {
        let view = MarkdownViewTextKit()
        transcript.appendMessageView(view)
        view.beginRealStreaming(autoScrollBottom: false)
        active = view
    }

    func append(_ token: String) { active?.appendStreamData(token) }

    func endAssistantMessage() {
        active?.endRealStreaming()
        active = nil
    }
}
