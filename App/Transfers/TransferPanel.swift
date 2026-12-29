import SwiftUI

@MainActor struct TransferPanel: View {
    @Environment(\.themeTokens) private var theme
    @ObservedObject var workspace: NetworkWorkspace
    @ObservedObject var center: TransferCenter
    var body: some View {
        LVList {
            ForEach(center.jobs) { job in
                VStack(alignment: .leading, spacing: 8) {
                    Label(job.entry.title, systemImage: job.direction == .download ? "arrow.down.circle" : "arrow.up.circle")
                    Text(LocalizedStringKey("transfer_state_" + job.state.rawValue)).font(.caption)
                    if job.total > 0 {
                        ProgressView(value: min(Double(job.bytes), Double(job.total)), total: Double(job.total))
                        Text(ByteCountFormatter.string(fromByteCount: job.bytes, countStyle: .file) + " / " + ByteCountFormatter.string(fromByteCount: job.total, countStyle: .file)).font(.caption.monospacedDigit())
                    }
                    if let error = job.error { Text(LocalizedStringKey(error.key)).font(.caption).foregroundColor(theme.onSurfaceVariant) }
                    HStack {
                        switch job.state {
                        case .queued, .running: Button("network_pause") { center.event(job.id, .pause) }; Button("cancel", role: .destructive) { center.event(job.id, .cancel) }
                        case .paused: Button("network_resume") { center.event(job.id, .resume) }; Button("cancel", role: .destructive) { center.event(job.id, .cancel) }
                        case .failed: Button("retry") { center.event(job.id, .retry) }; Button("delete", role: .destructive) { center.remove(job.id) }
                        case .completed:
                            if let book = job.book { Button("network_open_download") { if let model = workspace.model, let item = model.media.first(where: { $0.book?.id == book.id }) { model.open(item) } } }
                            Button("delete") { center.remove(job.id) }
                        case .cancelled: Button("delete") { center.remove(job.id) }
                        }
                    }.buttonStyle(.borderless)
                }.padding(.vertical, 4)
            }
            if center.jobs.isEmpty { Text("network_no_transfers") }
            if let error = workspace.failure { Text(LocalizedStringKey(error.key)).foregroundColor(theme.onSurfaceVariant) }
            Text("network_transfer_help").font(.footnote).foregroundColor(theme.onSurfaceVariant)
        }.navigationTitle("network_transfers")
    }
}
