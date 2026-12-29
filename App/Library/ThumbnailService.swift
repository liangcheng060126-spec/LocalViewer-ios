import Foundation
import UIKit

actor ThumbnailService {
    let root: URL
    init(root: URL) { self.root = root }
    func create(id: UUID, source: ReaderPageSource) throws {
        guard PrivacyAuthorization.shared.policy.coverCache else { return }
        let image = try source.render(page: 0, target: CGSize(width: 512, height: 512))
        guard let data = image.jpegData(compressionQuality: 0.8) else { throw DocumentError.corrupt }
        if PrivacyAuthorization.shared.policy.coverCache { try data.write(to: root.appendingPathComponent(id.uuidString + ".jpg"), options: .atomic) }
    }
}
