// SearchScreen.swift

import SwiftUI

/// Hashtag search: trending tags while the field is empty, server matches while typing.
struct SearchScreen: View {
    let api: MastodonAPI
    let trending: [TrendingTag]
    let openTag: (String) -> Void

    @State private var query = ""
    @State private var results: [TrendingTag] = []
    @State private var isSearching = false
    @State private var failed = false
    @FocusState private var fieldFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Search")
                .font(.system(size: 28, weight: .bold))
                .padding(.horizontal, 16)
                .padding(.top, 8)
            field
            content
        }
        .background(Color.white)
        .task(id: trimmedQuery) { await search(trimmedQuery) }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color(white: 0.6))
            TextField("Search tags", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($fieldFocused)
                .onSubmit { if !trimmedQuery.isEmpty { openTag(trimmedQuery) } }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color(white: 0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 16))
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.95)))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var content: some View {
        let tags = trimmedQuery.isEmpty ? trending : results
        if !trimmedQuery.isEmpty, tags.isEmpty, !isSearching {
            ContentUnavailableView(
                failed ? "Search failed" : "No tags found",
                systemImage: failed ? "wifi.exclamationmark" : "number",
                description: Text(failed ? "Check the connection and try again." : "Try another word."))
        } else {
            List {
                Section {
                    ForEach(tags, id: \.name) { tag in
                        Button { openTag(tag.name) } label: { TagRow(tag: tag) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    if trimmedQuery.isEmpty {
                        Text("Trending").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                    }
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
            .overlay { if isSearching && tags.isEmpty { ProgressView() } }
        }
    }

    /// Runs on every query change; `.task(id:)` cancels the previous run, and the short sleep
    /// keeps typing from sending a request per keystroke.
    private func search(_ text: String) async {
        failed = false
        guard !text.isEmpty else {
            results = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let found = try await api.searchTags(text)
            guard !Task.isCancelled else { return }
            results = found
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            failed = true
        }
    }
}

private struct TagRow: View {
    let tag: TrendingTag

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "number")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color(white: 0.95)))
            VStack(alignment: .leading, spacing: 2) {
                Text(tag.name).font(.system(size: 15, weight: .semibold))
                if tag.recentUses > 0 {
                    Text("\(CountFormat.short(tag.recentUses)) posts this week")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.6))
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }
}
