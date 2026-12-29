import Foundation
import ImageIO
import UIKit
import SwiftUI

enum ReaderMetadata {
    static func image(_ source: CGImageSource, name: String) -> [String: String] {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return ["metadata_file": name] }
        var output = ["metadata_file": name]
        if let width = properties[kCGImagePropertyPixelWidth] as? NSNumber, let height = properties[kCGImagePropertyPixelHeight] as? NSNumber { output["metadata_resolution"] = "\(width.intValue) × \(height.intValue)" }
        if let model = properties[kCGImagePropertyColorModel] as? String { output["metadata_color"] = model }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let date = exif[kCGImagePropertyExifDateTimeOriginal] as? String { output["metadata_date"] = date }
            if let lens = exif[kCGImagePropertyExifLensModel] as? String { output["metadata_lens"] = lens }
        }
        return output
    }
}
@MainActor struct ReaderMetadataView: View {
    let values: [String: String]
    @Environment(\.lvDismiss) private var dismiss
    var body: some View {
        NavigationStack {
            LVForm {
                ForEach(values.keys.sorted(), id: \.self) { key in
                    LabeledContent(LocalizedStringKey(key), value: values[key] ?? "")
                }
            }.navigationTitle("page_metadata")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { dismiss() } } }
        }
    }

}
actor CoverLoader {
    static let shared = CoverLoader()
    func load(url: URL, id: UUID) throws -> Data {
        try Task.checkCancellation()
        guard PrivacyAuthorization.shared.policy.coverCache else { throw DocumentError.unavailable }
        let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Covers")
        let path = cache.appendingPathComponent(id.uuidString + ".jpg")
        if let data = try? Data(contentsOf: path) { return data }
        let kind = MediaKind.classify(url.lastPathComponent).readerKind ?? .image
        let source = try PageSourceFactory.open(url: url, kind: kind, charset: .automatic, width: 180, height: 240, isCancelled: { Task.isCancelled })
        let image = try source.render(page: 0, target: CGSize(width: 240, height: 320))
        guard let data = image.jpegData(compressionQuality: 0.8) else { throw DocumentError.corrupt }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        if PrivacyAuthorization.shared.policy.coverCache { try data.write(to: path, options: .atomic) }
        return data
    }
}
