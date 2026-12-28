import Foundation

// Foundation-only durable transaction path, shared by the actor and SwiftPM
// recovery tests. A journal is removed only after both indexes are durable.
enum LibraryJournal {
    struct Operation: Codable {
        enum Kind: String, Codable { case importing, trash, restore, delete }
        let kind: Kind
        let id: UUID
        let next: [Book]
    }
    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
    static func validated(_ operation: Operation) throws -> Operation {
        let next = try LibraryIndex.validated(operation.next)
        let target = next.first { $0.id == operation.id }
        switch operation.kind {
        case .delete: guard target == nil else { throw DocumentError.corrupt }
        case .trash: guard target?.trashed == true else { throw DocumentError.corrupt }
        case .importing, .restore: guard target?.trashed == false else { throw DocumentError.corrupt }
        }
        return Operation(kind: operation.kind, id: operation.id, next: next)
    }
    static func writeIndex(_ books: [Book], root: URL) throws {
        let safe = try LibraryIndex.validated(books)
        try write(safe, to: root.appendingPathComponent("library.json"))
        try write(Dictionary(uniqueKeysWithValues: safe.map { ($0.id.uuidString, $0.progress) }), to: root.appendingPathComponent("progress.json"))
    }
    static func recoverPending(root: URL) throws -> [Book]? {
        let journal = root.appendingPathComponent("operations.json")
        guard FileManager.default.fileExists(atPath: journal.path) else { return nil }
        let operation = try validated(JSONDecoder().decode(Operation.self, from: Data(contentsOf: journal)))
        try apply(operation, root: root)
        try writeIndex(operation.next, root: root)
        try FileManager.default.removeItem(at: journal)
        return operation.next
    }
    static func saveProgress(id: UUID, progress: ReadingProgress, pageCount: Int, charset: TextCharset, books: [Book], root: URL, recordHistory: Bool = true) throws -> [Book] {
        var next = try recoverPending(root: root) ?? LibraryIndex.validated(books)
        guard let index = next.firstIndex(where: { $0.id == id }) else { return next }
        next[index].progress = progress; next[index].pageCount = pageCount
        if recordHistory { next[index].lastRead = Date() }
        next[index].charset = charset
        next = try LibraryIndex.validated(next)
        try writeIndex(next, root: root)
        return next
    }
    private static func apply(_ operation: Operation, root: URL) throws {
        let fm = FileManager.default
        let id = operation.id.uuidString
        let library = root.appendingPathComponent("Library").appendingPathComponent(id)
        let trash = root.appendingPathComponent("Trash").appendingPathComponent(id)
        let stage = root.appendingPathComponent("Staging").appendingPathComponent(id)
        if operation.kind == .delete {
            if fm.fileExists(atPath: trash.path) { try fm.removeItem(at: trash) }
            return
        }
        let from = operation.kind == .importing ? stage : operation.kind == .trash ? library : trash
        let to = operation.kind == .trash ? trash : library
        if fm.fileExists(atPath: to.path) {
            guard !fm.fileExists(atPath: from.path) else { throw DocumentError.conflict }
        } else { try fm.moveItem(at: from, to: to) }
    }
}
