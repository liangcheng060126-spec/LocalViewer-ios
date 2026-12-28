import Foundation

enum TransferState: String, Codable, CaseIterable {
    case queued, running, paused, failed, completed, cancelled
    var terminal: Bool { self == .completed || self == .cancelled }
}
enum TransferEvent { case start, pause, resume, fail, complete, cancel, retry }
enum TransferRules {
    static func restoredState(_ state: TransferState) -> TransferState { state.terminal ? state : .paused }
    static func applying(_ event: TransferEvent, to state: TransferState) throws -> TransferState {
        switch (state, event) {
        case (.queued, .start): return .running
        case (.queued, .pause), (.running, .pause): return .paused
        case (.paused, .resume), (.failed, .retry): return .queued
        case (.running, .fail): return .failed
        case (.running, .complete): return .completed
        case (.queued, .cancel), (.running, .cancel), (.paused, .cancel), (.failed, .cancel): return .cancelled
        default: throw NetworkFailure.conflict
        }
    }
    static func mayStart(source: UUID, running: [UUID], sourceLimit: Int, globalLimit: Int = 4) -> Bool {
        running.count < max(1, globalLimit) && running.filter { $0 == source }.count < min(8, max(1, sourceLimit))
    }
    static func requiresConfirmation(_ entry: RemoteEntry) -> Bool {
        entry.size <= 0 || entry.size > (entry.kind == .archive ? 128 : 100) * 1024 * 1024
    }
    static func safeFilename(_ name: String, fallback: String) -> String {
        let value = name.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        return value.isEmpty || value == "." || value == ".." || value.contains("\\") || value.contains("\0") || value.utf8.count > 240 ? fallback : value.replacingOccurrences(of: ":", with: "_")
    }
    static func uploadStagingPath(_ path: String, operationID: UUID) throws -> String {
        let value = try ResourceLocation.normalized(path)
        guard !value.isEmpty else { throw NetworkFailure.invalidAddress }
        let parent = value.split(separator: "/").dropLast().joined(separator: "/")
        return [parent, ".localviewer-upload-" + operationID.uuidString].filter { !$0.isEmpty }.joined(separator: "/")
    }
}
