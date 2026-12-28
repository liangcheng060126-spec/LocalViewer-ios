import Foundation
import UIKit
import PDFKit

final class PDFPageSource: ReaderPageSource {
    private let document: PDFDocument
    let contents: [ContentsEntry]
    var pageCount: Int { document.pageCount }
    init(url: URL, password: String? = nil) throws {
        guard let document = PDFDocument(url: url) else { throw DocumentError.corrupt }
        if document.isLocked { guard let password = password, document.unlock(withPassword: password) else { throw DocumentError.encrypted } }
        guard document.pageCount > 0 else { throw DocumentError.empty }
        self.document = document
        var entries: [ContentsEntry] = []
        var visited = 0
        func visit(_ outline: PDFOutline, depth: Int) {
            guard depth <= 32, visited < 50_000 else { return }; visited += 1
            if let destination = outline.destination, let page = destination.page, let title = outline.label {
                let index = document.index(for: page)
                if index != NSNotFound { entries.append(ContentsEntry(id: entries.count, title: title, depth: depth, offset: 0, page: index)) }
            }
            for i in 0..<min(50_000, outline.numberOfChildren) {
                guard visited < 50_000 else { break }
                if let child = outline.child(at: i) { visit(child, depth: depth + 1) }
            }
        }
        if let root = document.outlineRoot {
            for i in 0..<min(50_000, root.numberOfChildren) {
                guard visited < 50_000 else { break }
                if let child = root.child(at: i) { visit(child, depth: 0) }
            }
        }
        contents = entries
    }
    func aspectRatio(page: Int) -> CGFloat {
        guard let page = document.page(at: page) else { return 0.7 }
        let rect = page.bounds(for: .cropBox)
        let ratio = rect.width / max(1, rect.height)
        return abs(page.rotation % 180) == 90 ? 1 / max(0.001, ratio) : ratio
    }
    func render(page: Int, target: CGSize) throws -> UIImage {
        guard let page = document.page(at: page) else { throw DocumentError.corrupt }
        let width = min(8192, max(1, target.width)), height = min(8192, max(1, target.height))
        let scale = min(CGFloat(1), sqrt(24_000_000 / (width * height)))
        return page.thumbnail(of: CGSize(width: width * scale, height: height * scale), for: .cropBox)
    }
}
