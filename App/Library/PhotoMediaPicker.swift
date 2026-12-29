import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor struct PhotoMediaPicker: UIViewControllerRepresentable {
    let selected: ([URL]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(selected) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos]); configuration.selectionLimit = 100
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration); picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let selected: ([URL]) -> Void
        init(_ selected: @escaping ([URL]) -> Void) { self.selected = selected }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            // Provider files only exist for the callback lifetime. Copy first;
            // AppModel removes these copies after the library import completes.
            Task { @MainActor in
                var files: [URL] = []
                for result in results {
                    let provider = result.itemProvider
                    let type = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) ? UTType.movie.identifier : UTType.image.identifier
                    let file: URL? = await withCheckedContinuation { continuation in
                        provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                            guard let url = url else { continuation.resume(returning: nil); return }
                            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                            do { try FileManager.default.copyItem(at: url, to: target); continuation.resume(returning: target) }
                            catch { continuation.resume(returning: nil) }
                        }
                    }
                    if let file = file { files.append(file) }
                }
                selected(files)
            }
        }
    }
}
