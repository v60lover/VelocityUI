// SwiftStreamingMarkdownBackend.swift

import SwiftStreamingMarkdown
import SwiftUI
import UIKit

@MainActor
final class SwiftStreamingMarkdownBackend: MarkdownStreamBackend {
    let label = "SwiftStreamingMarkdown"
    private let store = SSMStore()

    func makeViewController() -> UIViewController {
        UIHostingController(rootView: SSMFeedView(store: store))
    }

    func addUserMessage(_ text: String) { store.addUserMessage(text) }
    func beginAssistantMessage() { store.beginAssistantMessage() }
    func append(_ token: String) { store.append(token) }
    func endAssistantMessage() { store.endAssistantMessage() }
}

/// The library wants full snapshots, not deltas — this accumulates tokens and yields the whole
/// text so far. `.bufferingNewest(1)` because a newer snapshot fully supersedes an unread one.
private final class SnapshotSource: StreamedMarkdownSource, @unchecked Sendable {
    let text: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private var accumulated = ""

    init() {
        (text, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
    }

    func append(_ token: String) {
        accumulated += token
        continuation.yield(accumulated)
    }

    func finish() { continuation.finish() }
}

@MainActor
private final class SSMStore: ObservableObject {
    enum Content {
        case user(String)
        case assistant(SnapshotSource)
    }

    struct Message: Identifiable {
        let id: Int
        let content: Content
    }

    @Published private(set) var messages: [Message] = []
    private var activeSource: SnapshotSource?

    func addUserMessage(_ text: String) {
        messages.append(Message(id: messages.count, content: .user(text)))
    }

    func beginAssistantMessage() {
        let source = SnapshotSource()
        activeSource = source
        messages.append(Message(id: messages.count, content: .assistant(source)))
    }

    func append(_ token: String) { activeSource?.append(token) }

    func endAssistantMessage() {
        activeSource?.finish()
        activeSource = nil
    }
}

private struct SSMFeedView: View {
    @ObservedObject var store: SSMStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(store.messages) { message in
                    switch message.content {
                    case .user(let text):
                        Text(text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .assistant(let source):
                        StreamedMarkdownView(source: source)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
    }
}
