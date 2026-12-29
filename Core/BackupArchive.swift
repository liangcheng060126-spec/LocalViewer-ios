import Foundation

struct BackupSelection: Codable, Equatable {
    var settings = true
    var library = true
    var history = false
    var progress = true
    var favorites = true
    var sources = true
    var music = true
    var credentials = false
}
struct BackupCredential: Codable, Equatable {
    var sourceID: UUID
    var username: String
    var password: String
    var token: String
}
struct SavedMusicPlaylist: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var entries: [PlaybackEntry]
}
struct BackupPayload: Codable, Equatable {
    var schemaVersion = 1
    var exportedAt = Date()
    var selection = BackupSelection()
    var preferences: [String: BackupPreference] = [:]
    var books: [Book] = []
    var catalog = CatalogSnapshot()
    var networkSources: [NetworkSource] = []
    var networkLinks: [MediaItem] = []
    var remotePlayback: [RemotePlaybackDescriptor] = []
    var playlists: [SavedMusicPlaylist] = []
    var queue = MusicQueue()
    var credentials: [BackupCredential] = []
    var readerModeProgress: [String: ReadingProgress] = [:]
    func selected(_ options: BackupSelection) -> BackupPayload {
        var next = self; next.selection = options
        if options.progress {
            var positions: [ResourceID: Int] = [:]
            for (index, entry) in next.catalog.progress.enumerated() { positions[entry.id] = index }
            for book in books {
                let id = ResourceID.imported(book.id)
                if let index = positions[id] {
                    next.catalog.progress[index].progress.reading = book.progress
                    next.catalog.progress[index].progress.pageCount = book.pageCount
                } else {
                    positions[id] = next.catalog.progress.count
                    next.catalog.progress.append(CatalogProgress(id: id, progress: MediaProgress(reading: book.progress, pageCount: book.pageCount)))
                }
            }
        }
        if !options.settings { next.preferences = [:]; next.catalog.historyPolicy = HistoryPolicy(); next.catalog.privacy = PrivacyPolicy() }
        if !options.library { next.books = []; next.catalog.externalItems = []; next.catalog.folders = [:]; next.networkLinks = [] }
        if !options.sources { next.catalog.sources = []; next.catalog.externalItems = []; next.networkSources = []; next.networkLinks = []; next.remotePlayback = []; next.credentials = [] }
        // Security-scoped bookmarks are device-bound capabilities, never portable grants.
        next.catalog.sources = next.catalog.sources.map { source in var source = source; source.bookmark = Data(); source.availability = .revoked; return source }
        if !options.history { next.catalog.history = []; next.catalog.searches = []; next.remotePlayback = [] }
        if !options.progress {
            next.catalog.progress = []
            next.readerModeProgress = [:]
        }
        if !options.favorites { next.catalog.favorites = [] }
        if !options.music { next.playlists = []; next.queue = MusicQueue() }
        func scrub(_ book: Book) -> Book {
            var book = book
            if !options.history { book.lastRead = nil }
            if !options.progress { book.progress = ReadingProgress() }
            return book
        }
        func scrubItem(_ item: MediaItem) -> MediaItem { var item = item; item.book = item.book.map(scrub); return item }
        func scrubEntry(_ entry: PlaybackEntry) -> PlaybackEntry { var entry = entry; entry.item = scrubItem(entry.item); return entry }
        next.books = next.books.map(scrub)
        next.catalog.externalItems = next.catalog.externalItems.map(scrubItem)
        next.networkLinks = next.networkLinks.map(scrubItem)
        next.playlists = next.playlists.map { var list = $0; list.entries = list.entries.map(scrubEntry); return list }
        next.queue.mapEntries(scrubEntry)
        if !options.credentials { next.credentials = [] }
        return next
    }
}
enum BackupArchive {
    static let maximumBytes = 64 * 1024 * 1024
    static let chunkBytes = 256 * 1024
    static let magic = Data([0x4C, 0x56, 0x49, 0x4F, 0x53, 0x42, 0x4B, 0x01])
    // Header = magic + mode(0=JSON,1=PBKDF2/AES-GCM) + salt(16) + rounds(4 BE).
    static func encode(_ payload: BackupPayload, password: String? = nil) throws -> Data {
        let payload = payload.selected(payload.selection)
        try BackupValidation.validate(payload, encrypted: password != nil)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let json = try encoder.encode(payload)
        guard json.count <= maximumBytes - 16 * 1024 else { throw BackupFailure.tooLarge }
        var header = magic + Data([password == nil ? 0 : 1])
        let salt = try password == nil ? Data(repeating: 0, count: 16) : BackupCrypto.random(16)
        header += salt
        let rounds = password == nil ? 0 : BackupCrypto.rounds
        header += Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: rounds >> ($0 * 8)) })
        if let password = password {
            let key = try BackupCrypto.derive(password, salt: salt)
            var archive = header, index = 0
            for start in stride(from: 0, to: json.count, by: chunkBytes) {
                let box = try BackupCrypto.seal(Data(json[start..<min(json.count, start + chunkBytes)]), key: key, aad: header + number(index) + Data([0]))
                archive += number(box.count); archive += box; index += 1
            }
            let end = try BackupCrypto.seal(Data(), key: key, aad: header + number(index) + Data([255]))
            archive += number(end.count); archive += end
            return archive
        }
        let plain = header + json
        return try plain + BackupCrypto.digest(plain)
    }
    private static func number(_ value: Int) -> Data { Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
    static func decode(_ bytes: Data, password: String? = nil) throws -> BackupPayload {
        guard bytes.count <= maximumBytes else { throw BackupFailure.tooLarge }
        guard bytes.count > 29, bytes.prefix(8) == magic else { throw BackupFailure.invalid }
        let header = Data(bytes.prefix(29)), mode = bytes[bytes.startIndex + 8]
        let salt = Data(header[9..<25])
        let rounds = header[25..<29].reduce(0) { ($0 << 8) | Int($1) }
        let body = Data(bytes.dropFirst(29)), json: Data
        switch mode {
        case 0:
            guard rounds == 0, salt == Data(repeating: 0, count: 16), body.count > 32,
                  try BackupCrypto.digest(Data(bytes.dropLast(32))) == bytes.suffix(32) else { throw BackupFailure.invalid }
            json = Data(body.dropLast(32))
        case 1:
            guard let password = password else { throw BackupFailure.password }
            let key = try BackupCrypto.derive(password, salt: salt, rounds: rounds)
            var offset = 0, index = 0, decoded = Data(), ended = false
            while offset < body.count {
                guard body.count - offset >= 4, index <= maximumBytes / chunkBytes else { throw BackupFailure.invalid }
                let size = body[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }; offset += 4
                guard (28...(chunkBytes + 28)).contains(size), size <= body.count - offset else { throw BackupFailure.invalid }
                let terminal = size == 28
                let part = try BackupCrypto.open(Data(body[offset..<(offset + size)]), key: key, aad: header + number(index) + Data([terminal ? 255 : 0]))
                offset += size; index += 1; decoded += part
                guard decoded.count <= maximumBytes - 16 * 1024 else { throw BackupFailure.tooLarge }
                if terminal { guard offset == body.count else { throw BackupFailure.invalid }; ended = true; break }
            }
            guard ended else { throw BackupFailure.invalid }; json = decoded
        default: throw BackupFailure.unsupported
        }
        try validateJSONDepth(json)
        let payload: BackupPayload
        do { payload = try JSONDecoder().decode(BackupPayload.self, from: json) } catch { throw BackupFailure.invalid }
        try BackupValidation.validate(payload, encrypted: mode == 1)
        return payload
    }
    private static func validateJSONDepth(_ data: Data) throws {
        var depth = 0, string = false, escaped = false
        for byte in data {
            if string {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { string = false }
            } else if byte == 34 { string = true }
            else if byte == 123 || byte == 91 { depth += 1; guard depth <= 64 else { throw BackupFailure.invalid } }
            else if byte == 125 || byte == 93 { depth -= 1; guard depth >= 0 else { throw BackupFailure.invalid } }
        }
        guard depth == 0, !string else { throw BackupFailure.invalid }
    }
    static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        guard try handle.seekToEnd() <= maximumBytes else { throw BackupFailure.tooLarge }
        try handle.seek(toOffset: 0)
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else { throw BackupFailure.tooLarge }; return data
    }
}
