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

@available(iOS 18.0, *)
struct SubtitleTranslationView: View {
    let items: [CanvasOverlay]
    let onApply: ([CanvasOverlay], [String], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sourceLanguage = "ko"
    @State private var targetLanguage = "en"
    @State private var keepOriginal = true
    @State private var configuration: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var errorMessage: String?

    private let languages = [("ko", "한국어"), ("en", "English"), ("ja", "日本語")]

    var body: some View {
        NavigationStack {
            Form {
                Section("언어") {
                    Picker("원본 언어", selection: $sourceLanguage) {
                        ForEach(languages, id: \.0) { language in Text(language.1).tag(language.0) }
                    }
                    Picker("번역 언어", selection: $targetLanguage) {
                        ForEach(languages, id: \.0) { language in Text(language.1).tag(language.0) }
                    }
                }
                Section("번역 결과") {
                    Toggle("원본과 번역 함께 표시", isOn: $keepOriginal)
                    Text("표시 중인 텍스트 \(items.count)개를 번역합니다. 기기에 필요한 언어가 없으면 다운로드 안내가 표시될 수 있습니다.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if isTranslating { ProgressView("자막 번역 중…") }
                Button("번역 적용") {
                    isTranslating = true; errorMessage = nil
                    configuration = TranslationSession.Configuration(source: Locale.Language(identifier: sourceLanguage), target: Locale.Language(identifier: targetLanguage))
                }.disabled(isTranslating || items.isEmpty || sourceLanguage == targetLanguage)
            }
            .navigationTitle("자막 번역")
            .toolbar { ToolbarItem(placement: .cancellationAction) { EditorHeaderActionButton(.cancel, label: "자막 번역 취소") { dismiss() }.disabled(isTranslating) } }
            .translationTask(configuration) { session in
                do {
                    var translated: [String] = []
                    for item in items {
                        try Task.checkCancellation()
                        let result = try await session.translate(item.text ?? "")
                        translated.append(result.targetText)
                    }
                    onApply(items, translated, keepOriginal)
                    isTranslating = false
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                    configuration = nil
                    isTranslating = false
                }
            }
            .alert("번역할 수 없습니다", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("확인", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }
}

struct SubtitleDocument: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "srt") ?? .plainText, .plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else { throw SubtitleError.invalidFile }
        self.text = text
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
