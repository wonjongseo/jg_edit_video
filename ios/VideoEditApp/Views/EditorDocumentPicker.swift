import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

// 글꼴 가져오기 전용 요청입니다. 파일 앱을 연 뒤 선택 대상이 바뀌어도 다른 객체에 적용하지 않습니다.
struct FontImportRequest: Identifiable {
    let id = UUID()
    let projectID: UUID
    let overlayID: UUID
}

// 다른 SwiftUI 파일 가져오기 모디파이어와 충돌하지 않도록 전용 UIKit 선택기를 사용합니다.
struct EditorDocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = [.font, .data]
    let onSelect: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // 일부 파일 제공자는 파일 형식을 일반 데이터로 보고합니다.
        // 선택 후 글꼴/이미지의 실제 형식을 각각 검증합니다.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: EditorDocumentPicker
        private var completed = false

        init(parent: EditorDocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !completed else { return }
            completed = true
            if let url = urls.first { parent.onSelect(url) }
            else { parent.onCancel() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !completed else { return }
            completed = true
            parent.onCancel()
        }
    }
}
