import SwiftUI
import UIKit

@MainActor struct DiagnosticsView: View {
    @Environment(\.themeTokens) private var theme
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
            if copied { Text("copied").foregroundColor(theme.onSurfaceVariant) }
            if let report = service.report {
                ForEach(Probe.allCases, id: \.rawValue) { probe in
                    HStack { Text(LocalizedStringKey("probe_" + probe.rawValue)); Spacer(); Text(LocalizedStringKey("status_" + (report.probes[probe.rawValue] ?? .untested).rawValue)).foregroundColor(theme.onSurfaceVariant) }
                }
            }
            Text("gestures_untested").font(.caption).foregroundColor(theme.onSurfaceVariant)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                runtimeSection(RuntimeDiagnostics.shared.snapshot())
            }
        }.navigationTitle("diagnostics")
            .privacySensitive()
    }
    private func runtimeSection(_ report: RuntimeDiagnosticsReport) -> some View {
        LVSettingsGroupCard("runtime_diagnostics_title") {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: NSLocalizedString("runtime_diagnostics_count", comment: ""), report.eventCount))
                    .font(.headline).foregroundColor(theme.onSurface)
                Text("runtime_diagnostics_privacy").font(.caption).foregroundColor(theme.onSurfaceVariant)
                LVPrimaryPillButton(title: "diagnostics_copy_full", icon: "doc.on.doc") { copyFullReport() }
                    .disabled(service.running)
                Button("runtime_diagnostics_clear", role: .destructive) { RuntimeDiagnostics.shared.clear(); copied = false }
                if report.events.isEmpty { Text("runtime_diagnostics_empty").foregroundColor(theme.onSurfaceVariant) }
                ForEach(report.events.reversed(), id: \.seq) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "#\(event.seq) +\(event.elapsedMs)ms · \(event.subsystem.rawValue) / \(event.protocolKind.rawValue)")
                        Text(verbatim: "\(event.action.rawValue) / \(event.phase.rawValue) · \(event.outcome.rawValue) / \(event.failureCode.rawValue)")
                        Text(verbatim: "HTTP \(event.httpStatus.map(String.init) ?? "—") · OS \(event.osErrorCode.map(String.init) ?? "—") · \(event.hostClass.rawValue) / \(event.schemeClass.rawValue) / \(event.portClass.rawValue) · \(event.detailCode.rawValue)")
                    }.font(.caption.monospaced()).foregroundColor(theme.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                }
            }
        }
    }
    private func copyFullReport() {
        Task {
            let report: DiagnosticReport?
            if let existing = service.report { report = existing }
            else { report = await service.run(store: store) }
            guard let report = report, !Task.isCancelled, UIApplication.shared.applicationState == .active,
                  let text = try? RuntimeDiagnostics.shared.snapshot().markdown(offline: report) else { return }
            UIPasteboard.general.string = text; copied = true
        }
    }
}
