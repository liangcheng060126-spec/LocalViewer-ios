import SwiftUI
import UIKit
import QuickLook

final class ExportPackage: Identifiable, @unchecked Sendable {
    let id = UUID()
    let root: URL
    let urls: [URL]
    let save: Bool
    init(root: URL, urls: [URL], save: Bool) { self.root = root; self.urls = urls; self.save = save }
    deinit { try? FileManager.default.removeItem(at: root) }
}
actor FileActions {
    static let shared = FileActions()
    func page(_ image: UIImage, page: Int, save: Bool, png: Bool) throws -> ExportPackage {
        try Task.checkCancellation()
        guard let data = png ? image.pngData() : image.jpegData(compressionQuality: 0.92) else { throw DocumentError.corrupt }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PageExport-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            let url = root.appendingPathComponent("Page-\(page + 1)." + (png ? "png" : "jpg"))
            try data.write(to: url, options: .atomic); try Task.checkCancellation()
            return ExportPackage(root: root, urls: [url], save: save)
        } catch { try? FileManager.default.removeItem(at: root); throw error }
    }
    func prepare(_ urls: [URL], save: Bool) throws -> ExportPackage {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Export-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: root) } }
        var results: [URL] = []
        for (index, source) in urls.enumerated() {
            try Task.checkCancellation()
            let name = source.lastPathComponent
            let destination = root.appendingPathComponent(String(index)).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordination: NSError?, copying: Error?
            coordinator.coordinate(readingItemAt: source, options: [], error: &coordination) { url in
                do { try LibraryStore.validateImportTree(url); try FileManager.default.copyItem(at: url, to: destination) } catch { copying = error }
            }
            if let error = coordination { throw error }; if let error = copying { throw error }
            results.append(destination)
        }
        guard !results.isEmpty else { throw DocumentError.empty }
        finished = true
        return ExportPackage(root: root, urls: results, save: save)
    }
}
@MainActor struct ExportSheet: UIViewControllerRepresentable {
    let package: ExportPackage
    func makeUIViewController(context: Context) -> UIViewController {
        if package.save { return UIDocumentPickerViewController(forExporting: package.urls, asCopy: true) }
        return UIActivityViewController(activityItems: package.urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
@MainActor struct SystemPreview: UIViewControllerRepresentable {
    let presentation: PreviewPresentation
    func makeCoordinator() -> Coordinator { Coordinator(presentation: presentation) }
    func makeUIViewController(context: Context) -> QLPreviewController { let controller = QLPreviewController(); controller.dataSource = context.coordinator; return controller }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let presentation: PreviewPresentation
        init(presentation: PreviewPresentation) { self.presentation = presentation }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { presentation.url as NSURL }
    }
}
