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
    let duration: Double
    let initialSelection: Set<UUID>
    let onApply: ([CanvasOverlay], [String], SubtitleTranslationOptions) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var sourceLanguage = ""
    @State private var targetLanguage = ""
    @State private var languages: [Locale.Language] = []
    @State private var scope: SubtitleTranslationScope = .all
    @State private var selected: Set<UUID> = []
    @State private var includeGeneralText = false
    @State private var rangeStart = 0.0
    @State private var rangeEnd = 0.0
    @State private var keepOriginal = true
    @State private var verticalOffset = -0.12
    @State private var scaleMultiplier = 1.0
    @State private var color = ""
    @State private var configuration: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var errorMessage: String?
    @State private var requested: [CanvasOverlay] = []
    @State private var results: [UUID: String] = [:]
    @State private var ready = false
    @State private var requestID = UUID()
    @State private var initialized = false

    private var targets: [CanvasOverlay] {
        SubtitleTranslationPolicy.targets(items, scope: scope, selected: selected,
            includeGeneralText: includeGeneralText, start: rangeStart, end: rangeEnd, duration: duration)
    }
    private func name(_ language: Locale.Language) -> String {
        Locale.current.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier
    }
    private var options: SubtitleTranslationOptions {
        SubtitleTranslationOptions(keepOriginal: keepOriginal, verticalOffset: verticalOffset,
            scaleMultiplier: scaleMultiplier, color: color.isEmpty ? nil : color, language: targetLanguage)
    }
    private var canStart: Bool {
        !isTranslating && !targets.isEmpty && !targetLanguage.isEmpty && sourceLanguage != targetLanguage
    }

    var body: some View {
        NavigationStack {
            Form {
                if !ready { setup }
                else { resultPreview }
                if isTranslating {
                    Section("번역 진행 상황") {
                        ProgressView(value: Double(results.count), total: Double(max(1, requested.count)))
                        Text("\(results.count)/\(requested.count)개 · \(Int(Double(results.count) / Double(max(1, requested.count)) * 100))%")
                        Text("언어 모델이 필요하면 시스템 다운로드 안내가 표시됩니다.").font(.footnote).foregroundStyle(.secondary)
                        Button("번역 중단", role: .destructive) { cancelRequest() }
                    }
                }
                if !ready {
                    Button("번역 미리보기") { begin() }.disabled(!canStart)
                } else {
                    Button("타임라인에 적용") { apply() }
                        .disabled(requested.isEmpty || requested.contains { (results[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    Button("번역 설정으로 돌아가기") { cancelRequest() }
                }
            }
            .navigationTitle("자막 번역")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: "자막 번역 취소") {
                        cancelRequest(); dismiss()
                    }
                }
            }
            .interactiveDismissDisabled(isTranslating)
            .task { await loadLanguages() }
            .translationTask(configuration) { session in await translate(session) }
            .onDisappear { cancelRequest() }
            .alert("번역할 수 없습니다", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("확인", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var setup: some View {
        Group {
            Section("언어") {
                Picker("원본 언어", selection: $sourceLanguage) {
                    Text("자동 감지").tag("")
                    ForEach(languages, id: \.minimalIdentifier) { language in
                        Text(name(language)).tag(language.minimalIdentifier)
                    }
                }
                Picker("번역 언어", selection: $targetLanguage) {
                    Text("선택").tag("")
                    ForEach(languages, id: \.minimalIdentifier) { language in
                        Text(name(language)).tag(language.minimalIdentifier)
                    }
                }
                if languages.isEmpty { Text("지원 언어 확인 중…").foregroundStyle(.secondary) }
            }
            Section("번역 범위") {
                Picker("대상", selection: $scope) {
                    ForEach(SubtitleTranslationScope.allCases) { value in Text(value.rawValue).tag(value) }
                }.pickerStyle(.segmented)
                if scope == .selected {
                    ForEach(SubtitleTranslationPolicy.eligible(items)) { item in
                        Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                            if value { selected.insert(item.id) } else { selected.remove(item.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.text ?? "").lineLimit(2)
                                Text("\(item.interval(duration: duration).lowerBound.timeLabel) · \(item.subtitleRole == "caption" ? "자막" : "텍스트")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    Toggle("일반 텍스트·기존 미분류 자막 포함", isOn: $includeGeneralText)
                    if scope == .range {
                        TextField("시작 (초)", value: $rangeStart, format: .number).keyboardType(.decimalPad)
                        TextField("종료 (초)", value: $rangeEnd, format: .number).keyboardType(.decimalPad)
                        Text("0 ~ \(duration.timeLabel) · 범위와 겹치는 자막 전체를 번역합니다.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Text("번역 대상 \(targets.count)개").font(.footnote).foregroundStyle(.secondary)
                if targets.isEmpty { Text("자막을 선택하거나 일반 텍스트 포함 옵션을 확인하세요.").font(.footnote) }
            }
            displayOptions
        }.disabled(isTranslating)
    }

    private var displayOptions: some View {
        Section("번역 자막 배치 · 스타일") {
            Toggle("원본과 번역 함께 표시", isOn: $keepOriginal)
            if keepOriginal {
                Picker("번역 위치", selection: $verticalOffset) {
                    Text("원본 위").tag(-0.12)
                    Text("원본 아래").tag(0.12)
                    Text("같은 위치").tag(0.0)
                }
            }
            Picker("글자 크기", selection: $scaleMultiplier) {
                Text("원본 크기").tag(1.0)
                Text("작게 (80%)").tag(0.8)
                Text("크게 (120%)").tag(1.2)
            }
            Picker("글자 색상", selection: $color) {
                Text("원본 유지").tag("")
                Text("흰색").tag("FFFFFF")
                Text("노란색").tag("FFD84D")
                Text("하늘색").tag("58A6FF")
            }
            Text("배치와 스타일은 적용 시 일괄 반영됩니다. 기존 표시 시간은 유지됩니다.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var resultPreview: some View {
        Group {
            Section("번역 결과 · \(requested.count)개") {
                ForEach(requested) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.interval(duration: duration).lowerBound.timeLabel).font(.caption).foregroundStyle(.secondary)
                        Text(item.text ?? "").font(.subheadline).foregroundStyle(.secondary)
                        TextField("번역 내용", text: Binding(get: { results[item.id] ?? "" },
                            set: { results[item.id] = $0 }), axis: .vertical)
                            .lineLimit(1...5)
                    }.padding(.vertical, 3)
                }
            }
            displayOptions
        }
    }

    @MainActor private func loadLanguages() async {
        guard !initialized else { return }
        initialized = true
        selected = initialSelection
        scope = initialSelection.isEmpty ? .all : .selected
        rangeEnd = duration
        languages = await LanguageAvailability().supportedLanguages.sorted { name($0) < name($1) }
        if let english = languages.first(where: { $0.minimalIdentifier == "en" }) {
            targetLanguage = english.minimalIdentifier
        } else { targetLanguage = languages.first?.minimalIdentifier ?? "" }
        if languages.isEmpty { errorMessage = "이 기기에서 사용 가능한 번역 언어를 확인하지 못했습니다." }
    }

    private func begin() {
        guard canStart else { return }
        requested = targets
        results = [:]; ready = false; errorMessage = nil; requestID = UUID()
        isTranslating = true
        let source = languages.first { $0.minimalIdentifier == sourceLanguage }
        let target = languages.first { $0.minimalIdentifier == targetLanguage }
        configuration = TranslationSession.Configuration(source: source, target: target)
    }

    @MainActor private func translate(_ session: TranslationSession) async {
        let token = requestID
        let batch = requested
        guard isTranslating, !batch.isEmpty else { return }
        do {
            if let source = languages.first(where: { $0.minimalIdentifier == sourceLanguage }),
               let target = languages.first(where: { $0.minimalIdentifier == targetLanguage }) {
                let status = await LanguageAvailability().status(from: source, to: target)
                guard status != .unsupported else {
                    if requestID == token { cancelRequest(); errorMessage = "선택한 언어 조합은 지원되지 않습니다." }
                    return
                }
            }
            // 자동 감지에서는 서로 다른 언어가 섞인 자막을 한 배치에 강제하지 않습니다.
            if sourceLanguage.isEmpty {
                for item in batch {
                    try Task.checkCancellation()
                    guard requestID == token else { return }
                    let response = try await session.translate(item.text ?? "")
                    guard requestID == token, !Task.isCancelled else { return }
                    results[item.id] = response.targetText
                }
            } else {
                let requests = batch.map { TranslationSession.Request(sourceText: $0.text ?? "", clientIdentifier: $0.id.uuidString) }
                for try await response in session.translate(batch: requests) {
                    try Task.checkCancellation()
                    guard requestID == token else { return }
                    if let identifier = response.clientIdentifier, let id = UUID(uuidString: identifier) {
                        results[id] = response.targetText
                    }
                }
            }
            guard requestID == token, !Task.isCancelled else { return }
            guard batch.allSatisfy({ !(results[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                cancelRequest(); errorMessage = "일부 자막을 번역하지 못했습니다. 언어를 확인해 주세요."; return
            }
            isTranslating = false; ready = true; configuration = nil
        } catch {
            guard requestID == token else { return }
            cancelRequest()
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
        }
    }

    private func cancelRequest() {
        // 이전 비동기 응답의 프로젝트 반영을 차단하고 translationTask를 해제합니다.
        requestID = UUID(); configuration = nil; isTranslating = false
        ready = false; requested = []; results = [:]
    }

    private func apply() {
        let translated = requested.map { results[$0.id] ?? "" }
        if onApply(requested, translated, options) { dismiss() }
        else { errorMessage = "번역 중 원본이 변경되었거나 결과가 비어 있습니다. 다시 번역해 주세요." }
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
