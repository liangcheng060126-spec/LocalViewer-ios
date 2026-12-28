import Foundation
import UIKit
import CoreText

struct TextPage {
    let range: NSRange
    let anchors: [TextLineAnchor]
}
struct TextLineAnchor { let offset: Int; let fraction: Double }
enum TextPaginator {
    static func paginate(text: String, size: CGSize, font: Int, line: Int, spans: [MarkupSpan] = [], style: TextAppearance = TextAppearance(), isCancelled: () -> Bool = { false }) throws -> (pages: [TextPage], lineHeight: CGFloat, framesetter: CTFramesetter) {
        let metrics = ReaderRules.textMetrics(slider: font, width: Double(size.width), linePercent: line)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = CGFloat(metrics.line); paragraph.maximumLineHeight = CGFloat(metrics.line)
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.paragraphSpacing = CGFloat(min(40, max(0, style.paragraphSpacing)))
        paragraph.firstLineHeadIndent = CGFloat(min(4, max(0, style.firstLineIndent))) * CGFloat(metrics.font)
        paragraph.alignment = style.alignment == 1 ? .left : style.alignment == 2 ? .justified : style.alignment == 3 ? .center : .natural
        let base = UIFont.systemFont(ofSize: CGFloat(metrics.font))
        let typeface = style.family == 2 ? UIFont.monospacedSystemFont(ofSize: base.pointSize, weight: .regular) : style.family == 1 ? UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: base.pointSize) : base
        let foreground = style.foreground.map { UIColor(rgb: $0) } ?? UIColor.label
        let full = NSMutableAttributedString(string: text, attributes: [.font: typeface, .foregroundColor: foreground, .paragraphStyle: paragraph])
        for span in spans where span.range.location >= 0 && NSMaxRange(span.range) <= full.length {
            var traits: UIFontDescriptor.SymbolicTraits = []
            if span.bold { traits.insert(.traitBold) }; if span.italic { traits.insert(.traitItalic) }
            if let descriptor = typeface.fontDescriptor.withSymbolicTraits(traits) { full.addAttribute(.font, value: UIFont(descriptor: descriptor, size: typeface.pointSize), range: span.range) }
        }
        let framesetter = CTFramesetterCreateWithAttributedString(full as CFAttributedString)
        let rect = CGRect(x: 0, y: 0, width: max(40, size.width - CGFloat(style.horizontalMargin * 2)), height: max(40, size.height - CGFloat(style.verticalMargin * 2)))
        let path = CGPath(rect: rect, transform: nil)
        var offset = 0; var pages: [TextPage] = []
        let ns = text as NSString
        let formFeeds = try TextNavigation.formFeeds(in: ns, isCancelled: isCancelled)
        var separator = 0
        while offset < full.length {
            if isCancelled() { throw CancellationError() }
            while separator < formFeeds.count && formFeeds[separator] < offset { separator += 1 }
            let next = separator < formFeeds.count ? formFeeds[separator] : full.length
            if next == offset { offset += 1; separator += 1; continue }
            let available = next - offset
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: available), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            let count = try TextNavigation.pageLength(in: ns, offset: offset, available: available, visible: visible.length)
            // Do not manufacture a blank page when CoreText cannot place even
            // the first complete cluster. Surface a recoverable load error.
            guard visible.length > 0 else { throw DocumentError.unavailable }
            let range = NSRange(location: offset, length: count)
            let lines = CTFrameGetLines(frame) as! [CTLine]
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            origins.withUnsafeMutableBufferPointer { pointer in
                if let base = pointer.baseAddress { CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), base) }
            }
            let anchors = lines.enumerated().map { index, item in
                TextLineAnchor(offset: CTLineGetStringRange(item).location, fraction: Double(max(0, rect.height - origins[index].y + CGFloat(style.verticalMargin)) / max(1, size.height)))
            }
            pages.append(TextPage(range: range, anchors: anchors.filter { $0.offset < NSMaxRange(range) }))
            guard pages.count <= 50_000 else { throw DocumentError.tooLarge }
            offset += count
        }
        guard !pages.isEmpty else { throw DocumentError.empty }
        return (pages, CGFloat(metrics.line), framesetter)
    }
}
