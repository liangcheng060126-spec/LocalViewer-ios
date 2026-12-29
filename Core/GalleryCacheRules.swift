import Foundation

// Value bookkeeping, shared by the cache actor and tests. A reader owns an
// immutable byte snapshot, so evicting its disk file never invalidates that read.
struct GalleryCacheRules {
    struct Entry: Equatable {
        let bytes: Int
        var touched: Int
        var readers: Int = 0
    }
    let byteLimit: Int
    let countLimit: Int
    private(set) var entries: [String: Entry] = [:]
    private(set) var reservations: [UUID: Int] = [:]
    private var clock = 0
    init(byteLimit: Int, countLimit: Int) { self.byteLimit = byteLimit; self.countLimit = countLimit }
    var used: Int { entries.values.reduce(0) { $0 + $1.bytes } }
    var reserved: Int { reservations.values.reduce(0, +) }
    mutating func reserve(_ bytes: Int, id: UUID) throws -> [String] {
        guard bytes > 0, bytes <= byteLimit - reserved, reservations[id] == nil else { throw NetworkFailure.tooLarge }
        let removed = evict(bytes: bytes, count: 1)
        guard used + reserved + bytes <= byteLimit, entries.count < countLimit else { throw NetworkFailure.tooLarge }
        reservations[id] = bytes; return removed
    }
    mutating func release(_ id: UUID) { reservations.removeValue(forKey: id) }
    mutating func publish(key: String, bytes: Int, reservation: UUID) throws -> [String] {
        guard let capacity = reservations[reservation], bytes > 0, bytes <= capacity else { throw NetworkFailure.tooLarge }
        reservations.removeValue(forKey: reservation)
        entries.removeValue(forKey: key)
        let removed = evict(bytes: bytes, count: 1)
        guard used + reserved + bytes <= byteLimit, entries.count < countLimit else { throw NetworkFailure.tooLarge }
        clock += 1; entries[key] = Entry(bytes: bytes, touched: clock)
        return removed
    }
    mutating func touch(_ key: String) { clock += 1; entries[key]?.touched = clock }
    mutating func pin(_ key: String) { entries[key]?.readers += 1; touch(key) }
    mutating func unpin(_ key: String) { if let entry = entries[key], entry.readers > 0 { entries[key]?.readers -= 1 } }
    mutating func remove(_ key: String) { entries.removeValue(forKey: key) }
    private mutating func evict(bytes: Int, count: Int) -> [String] {
        var removed: [String] = []
        for (key, entry) in entries.sorted(by: { $0.value.touched < $1.value.touched }) where entry.readers == 0 {
            guard used + reserved + bytes > byteLimit || entries.count + count > countLimit else { break }
            entries.removeValue(forKey: key); removed.append(key)
        }
        return removed
    }
}
