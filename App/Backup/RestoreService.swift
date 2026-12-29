import Foundation

@MainActor enum RestoreService {
    private static let keyID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static func recoverAtLaunch() -> Bool {
        do {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            guard FileManager.default.fileExists(atPath: root.appendingPathComponent(RestoreTransaction.journalName).path) else { return true }
            let vault = CredentialStore()
            guard let key = Data(base64Encoded: try vault.read(keyID, .restoreKey)), key.count == 32 else { return false }
            try RestoreTransaction.recover(root: root, key: key) { try restorePrivate($0, vault: vault) }
            return true
        } catch { return false }
    }
    private static func restorePrivate(_ snapshot: RestoreSnapshot, vault: CredentialStore) throws {
        try BackupPreferences.apply(snapshot.preferences, defaults: .standard, replace: true)
        for record in snapshot.credentials { try vault.save(SourceCredentials(username: record.username, password: record.password, token: record.token), id: record.sourceID) }
        // Flush the local preferences before removing the crash-recovery journal.
        guard UserDefaults.standard.synchronize() else { throw BackupFailure.rollback }
    }
    static func apply(_ incoming: BackupPayload, mode: RestoreMode, model: AppModel) async throws {
        guard !model.busy, model.selectedReader == nil, model.preview == nil,
              let store = model.store, let index = model.index else { throw BackupFailure.conflict }
        try BackupValidation.validate(incoming, encrypted: true)
        // Reject conflicts against the current library before stopping sessions or
        // changing any persistent participant, then re-plan under the write freeze.
        let previewed = try RestorePlan.make(current: await BackupService.capture(model, credentials: false), incoming: incoming, mode: mode)
        if previewed.catalog.privacyPolicy.appLock, !PrivacyController.canLock { throw BackupFailure.unsupported }
        model.setMaintenance(true)
        await model.network.quiesceForRestore()
        model.playback.beginMaintenance()
        await store.freeze(true); await index.freeze(true)
        do {
            let current = try await BackupService.capture(model, credentials: false)
            var planned = try RestorePlan.make(current: current, incoming: incoming, mode: mode)
            let ids = Set(current.networkSources.map(\.id)).union(planned.networkSources.map(\.id))
            let vault = model.network.credentials
            let oldCredentials = try ids.map { id -> BackupCredential in
                let credential = try vault.load(id)
                return BackupCredential(sourceID: id, username: credential.username, password: credential.password, token: credential.token)
            }
            let root = store.root
            let snapshot = try RestoreTransaction.snapshot(root: root, preferences: current.preferences, credentials: oldCredentials)
            // Restored alternate endpoints need fresh explicit approval on this device.
            if incoming.selection.sources {
                let restored = Set(incoming.networkSources.map(\.id))
                for i in planned.networkSources.indices where restored.contains(planned.networkSources[i].id) {
                    planned.networkSources[i].alternate = nil
                    planned.networkSources[i].revision += 1; planned.networkSources[i].accountReference = UUID()
                }
            }
            let key = try BackupCrypto.random(32)
            try vault.write(key.base64EncodedString(), id: keyID, field: .restoreKey)
            let files = try RestoreTransaction.files(planned)
            try RestoreTransaction.commit(root: root, files: files, snapshot: snapshot, key: key, applyPrivate: {
                if incoming.selection.settings { try BackupPreferences.apply(planned.preferences, defaults: .standard, replace: true) }
                for id in ids {
                    let source = planned.networkSources.first { $0.id == id }
                    let previous = current.networkSources.first { $0.id == id }
                    let restored = incoming.selection.credentials ? incoming.credentials.first { $0.sourceID == id } : nil
                    // Compare the archive's original account generation before the
                    // restored provider receives its fresh local generation above.
                    let scope = incoming.selection.sources ? incoming.networkSources.first(where: { $0.id == id }) ?? source : source
                    let mayKeep = source != nil && scope.map { previous?.sharesCredentialScope(with: $0) == true } == true
                    let kept = mayKeep ? oldCredentials.first { $0.sourceID == id } : nil
                    let credential = restored ?? kept
                    try vault.save(SourceCredentials(username: credential?.username ?? "", password: credential?.password ?? "", token: credential?.token ?? ""), id: id)
                }
                guard UserDefaults.standard.synchronize() else { throw BackupFailure.invalid }
            }, restorePrivate: { try restorePrivate($0, vault: vault) }, retainJournal: true)
            do {
                try await reload(model)
                try FileManager.default.removeItem(at: root.appendingPathComponent(RestoreTransaction.journalName))
            } catch {
                do { try RestoreTransaction.recover(root: root, key: key) { try restorePrivate($0, vault: vault) } }
                catch { throw BackupFailure.rollback }
                throw BackupFailure.invalid
            }
            await store.freeze(false); await index.freeze(false); model.network.endMaintenance(); model.playback.endMaintenance(); model.setMaintenance(false)
            await model.refresh()
        } catch {
            // If rollback itself failed, retain the encrypted journal and freeze all
            // writes. Startup retries recovery before opening any store.
            if case BackupFailure.rollback = error { model.errorKey = "backup_recovery_required"; throw error }
            do { try await reload(model) }
            catch { model.errorKey = "backup_recovery_required"; throw BackupFailure.rollback }
            await store.freeze(false); await index.freeze(false); model.network.endMaintenance(); model.playback.endMaintenance(); model.setMaintenance(false); await model.refresh()
            throw error
        }
    }
    private static func reload(_ model: AppModel) async throws {
        try await model.store?.reload(); try await model.index?.reload()
        try model.network.reloadAfterRestore(); try model.playback.playlists.reload()
        try model.preferences.reload(); model.playback.preferences.reload(); model.theme.reload()
        model.playback.reloadQueue()
    }
}
