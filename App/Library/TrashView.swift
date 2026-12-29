import SwiftUI

@MainActor struct TrashView: View {
    @ObservedObject var model: AppModel
    @State private var deleting: Book?
    var body: some View {
        NavigationStack {
            Group {
              if !model.books.contains(where: \.trashed) { LVEmptyState(title: "trash_empty", icon: "trash") }
              else { LVList {
                ForEach(model.books.filter(\.trashed)) { book in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(book.title)
                        HStack {
                            Button("restore") { model.move(book, trash: false) }
                            Spacer()
                            Button("delete_permanently", role: .destructive) { deleting = book }
                        }.buttonStyle(.bordered).disabled(model.busy)
                    }.padding(.vertical, 4)
                }
              } }
            }.lvPage().navigationTitle("trash")
        }.lvConfirmationDialog("delete_confirm", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("delete_permanently", role: .destructive) { if let book = deleting { model.delete(book) }; deleting = nil }
            Button("cancel", role: .cancel) { deleting = nil }
        }
    }
}
