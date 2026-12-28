import SwiftUI

// Compatibility entry for existing previews/integrations; all navigation is
// owned by the four-stack shell. There is no second, divergent tab hierarchy.
@MainActor struct LibraryView: View {
    @ObservedObject var model: AppModel
    var body: some View { AppShell(model: model) }
}
