// RillStreamBackend.swift

import RillUI
import SwiftUI
import UIKit

@MainActor
final class RillStreamBackend: MarkdownStreamBackend {
    let label = "Rill"
    private let store = RillStreamStore()

    func makeViewController() -> UIViewController {
        UIHostingController(rootView: RillStreamFeedView(store: store))
    }

    func addUserMessage(_ text: String) { store.addUserMessage(text) }
    func beginAssistantMessage() { store.beginAssistantMessage() }
    func append(_ token: String) { store.append(token) }
    func endAssistantMessage() {}
}

@MainActor
private final class RillStreamStore: ObservableObject {
    enum Content {
        case user(String)
        case assistant(MarkdownSource)
    }

    struct Message: Identifiable {
        let id: Int
        let content: Content
    }

    @Published private(set) var messages: [Message] = []
    private var activeSource: MarkdownSource?

    func addUserMessage(_ text: String) {
        messages.append(Message(id: messages.count, content: .user(text)))
    }

    func beginAssistantMessage() {
        let source = MarkdownSource()
        activeSource = source
        messages.append(Message(id: messages.count, content: .assistant(source)))
    }

    func append(_ token: String) {
        activeSource?.append(token)
    }
}

private struct RillStreamFeedView: View {
    @ObservedObject var store: RillStreamStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(store.messages) { message in
                    switch message.content {
                    case .user(let text):
                        Text(text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .assistant(let source):
                        StreamingMarkdownView(source)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
    }
}
