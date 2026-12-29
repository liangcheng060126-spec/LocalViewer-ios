import SwiftUI
import UIKit

@MainActor struct DiagnosticsView: View {
    @ObservedObject var service: DiagnosticsService
    let store: LibraryStore
    @State private var copied = false
    var body: some View {
        LVList {
            Text("diagnostics_privacy").font(.caption)
            LVPrimaryPillButton(title: "run_copy_report", icon: "play") {
                Task {
                    if let report = await service.run(store: store), !Task.isCancelled, UIApplication.shared.applicationState == .active, let text = try? report.markdown() {
                        UIPasteboard.general.string = text; copied = true
                    }
                }
            }.disabled(service.running)
            if service.running { ProgressView("running") }
            if copied { Text("copied").foregroundColor(.secondary) }
            if let report = service.report {
                ForEach(Probe.allCases, id: \.rawValue) { probe in
                    HStack { Text(LocalizedStringKey("probe_" + probe.rawValue)); Spacer(); Text(LocalizedStringKey("status_" + (report.probes[probe.rawValue] ?? .untested).rawValue)).foregroundColor(.secondary) }
                }
            }
            Text("gestures_untested").font(.caption).foregroundColor(.secondary)
        }.navigationTitle("diagnostics")
    }
}
