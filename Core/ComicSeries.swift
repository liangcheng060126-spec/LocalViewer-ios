import Foundation

struct ComicSeries: Identifiable {
    var id: String
    var title: String
    var writer: String?
    var chapters: [MediaItem]
    func resume(history: [HistoryEntry]) -> MediaItem? {
        let ids = Set(chapters.map(\.id))
        if let last = history.filter({ ids.contains($0.id) }).max(by: { $0.date < $1.date }), let item = chapters.first(where: { $0.id == last.id }) { return item }
        return chapters.first
    }
    static func grouped(_ items: [MediaItem]) -> [ComicSeries] {
        let candidates = items.filter { !$0.trashed && $0.book?.comic?.series?.isEmpty == false }
        let directories = Dictionary(grouping: candidates) { item in
            // Imported copies have no shared external parent. Their logical shelf
            // groups by Series; Files sources retain strict same-directory rules.
            item.id.sourceID.uuidString + ":" + (item.sourceKind == .imported ? item.book?.comic?.series ?? item.parent : item.parent)
        }
        return directories.compactMap { directory, values in
            let names = Set(values.compactMap { $0.book?.comic?.series?.trimmingCharacters(in: .whitespacesAndNewlines) })
            guard names.count == 1, let name = names.first else { return nil }
            let chapters = values.sorted {
                let a = $0.book?.comic?.number ?? $0.title, b = $1.book?.comic?.number ?? $1.title
                let order = NaturalSort.compare(a, b)
                return order == .orderedSame ? $0.id.objectID < $1.id.objectID : order == .orderedAscending
            }
            return ComicSeries(id: directory + ":" + name, title: name, writer: chapters.first?.book?.comic?.writer, chapters: chapters)
        }.sorted { NaturalSort.compare($0.title, $1.title) == .orderedAscending }
    }
}
struct SlideshowMachine {
    private(set) var active = false
    private(set) var page = 0
    private var sequence: [Int] = []
    private var cursor = 0
    mutating func start(count: Int, page: Int, shuffled: Bool) {
        let count = min(50_000, max(0, count))
        sequence = Array(0..<count); if shuffled { sequence.shuffle() }
        if let index = sequence.firstIndex(of: page) { sequence.swapAt(0, index) }
        if !shuffled, count > 0 { sequence = Array(min(max(0, page), count - 1)..<count) }
        cursor = 0; self.page = sequence.first ?? 0; active = count > 1
    }
    mutating func advance(loop: Bool) -> Int? {
        guard active, !sequence.isEmpty else { return nil }
        if cursor + 1 == sequence.count { if loop { cursor = 0 } else { active = false; return nil } }
        else { cursor += 1 }
        page = sequence[cursor]; return page
    }
    mutating func stop() { active = false; sequence = []; cursor = 0 }
}
