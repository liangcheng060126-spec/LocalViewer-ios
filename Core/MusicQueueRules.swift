import Foundation

enum PlaybackRepeat: String, Codable, CaseIterable { case off, all, one }
struct MusicQueue: Codable, Equatable {
    static let maximumMilliseconds: Int64 = 31_622_400_000
    private(set) var entries: [PlaybackEntry] = []
    private(set) var currentID: String?
    var repeatMode: PlaybackRepeat = .off
    private(set) var shuffled = false
    private var shuffleOrder: [String] = []
    var current: PlaybackEntry? { entries.first { $0.id == currentID } }
    var ordered: [PlaybackEntry] {
        guard shuffled else { return entries }
        let map = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return shuffleOrder.compactMap { map[$0] }
    }
    func validated() throws -> MusicQueue {
        guard entries.count <= 20_000, Set(entries.map(\.id)).count == entries.count else { throw DocumentError.corrupt }
        for entry in entries {
            guard entry.startMilliseconds >= 0, entry.startMilliseconds <= Self.maximumMilliseconds else { throw DocumentError.corrupt }
            if let end = entry.endMilliseconds { guard end > entry.startMilliseconds, end <= Self.maximumMilliseconds else { throw DocumentError.corrupt } }
        }
        guard currentID == nil || entries.contains(where: { $0.id == currentID }) else { throw DocumentError.corrupt }
        var next = self
        let ids = Set(entries.map(\.id))
        if Set(shuffleOrder) != ids || shuffleOrder.count != ids.count { next.rebuildShuffle() }
        return next
    }
    mutating func replace(_ entries: [PlaybackEntry], start: String?) {
        var seen = Set<String>()
        self.entries = Array(entries.filter { seen.insert($0.id).inserted }.prefix(20_000))
        currentID = self.entries.contains(where: { $0.id == start }) ? start : self.entries.first?.id
        rebuildShuffle()
    }
    mutating func append(_ new: [PlaybackEntry]) {
        let selected = currentID
        replace(entries + new, start: selected)
    }
    mutating func mapEntries(_ transform: (PlaybackEntry) -> PlaybackEntry) { entries = entries.map(transform) }
    mutating func select(_ id: String) { if entries.contains(where: { $0.id == id }) { currentID = id } }
    mutating func remove(_ id: String) {
        let next = neighbor(direction: 1, automatic: false)?.id
        entries.removeAll { $0.id == id }; shuffleOrder.removeAll { $0 == id }
        if currentID == id { currentID = entries.contains(where: { $0.id == next }) ? next : entries.first?.id }
    }
    mutating func move(from: IndexSet, to: Int) {
        let indexes = from.filter { entries.indices.contains($0) }
        let values = indexes.map { entries[$0] }
        let target = min(entries.count, max(0, to)) - indexes.filter { $0 < to }.count
        for index in indexes.reversed() { entries.remove(at: index) }
        entries.insert(contentsOf: values, at: min(entries.count, max(0, target)))
        if shuffled { shuffleOrder = entries.map(\.id) }
    }
    mutating func clear() { entries = []; currentID = nil; shuffleOrder = [] }
    mutating func setShuffle(_ enabled: Bool) { shuffled = enabled; rebuildShuffle() }
    private mutating func rebuildShuffle() {
        shuffleOrder = entries.map(\.id).filter { $0 != currentID }.shuffled()
        if let currentID = currentID { shuffleOrder.insert(currentID, at: 0) }
    }
    func neighbor(direction: Int, automatic: Bool) -> PlaybackEntry? {
        let values = ordered
        guard let position = values.firstIndex(where: { $0.id == currentID }) else { return nil }
        if automatic, repeatMode == .one { return values[position] }
        let next = position + (direction < 0 ? -1 : 1)
        if values.indices.contains(next) { return values[next] }
        return repeatMode == .all ? (direction < 0 ? values.last : values.first) : nil
    }
}
struct SleepTimer: Equatable {
    private(set) var deadline: Double?
    mutating func start(minutes: Int, now: Double) { deadline = minutes > 0 ? now + Double(min(1440, minutes)) * 60 : nil }
    mutating func cancel() { deadline = nil }
    mutating func expired(now: Double) -> Bool {
        guard let deadline = deadline, now >= deadline else { return false }
        cancel(); return true
    }
    func remaining(now: Double) -> Double { max(0, (deadline ?? now) - now) }
}
