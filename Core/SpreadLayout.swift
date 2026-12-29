import Foundation

struct SpreadLayout: Equatable {
    let pageCount: Int
    let dual: Bool
    let cover: Bool
    let rtl: Bool
    var count: Int {
        guard pageCount > 0 else { return 0 }
        if !dual { return pageCount }
        return cover ? 1 + pageCount / 2 : (pageCount + 1) / 2
    }
    func slot(for realPage: Int) -> Int {
        let page = min(max(0, pageCount - 1), max(0, realPage))
        guard dual else { return page }
        return cover && page > 0 ? 1 + (page - 1) / 2 : page / 2
    }
    func pages(in slot: Int) -> [Int?] {
        guard slot >= 0, slot < count else { return [] }
        if !dual { return [slot] }
        let first = cover ? (slot == 0 ? 0 : 1 + (slot - 1) * 2) : slot * 2
        let second: Int? = (cover && slot == 0) || first + 1 >= pageCount ? nil : first + 1
        let pair: [Int?] = [first, second]
        return rtl ? Array(pair.reversed()) : pair
    }
}
