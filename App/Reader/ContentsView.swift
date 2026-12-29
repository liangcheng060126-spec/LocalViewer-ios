import SwiftUI

@MainActor struct ContentsView: View {
    @Environment(\.themeTokens) private var theme
    @ObservedObject var session: ReaderSession
    @Environment(\.lvDismiss) private var dismiss
    @State private var search = ""
    private var entries: [ContentsEntry] {
        let contents = session.contents.isEmpty ? (0..<session.pageCount).map { ContentsEntry(id: $0, title: "\($0 + 1)", depth: 0, offset: 0, page: $0) } : session.contents.filter { !($0.page == 0 && $0.title == session.book.sourceName) }
        return search.isEmpty ? contents : contents.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }
    private var currentID: Int? {
        session.contents.filter { $0.page <= session.page }.max { a, b in a.page < b.page || (a.page == b.page && a.id < b.id) }?.id
    }
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                LVList {
                    Button(session.book.sourceName) { select(0) }.font(.headline)
                    ForEach(entries) { entry in
                        Button { select(entry.page) } label: {
                            HStack {
                                Text(entry.title).padding(.leading, CGFloat(min(6, entry.depth) * 12))
                                Spacer()
                                Text("\(entry.page + 1)").font(.caption.monospacedDigit()).foregroundColor(theme.onSurfaceVariant)
                                if entry.id == currentID { Image(systemName: "checkmark") }
                            }
                        }.id(entry.id)
                    }
                }.onAppear { if let id = currentID { proxy.scrollTo(id, anchor: .center) } }
            }.safeAreaInset(edge: .top, spacing: 0) {
                LVCapsuleSearchBar("contents", query: $search, prompt: "search_contents") { Image(systemName: "magnifyingglass") } trailing: { Button("done") { dismiss() }.font(.system(size: 14)) }
            }
                .navigationTitle("contents").toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("done") { dismiss() } } }
        }
    }
    private func select(_ page: Int) { session.jump(page); dismiss() }
}
