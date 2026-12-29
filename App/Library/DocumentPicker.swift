import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor struct DocumentPicker: UIViewControllerRepresentable {
    var folder: Bool
    var multiple = true
    var audioOnly = false
    var selected: ([URL]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let cbz = UTType(filenameExtension: "cbz") ?? UTType(importedAs: "moe.tarsin.localviewer.cbz", conformingTo: .zip)
        let epub = UTType(filenameExtension: "epub") ?? UTType(importedAs: "org.idpf.epub-container", conformingTo: .data)
        let types: [UTType] = folder ? [.folder] : audioOnly ? [.audio] : [.image, .pdf, .zip, .plainText, .audio, .movie, .html, .data, epub, cbz]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.allowsMultipleSelection = multiple; picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let selected: ([URL]) -> Void
        init(selected: @escaping ([URL]) -> Void) { self.selected = selected }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { selected(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { selected([]) }
    }
}
