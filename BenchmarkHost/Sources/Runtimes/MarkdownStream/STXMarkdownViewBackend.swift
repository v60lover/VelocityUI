// STXMarkdownViewBackend.swift

import STXMarkdownView
import UIKit

@MainActor
final class STXMarkdownViewBackend: MarkdownStreamBackend {
    let label = "STXMarkdownView"
    private let transcript = UIKitTranscriptViewController()
    private var active: STXMarkdownView.MarkdownView?
    private var accumulated = ""

    func makeViewController() -> UIViewController { transcript }

    func addUserMessage(_ text: String) { transcript.appendUserLabel(text) }

    func beginAssistantMessage() {
        let view = STXMarkdownView.MarkdownView()
        view.isScrollEnabled = false
        view.isStreaming = true
        accumulated = ""
        transcript.appendMessageView(view)
        active = view
    }

    /// The library takes the full text so far via `markdown`, not deltas.
    func append(_ token: String) {
        accumulated += token
        active?.markdown = accumulated
    }

    func endAssistantMessage() {
        active?.isStreaming = false
        active = nil
    }
}
