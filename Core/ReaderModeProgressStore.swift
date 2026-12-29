import Foundation

final class ReaderModeProgressStore {
    static let filename = "reader-mode-progress-v1.json"
    private let url: URL
    private(set) var values: [String: ReadingProgress]
    init(root: URL, defaults: UserDefaults) throws {
        url = root.appendingPathComponent(Self.filename)
        values = FileManager.default.fileExists(atPath: url.path) ? try JSONDecoder().decode([String: ReadingProgress].self, from: BackupArchive.read(url)) : [:]
        try Self.validate(values)
        var next = values, legacyKeys: [String] = []
        for (key, raw) in defaults.dictionaryRepresentation() where Self.accepts(key) {
            guard let data = raw as? Data else { throw BackupFailure.invalid }
            let position = try JSONDecoder().decode(ReadingProgress.self, from: data); try BackupValidation.progress(position)
            if next[key] == nil { next[key] = position }; legacyKeys.append(key)
        }
        if !legacyKeys.isEmpty {
            try Self.validate(next)
            try LibraryJournal.write(next, to: url); values = next
            for key in legacyKeys { defaults.removeObject(forKey: key) }
        }
    }
    static func accepts(_ key: String) -> Bool {
        for prefix in ["epub_progress_true_", "epub_progress_false_"] {
            if key.hasPrefix(prefix), UUID(uuidString: String(key.dropFirst(prefix.count))) != nil { return true }
        }
        return false
    }
    static func validate(_ values: [String: ReadingProgress]) throws {
        guard values.count <= 100_000 else { throw BackupFailure.tooLarge }
        for (key, value) in values { guard accepts(key) else { throw BackupFailure.invalid }; try BackupValidation.progress(value) }
    }
    func save(_ position: ReadingProgress, key: String) throws {
        var next = values; next[key] = position; try Self.validate(next)
        try LibraryJournal.write(next, to: url); values = next
    }
    func reload() throws {
        let next = FileManager.default.fileExists(atPath: url.path) ? try JSONDecoder().decode([String: ReadingProgress].self, from: BackupArchive.read(url)) : [:]
        try Self.validate(next); values = next
    }
}
