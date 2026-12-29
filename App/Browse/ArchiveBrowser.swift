import SwiftUI
import CryptoKit

struct ArchiveMember: Identifiable { var id: String { name }; let name: String; let size: Int; let directory: Bool }
actor ArchiveSession {
    let lease: FilesLease?
    private let zip: ZIPReader?
    private let tar: TARReader?
    init(url: URL, lease: FilesLease?) throws {
        self.lease = lease
        if ["tar", "cbt"].contains(url.pathExtension.lowercased()) { tar = try TARReader(url: url); zip = nil }
        else { zip = try ZIPReader(url: url); tar = nil }
    }
    func members(prefix: String) -> [ArchiveMember] {
        let entries = zip?.entries.map { ArchiveMember(name: $0.name, size: $0.size, directory: $0.directory) } ?? tar?.entries.map { ArchiveMember(name: $0.name, size: $0.size, directory: $0.directory) } ?? []
        var directories = Set<String>(), result: [ArchiveMember] = []
        for entry in entries where entry.name.hasPrefix(prefix) {
            let rest = String(entry.name.dropFirst(prefix.count))
            guard !rest.isEmpty else { continue }
            if let slash = rest.firstIndex(of: "/") {
                let folder = prefix + String(rest[...slash])
                if directories.insert(folder).inserted { result.append(ArchiveMember(name: folder, size: 0, directory: true)) }
            } else { result.append(entry) }
        }
        return result.sorted { if $0.directory != $1.directory { return $0.directory }; return NaturalSort.compare($0.name, $1.name) == .orderedAscending }
    }
    func extract(_ member: ArchiveMember) throws -> ExportPackage {
        let data: Data
        if let zip = zip, let entry = zip.entries.first(where: { $0.name == member.name }) { data = try zip.data(for: entry) }
        else if let tar = tar, let entry = tar.entries.first(where: { $0.name == member.name }) { data = try tar.data(for: entry) }
        else { throw DocumentError.corrupt }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Archive-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent((member.name as NSString).lastPathComponent)
        do { try data.write(to: file, options: .atomic) } catch { try? FileManager.default.removeItem(at: root); throw error }
        return ExportPackage(root: root, urls: [file], save: false)
    }
}
@MainActor struct ArchiveBrowser: View {
    @ObservedObject var model: AppModel
    let resource: ResourceID
    @State private var session: ArchiveSession?
    @State private var prefix = ""
    @State private var members: [ArchiveMember] = []
    @State private var extracted: [ExportPackage] = []
    @State private var error = false
    var body: some View {
        LVList {
            if error { Button("retry") { Task { await load() } } }
            if !prefix.isEmpty { Button("parent_folder") { let trimmed = String(prefix.dropLast()); prefix = (trimmed as NSString).deletingLastPathComponent; if !prefix.isEmpty { prefix += "/" }; Task { members = await session?.members(prefix: prefix) ?? [] } } }
            ForEach(members) { member in
                Button { if member.directory { prefix = member.name; Task { members = await session?.members(prefix: prefix) ?? [] } } else { open(member) } } label: {
                    HStack { Image(systemName: member.directory ? "folder" : "doc"); Text((member.name.trimmingCharacters(in: CharacterSet(charactersIn: "/")) as NSString).lastPathComponent) }
                }
            }
        }.navigationTitle("browse_archive").task { await load() }
    }
    private func load() async {
        guard let item = model.media.first(where: { $0.id == resource }) else { error = true; return }
        do {
            let (url, lease) = try await model.resolve(item)
            session = try await Task.detached { try ArchiveSession(url: url, lease: lease) }.value
            members = await session?.members(prefix: prefix) ?? []; error = false
        } catch { self.error = true; model.errorKey = ReaderSession.message(error) }
    }
    private func open(_ member: ArchiveMember) {
        guard let session = session else { return }
        model.execute {
            let package = try await session.extract(member); extracted.append(package)
            guard let url = package.urls.first else { throw DocumentError.empty }
            let kind = MediaKind.classify(member.name)
            let id = ResourceID(sourceID: resource.sourceID, objectID: resource.objectID + "#" + member.name)
            let digest = Array(SHA256.hash(data: Data((id.sourceID.uuidString + ":" + id.objectID).utf8)).prefix(16))
            let uuid = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7], digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
            var book = Book(id: uuid, title: (member.name as NSString).lastPathComponent, kind: kind.readerKind ?? .image, sourceName: url.lastPathComponent, fingerprint: id.objectID, pageCount: 0, imported: Date())
            if let saved = model.catalog.progress.first(where: { $0.id == id }) { book.progress = saved.progress.reading; book.pageCount = saved.progress.pageCount }
            let item = MediaItem(location: ResourceLocation(resource: id, relativePath: member.name, archiveMember: member.name), title: book.title, kind: kind, sourceKind: .files, size: Int64(member.size), modified: Date(), capabilities: .localReadOnly, book: book)
            let presentation = ReaderPresentation(item: item, book: book, url: url, lease: nil)
            if kind.readerKind != nil { model.selectedReader = presentation } else { model.preview = PreviewPresentation(id: id, url: url, lease: nil) }
        }
    }
}
