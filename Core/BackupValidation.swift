import Foundation

enum BackupValidation {
    static func progress(_ value: ReadingProgress) throws {
        guard (0...Int(Int32.max)).contains(value.realPage), value.pageFraction.isFinite, (0...1).contains(value.pageFraction),
              value.chapterIndex.map({ (0...50_000).contains($0) }) ?? true,
              value.characterOffset.map({ (0...64 * 1024 * 1024).contains($0) }) ?? true,
              value.chapterOffset.map({ (0...64 * 1024 * 1024).contains($0) }) ?? true,
              (value.chapterID?.utf8.count ?? 0) <= 4096 else { throw BackupFailure.invalid }
    }
    static func resource(_ id: ResourceID) throws {
        guard id.objectID.utf8.count <= 8192, !id.objectID.contains("\0"),
              !id.objectID.contains("://") else { throw BackupFailure.invalid }
        if id.objectID.hasPrefix("gallery:") { _ = try GalleryRules.parse(id) }
        if id.sourceID == ResourceID.importedSource {
            if id.objectID.isEmpty { return } // The application's own library root.
            let pieces = id.objectID.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            guard UUID(uuidString: String(pieces[0])) != nil else { throw BackupFailure.invalid }
            if pieces.count == 2 {
                let member = String(pieces[1])
                guard !member.isEmpty else { throw BackupFailure.invalid }
                _ = try ResourceLocation.normalized(member)
            }
        }
    }
    static func item(_ value: MediaItem) throws {
        try resource(value.id)
        if value.sourceKind == .imported {
            let leaf = value.location.relativePath
            guard !leaf.isEmpty, leaf != ".", leaf != "..", !leaf.contains("/"), !leaf.contains("\\"), !leaf.contains("\0"), leaf.utf8.count <= 1024 else { throw BackupFailure.invalid }
        } else { try path(value.location.relativePath, server: [.plex, .emby, .jellyfin, .navidrome].contains(value.sourceKind)) }
        if let member = value.location.archiveMember { _ = try ResourceLocation.normalized(member) }
        guard value.size >= 0, value.title.utf8.count <= 16384, value.modified.timeIntervalSince1970.isFinite,
              value.capabilities.rawValue & ~UInt32(0x1FF) == 0 else { throw BackupFailure.invalid }
        if value.sourceKind == .imported {
            guard value.id.sourceID == ResourceID.importedSource,
                  value.book.map({ $0.id.uuidString == value.id.objectID }) ?? true else { throw BackupFailure.invalid }
        } else {
            guard value.id.sourceID != ResourceID.importedSource,
                  value.capabilities.intersection([.upload, .rename, .trash, .restore, .delete]).isEmpty else { throw BackupFailure.invalid }
        }
        if let book = value.book { try books([book]) }
    }
    static func path(_ value: String, server: Bool) throws {
        guard value.utf8.count <= 8192,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw BackupFailure.invalid }
        let relative = server && value.hasPrefix("/") ? String(value.dropFirst()) : value
        _ = try ResourceLocation.normalized(relative)
    }
    static func books(_ values: [Book]) throws {
        guard values.count <= 200_000, try LibraryIndex.validated(values) == values else { throw BackupFailure.invalid }
        for value in values {
            try progress(value.progress)
            guard value.pageCount <= Int(Int32.max), value.title.utf8.count <= 16384, value.sourceName.utf8.count <= 1024,
                  value.fingerprint.utf8.count <= 4096, value.imported.timeIntervalSince1970.isFinite,
                  value.lastRead?.timeIntervalSince1970.isFinite ?? true, (value.byteCount ?? 0) >= 0 else { throw BackupFailure.invalid }
        }
    }
    static func entries(_ values: [PlaybackEntry]) throws {
        guard values.count <= 20_000, Set(values.map(\.id)).count == values.count else { throw BackupFailure.invalid }
        for entry in values {
            try item(entry.item)
            guard !entry.id.isEmpty, entry.id.utf8.count <= 16384,
                  (0...MusicQueue.maximumMilliseconds).contains(entry.startMilliseconds),
                  entry.endMilliseconds.map({ $0 > entry.startMilliseconds && $0 <= MusicQueue.maximumMilliseconds }) ?? true else { throw BackupFailure.invalid }
        }
    }
    static func validate(_ value: BackupPayload, encrypted: Bool) throws {
        guard !value.selection.credentials || encrypted else { throw BackupFailure.invalid }
        guard value.schemaVersion == 1, value.catalog.schema == 1, value.exportedAt.timeIntervalSince1970.isFinite else { throw BackupFailure.unsupported }
        try BackupPreferences.validate(value.preferences); try books(value.books)
        try ReaderModeProgressStore.validate(value.readerModeProgress)
        // Reject malformed fields rather than relying on the live catalog's clamping.
        guard try value.catalog.validated() == value.catalog,
              value.networkSources.count <= 1024, Set(value.networkSources.map(\.id)).count == value.networkSources.count,
              value.catalog.sources.allSatisfy({ $0.bookmark.isEmpty }),
              value.playlists.count <= 256, Set(value.playlists.map(\.id)).count == value.playlists.count,
              value.catalog.folders.count <= 50_000,
              (0...0x1FF).contains(value.catalog.historyPolicy.enabledMask),
              (0...0x1FF).contains(value.catalog.historyPolicy.defaultMask),
              (value.catalog.historyPolicy.excludedSourceIDs?.count ?? 0) <= 2048,
              Set(value.catalog.historyPolicy.excludedSourceIDs ?? []).count == (value.catalog.historyPolicy.excludedSourceIDs?.count ?? 0),
              [0, 60, 300].contains(value.catalog.privacyPolicy.unlockDelaySeconds) else { throw BackupFailure.invalid }
        let sourceIDs = Set(value.networkSources.map(\.id))
        guard !sourceIDs.contains(ResourceID.importedSource), sourceIDs.isDisjoint(with: value.catalog.sources.map(\.id)) else { throw BackupFailure.invalid }
        for source in value.networkSources {
            _ = try source.validated()
            guard source.revision < Int(Int32.max), source.share.utf8.count <= 1024, source.domain.utf8.count <= 1024,
                  !source.address.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw BackupFailure.invalid }
            if let alternate = source.alternate {
                guard alternate.permits(source, observedID: source.serverID ?? "") else { throw BackupFailure.invalid }
                var candidate = source; candidate.address = alternate.address; _ = try candidate.validated()
            }
        }
        func gallerySource(_ id: ResourceID) throws {
            guard id.objectID.hasPrefix("gallery:") else { return }
            let key = try GalleryRules.parse(id)
            if let source = value.networkSources.first(where: { $0.id == id.sourceID }) { guard source.kind == key.kind else { throw BackupFailure.invalid } }
            if value.catalog.sources.contains(where: { $0.id == id.sourceID }) { guard key.kind == .files else { throw BackupFailure.invalid } }
        }
        for entry in value.catalog.history { try resource(entry.id); try gallerySource(entry.id); guard entry.date.timeIntervalSince1970.isFinite else { throw BackupFailure.invalid } }
        for id in value.catalog.favorites { try resource(id) }
        for entry in value.catalog.progress {
            try resource(entry.id); try gallerySource(entry.id); try progress(entry.progress.reading)
            if entry.id.objectID.hasPrefix("gallery:") {
                guard entry.progress.pageCount > 0, entry.progress.reading.realPage < entry.progress.pageCount else { throw BackupFailure.invalid }
            }
            guard (0...Int(Int32.max)).contains(entry.progress.pageCount),
                  entry.progress.playbackMilliseconds.map({ (0...MusicQueue.maximumMilliseconds).contains($0) }) ?? true,
                  entry.progress.durationMilliseconds.map({ (0...MusicQueue.maximumMilliseconds).contains($0) }) ?? true else { throw BackupFailure.invalid }
        }
        for (key, folder) in value.catalog.folders {
            try FolderPreferences.validateKey(key)
            guard (50...200).contains(folder.cellWidth),
                  folder.descending.keys.allSatisfy({ SortField(rawValue: $0) != nil }) else { throw BackupFailure.invalid }
        }
        guard value.catalog.searches.allSatisfy({ $0.count <= 256 && !$0.contains("\0") }) else { throw BackupFailure.invalid }
        for item in value.catalog.externalItems + value.networkLinks { try self.item(item) }
        guard value.networkLinks.count <= 200_000, Set(value.networkLinks.map(\.id)).count == value.networkLinks.count,
              value.networkLinks.allSatisfy({ link in value.networkSources.contains { $0.id == link.id.sourceID && $0.kind == link.sourceKind } }), value.remotePlayback.count <= 20_000 else { throw BackupFailure.invalid }
        var remoteIDs = Set<ResourceID>()
        for record in value.remotePlayback {
            guard sourceIDs.contains(record.sourceID), record.size >= 0,
                  remoteIDs.insert(ResourceID(sourceID: record.sourceID, objectID: record.id)).inserted else { throw BackupFailure.invalid }
            try resource(ResourceID(sourceID: record.sourceID, objectID: record.id))
            let source = value.networkSources.first { $0.id == record.sourceID }
            try path(record.path, server: [.plex, .emby, .jellyfin, .navidrome].contains(source?.kind ?? .files))
            _ = try RemotePlaybackDescriptor(record.entry, sourceID: record.sourceID)
            if let cover = record.coverReference { try path(cover, server: true) }
        }
        for playlist in value.playlists {
            guard !playlist.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, playlist.name.count <= 200 else { throw BackupFailure.invalid }
            try entries(playlist.entries)
        }
        _ = try value.queue.validated(); try entries(value.queue.entries)
        guard value.credentials.isEmpty || (encrypted && value.selection.credentials && value.selection.sources),
              Set(value.credentials.map(\.sourceID)).count == value.credentials.count else { throw BackupFailure.invalid }
        for credential in value.credentials {
            guard sourceIDs.contains(credential.sourceID), [credential.username, credential.password, credential.token].allSatisfy({ $0.utf8.count <= 65536 && !$0.contains("\0") }) else { throw BackupFailure.invalid }
        }
        // Partition claims are binding, including malicious hand-authored plaintext archives.
        guard value.selected(value.selection) == value else { throw BackupFailure.invalid }
    }
}
