import SwiftUI
import UIKit
import AVKit
import AVFoundation
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

@MainActor
final class SpeechVoiceAudition: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var playing = false
    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func play(text: String, voice: AVSpeechSynthesisVoice) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        current = utterance
        playing = true
        synthesizer.speak(utterance)
    }

    func stop() {
        current = nil; playing = false
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.current === utterance else { return }
            self.current = nil; self.playing = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        speechSynthesizer(synthesizer, didFinish: utterance)
    }
}

// 선택 번역과 동일한 NavigationStack / Form / 언어 선택 규약을 사용합니다.
struct SpeechGenerationView: View {
    let item: CanvasOverlay
    let onGenerate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var displayLocale
    @AppStorage("editor.speechGenerationLanguage") private var recentLanguage = ""
    @AppStorage("editor.speechGenerationVoice") private var recentVoice = ""
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var language = ""
    @State private var voiceID = ""
    @State private var loaded = false
    @StateObject private var audition = SpeechVoiceAudition()

    private var languages: [String] {
        Set(voices.map(\.language)).sorted { languageName($0).localizedStandardCompare(languageName($1)) == .orderedAscending }
    }
    private var matchingVoices: [AVSpeechSynthesisVoice] {
        voices.filter { $0.language == language }.sorted {
            if $0.name == $1.name { return $0.identifier < $1.identifier }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    private func languageName(_ identifier: String) -> String {
        displayLocale.localizedString(forIdentifier: identifier) ?? identifier
    }
    private func chooseLanguage(_ identifier: String) {
        language = identifier
        voiceID = matchingVoices.first(where: { $0.identifier == recentVoice })?.identifier
            ?? matchingVoices.first?.identifier ?? ""
    }

    var body: some View {
        let _ = displayLocale
        NavigationStack {
            Form {
                Section(FrameLocalization.text("언어")) {
                    Picker(FrameLocalization.text("언어"), selection: Binding(get: { language }, set: chooseLanguage)) {
                        if languages.isEmpty { Text(FrameLocalization.text("선택")).tag("") }
                        ForEach(languages, id: \.self) { value in
                            Text(verbatim: languageName(value)).tag(value)
                        }
                    }.disabled(languages.isEmpty)
                    Picker(FrameLocalization.text("음성"), selection: $voiceID) {
                        if matchingVoices.isEmpty { Text(FrameLocalization.text("선택")).tag("") }
                        ForEach(matchingVoices, id: \.identifier) { voice in
                            Text(verbatim: voice.name).tag(voice.identifier)
                        }
                    }.disabled(matchingVoices.isEmpty)
                    if !loaded { Text(FrameLocalization.text("지원 언어 확인 중…")).foregroundStyle(.secondary) }
                    else if voices.isEmpty { Text(FrameLocalization.text("지원하는 음성이 없습니다.")).foregroundStyle(.secondary) }
                }
                Section(FrameLocalization.text("원문")) {
                    Text(verbatim: item.text ?? "").textSelection(.enabled)
                }
                Button {
                    if audition.playing { audition.stop() }
                    else if let voice = matchingVoices.first(where: { $0.identifier == voiceID }) {
                        audition.play(text: item.text ?? "", voice: voice)
                    }
                } label: {
                    Label(audition.playing ? FrameLocalization.text("미리 듣기 중지") : FrameLocalization.text("미리 듣기"),
                          systemImage: audition.playing ? "stop.circle" : "play.circle")
                }.disabled(voiceID.isEmpty || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(FrameLocalization.text("음성 생성")) {
                    audition.stop()
                    guard matchingVoices.contains(where: { $0.identifier == voiceID }) else { return }
                    recentLanguage = language; recentVoice = voiceID
                    onGenerate(voiceID); dismiss()
                }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                .disabled(voiceID.isEmpty || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle(FrameLocalization.text("음성 생성"))
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: "취소") { dismiss() }
                }
            }
        }
        .onChange(of: voiceID) { _, _ in audition.stop() }
        .onDisappear { audition.stop() }
        .task {
            voices = AVSpeechSynthesisVoice.speechVoices()
            let preferred = AVSpeechSynthesisVoice.currentLanguageCode()
            chooseLanguage(languages.contains(recentLanguage) ? recentLanguage :
                (languages.contains(preferred) ? preferred : languages.first ?? ""))
            loaded = true
        }
    }
}

#if !targetEnvironment(macCatalyst) || compiler(>=6.2)
@available(iOS 18.0, macCatalyst 26.0, *)
struct SubtitleTranslationView: View {
    let items: [CanvasOverlay]
    let duration: Double
    let initialSelection: Set<UUID>
    let savedLanguages: SubtitleTranslationLanguageSettings?
    let rows: [UUID: UUID]
    let replacementGroup: SubtitleTranslationGroup?
    let onLanguageChange: (SubtitleTranslationLanguageSettings) -> Void
    let onApply: ([CanvasOverlay], [String], SubtitleTranslationOptions) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var displayLocale
    @AppStorage(EditorRecentUsage.key) private var recentUsageData = Data()
    @State private var sourceLanguage = ""
    @State private var targetLanguage = ""
    @State private var languages: [Locale.Language] = []
    @State private var scope: SubtitleTranslationScope = .all
    @State private var selected: Set<UUID> = []
    @State private var includeGeneralText = false
    @State private var rangeStart = 0.0
    @State private var rangeEnd = 0.0
    @State private var useContext = true
    @State private var contextMatched = 0
    @State private var keepOriginal = true
    @State private var verticalOffset = -0.12
    @State private var scaleMultiplier = 1.0
    @State private var color = ""
    @State private var colorBrowseMemory = EditorBrowseMemory()
    @State private var showColorHexEditor = false
    @State private var colorHexDraft = ""
    @State private var activeAttempt: SubtitleTranslationAttempt?
    private var isTranslating: Bool { activeAttempt != nil }
    @State private var errorMessage: String?
    @State private var requested: [CanvasOverlay] = []
    @State private var results: [UUID: String] = [:]
    @State private var ready = false
    @State private var initialized = false

    private enum FormStage: Hashable { case settings, translating, preview }
    private var formStage: FormStage {
        if isTranslating { return .translating }
        return ready ? .preview : .settings
    }

    private var languageSettings: SubtitleTranslationLanguageSettings {
        SubtitleTranslationLanguageSettings(sourceLanguage: sourceLanguage, targetLanguage: targetLanguage)
    }

    private var targets: [CanvasOverlay] {
        if let replacementGroup {
            return replacementGroup.retranslationSources(in: items, duration: duration) ?? []
        }
        return SubtitleTranslationPolicy.targets(items, scope: scope, selected: selected,
            includeGeneralText: includeGeneralText, start: rangeStart, end: rangeEnd, duration: duration)
    }
    private func name(_ language: Locale.Language) -> String {
        displayLocale.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier
    }
    private var options: SubtitleTranslationOptions {
        SubtitleTranslationOptions(keepOriginal: keepOriginal, verticalOffset: verticalOffset,
            scaleMultiplier: scaleMultiplier, color: color.isEmpty ? nil : color, language: targetLanguage)
    }
    private var canStart: Bool {
        !isTranslating && !targets.isEmpty && !targetLanguage.isEmpty && sourceLanguage != targetLanguage
            && languages.contains { $0.minimalIdentifier == targetLanguage }
    }

    var body: some View {
        let _ = displayLocale
        NavigationStack {
            ZStack {
                translationForm
                    // 폼만 교체하고 세션 및 화면 수명은 상위 컨테이너에서 유지합니다.
                    .id(formStage)
            }
            .background {
                if let attempt = activeAttempt,
                   let target = languages.first(where: { $0.minimalIdentifier == attempt.languages.targetLanguage }) {
                    SubtitleTranslationTaskHost(attempt: attempt,
                        source: languages.first { $0.minimalIdentifier == attempt.languages.sourceLanguage },
                        target: target, action: translate)
                        .id(attempt.id)
                }
            }
            .navigationTitle(replacementGroup == nil ? FrameLocalization.text("자막 번역") : FrameLocalization.text("그룹 다시 번역"))
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: "자막 번역 취소") {
                        cancelRequest(); dismiss()
                    }
                }
            }
        }
        .alert(FrameLocalization.text("사용자 지정 색상"), isPresented: $showColorHexEditor) {
            TextField("RRGGBB", text: $colorHexDraft)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(FrameLocalization.text("취소"), role: .cancel) {}
            Button(FrameLocalization.text("적용")) {
                if let hex = OverlayArtwork.normalizedHex(colorHexDraft) { color = hex }
            }.disabled(OverlayArtwork.normalizedHex(colorHexDraft) == nil)
        } message: {
            Text(FrameLocalization.text("6자리 HEX 색상 코드를 입력하세요. 예: #FF6347"))
        }
        .interactiveDismissDisabled(isTranslating)
        .task { await loadLanguages() }
        .onDisappear { cancelRequest() }
        .alert(FrameLocalization.text("번역할 수 없습니다"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(FrameLocalization.text("확인"), role: .cancel) { errorMessage = nil }
        } message: { Text(FrameLocalization.text(errorMessage ?? "")) }
    }

    private var translationForm: some View {
        Form {
            // 새 번역을 시작하면 상단에서 진행 상태를 먼저 보여 줍니다.
            if isTranslating {
                Section(FrameLocalization.text("번역 진행 상황")) {
                    ProgressView(value: Double(results.count), total: Double(max(1, requested.count)))
                    Text(FrameLocalization.format("%@/%@개 · %@%%", String(describing: results.count), String(describing: requested.count), String(describing: Int(Double(results.count) / Double(max(1, requested.count)) * 100))))
                    Text(FrameLocalization.text("언어 모델이 필요하면 시스템 다운로드 안내가 표시됩니다.")).font(.footnote).foregroundStyle(.secondary)
                    Button(FrameLocalization.text("번역 중단"), role: .destructive) { cancelRequest() }
                }
            }
            if !ready { setup }
            else { resultPreview }
            if !ready {
                Button(FrameLocalization.text("번역 미리보기")) { begin() }
                    .buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(!canStart)
            } else {
                Button(FrameLocalization.text("타임라인에 적용")) { apply() }
                    .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    .disabled(requested.isEmpty || requested.contains { (results[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                Button(FrameLocalization.text("번역 설정으로 돌아가기")) { cancelRequest() }
            }
        }
    }

    private var setup: some View {
        Group {
            Section(FrameLocalization.text("언어")) {
                Picker(FrameLocalization.text("원본 언어"), selection: Binding(get: { sourceLanguage }, set: { language in
                    sourceLanguage = language
                    onLanguageChange(languageSettings)
                })) {
                    Text(FrameLocalization.text("자동 감지")).tag("")
                    translationLanguageOptions(.translationSource)
                }
                Picker(FrameLocalization.text("번역 언어"), selection: Binding(get: { targetLanguage }, set: { language in
                    targetLanguage = language
                    onLanguageChange(languageSettings)
                })) {
                    Text(FrameLocalization.text("선택")).tag("")
                    translationLanguageOptions(.translationTarget)
                }
                if languages.isEmpty { Text(FrameLocalization.text("지원 언어 확인 중…")).foregroundStyle(.secondary) }
            }.disabled(languages.isEmpty)
            Section(FrameLocalization.text("번역 범위")) {
                if replacementGroup != nil {
                    Text(FrameLocalization.text("그룹의 원문 전체를 다시 번역하며 기존 번역 자막의 위치와 스타일을 유지합니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker(FrameLocalization.text("대상"), selection: $scope) {
                        ForEach(SubtitleTranslationScope.allCases) { value in Text(FrameLocalization.text(value.rawValue)).tag(value) }
                    }.pickerStyle(.segmented)
                    if scope == .selected {
                        ForEach(SubtitleTranslationPolicy.eligible(items)) { item in
                            Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                                if value { selected.insert(item.id) } else { selected.remove(item.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.text ?? "").lineLimit(2)
                                    Text(FrameLocalization.format("%@ · %@", String(describing: item.interval(duration: duration).lowerBound.timeLabel), String(describing: FrameLocalization.text(item.subtitleRole == "caption" ? "자막" : "텍스트"))))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        Toggle(FrameLocalization.text("제목 및 직접 추가한 텍스트도 번역"), isOn: $includeGeneralText)
                        Text(FrameLocalization.text("끄면 자동 생성하거나 SRT에서 가져온 자막만 번역합니다. 켜면 제목, 직접 추가한 텍스트, 이전에 만든 자막이나 번역본도 포함합니다."))
                            .font(.footnote).foregroundStyle(.secondary)
                        if scope == .range {
                            TextField(FrameLocalization.text("시작 (초)"), value: $rangeStart, format: .number).keyboardType(.decimalPad)
                            TextField(FrameLocalization.text("종료 (초)"), value: $rangeEnd, format: .number).keyboardType(.decimalPad)
                            Text(FrameLocalization.format("0 ~ %@ · 범위와 겹치는 자막 전체를 번역합니다.", duration.timeLabel)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(FrameLocalization.format("번역 대상 %lld개", Int64(targets.count))).font(.footnote).foregroundStyle(.secondary)
                if targets.isEmpty {
                    Text(verbatim: replacementGroup == nil ? FrameLocalization.text("자막을 선택하거나 다른 텍스트도 번역하도록 설정하세요.") :
                        FrameLocalization.text("그룹을 변경할 수 없습니다")).font(.footnote)
                }
            }
            Section(FrameLocalization.text("문맥 번역")) {
                Toggle(FrameLocalization.text("이어지는 자막을 함께 번역"), isOn: $useContext)
                Text(FrameLocalization.text("같은 트랙에서 이어지는 자막을 묶어 번역합니다. 자동 감지에서는 원본 언어 정보가 같은 자막만 묶습니다. 구분을 확인할 수 없으면 개별 번역합니다."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if replacementGroup == nil { displayOptions }
        }.disabled(isTranslating)
    }

    private var displayOptions: some View {
        Section(FrameLocalization.text("번역 자막 배치 · 스타일")) {
            Toggle(FrameLocalization.text("원본과 번역 함께 표시"), isOn: $keepOriginal)
            if keepOriginal {
                Picker(FrameLocalization.text("번역 위치"), selection: $verticalOffset) {
                    Text(FrameLocalization.text("원본 위")).tag(-0.12)
                    Text(FrameLocalization.text("원본 아래")).tag(0.12)
                    Text(FrameLocalization.text("같은 위치")).tag(0.0)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(FrameLocalization.text("글자 크기"))
                    Spacer()
                    Text(verbatim: scaleMultiplier == 1 ? FrameLocalization.text("원본 · 100%") : "\(Int((scaleMultiplier * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(.secondary)
                    Button(FrameLocalization.text("원본")) { scaleMultiplier = 1 }.buttonStyle(.borderless)
                }
                Slider(value: $scaleMultiplier, in: 0.5...2.0, step: 0.05) {
                    Text(FrameLocalization.text("글자 크기"))
                } minimumValueLabel: { Text("50%").font(.caption) }
                  maximumValueLabel: { Text("200%").font(.caption) }
                Text(FrameLocalization.text("원본 대비 비율입니다. 편집기의 크기 한도 안에서 적용됩니다."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(FrameLocalization.text("글자 색상"))
                SharedTextColorControls(current: currentSubtitleColor, transparent: false,
                    selectedHex: OverlayArtwork.hexString(for: currentSubtitleColor) ?? "FFFFFF",
                    resetLabel: "원본 유지", isReset: color.isEmpty,
                    onColor: { color = $0 },
                    onHex: {
                        colorHexDraft = OverlayArtwork.hexString(for: currentSubtitleColor) ?? "FFFFFF"
                        showColorHexEditor = true
                    }, onReset: { color = "" })
                SharedTextColorSwatches(selectedHex: color.isEmpty ? nil : color,
                    label: "글자색", onColor: { color = $0 })
                    .editorBrowsePosition($colorBrowseMemory, key: EditorBrowseKey(page: "subtitle.colors"), anchor: .leading)
                    .frame(height: 83)
            }
            Text(FrameLocalization.text("배치와 스타일은 적용 시 일괄 반영됩니다. 기존 표시 시간은 유지됩니다.")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var currentSubtitleColor: UIColor {
        if let custom = OverlayArtwork.color(hex: color), !color.isEmpty { return custom }
        if let item = (ready ? requested : targets).first {
            return OverlayArtwork.textForegroundColor(for: item)
        }
        return .white
    }

    private var resultPreview: some View {
        Group {
            Section(FrameLocalization.format("번역 결과 · %@개", String(describing: requested.count))) {
                if useContext {
                    Text(FrameLocalization.format("문맥 번역 %@개 · 개별 번역 %@개", String(contextMatched), String(requested.count - contextMatched)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(requested) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: item.interval(duration: duration).lowerBound.timeLabel).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: item.text ?? "").font(.subheadline).foregroundStyle(.secondary)
                        TextField(FrameLocalization.text("번역 내용"), text: Binding(get: { results[item.id] ?? "" },
                            set: { results[item.id] = $0 }), axis: .vertical)
                            .lineLimit(1...5)
                        if replacementGroup == nil {
                            Text(verbatim: results[item.id] ?? "")
                                .font(.system(size: CGFloat(18 * (scaleMultiplier == 1 ? item.safeScale : min(2, max(0.35, item.safeScale * scaleMultiplier))))))
                                .foregroundStyle(Color(uiColor: color.isEmpty ? OverlayArtwork.textForegroundColor(for: item) : (OverlayArtwork.color(hex: color) ?? .white)))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(8)
                                .background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                                .accessibilityLabel(FrameLocalization.text("글자 크기와 색상 예시"))
                        }
                    }.padding(.vertical, 3)
                }
            }
            if replacementGroup == nil { displayOptions }
        }
    }

    @MainActor private func loadLanguages() async {
        guard !initialized else { return }
        initialized = true
        selected = initialSelection
        scope = initialSelection.isEmpty ? .all : .selected
        rangeEnd = duration
        let supported = await LanguageAvailability().supportedLanguages.sorted { name($0) < name($1) }
        guard !Task.isCancelled else { return }
        let restored = SubtitleTranslationLanguageSettings.restored(savedLanguages,
            supportedIdentifiers: supported.map(\.minimalIdentifier))
        sourceLanguage = restored.sourceLanguage
        if let group = replacementGroup {
            if group.languages.count == 1, let language = group.languages.first,
               supported.contains(where: { $0.minimalIdentifier == language }) { targetLanguage = language }
            else { targetLanguage = "" }
            if sourceLanguage == targetLanguage { sourceLanguage = "" }
        } else { targetLanguage = restored.targetLanguage }
        languages = supported
        if languages.isEmpty { errorMessage = "이 기기에서 사용 가능한 번역 언어를 확인하지 못했습니다." }
    }

    private func begin() {
        guard canStart else { return }
        requested = targets
        results = [:]; ready = false; errorMessage = nil; contextMatched = 0
        let attempt = SubtitleTranslationAttempt(languages: languageSettings, useContext: useContext)
        activeAttempt = attempt
        // 기본 언어 조합으로 처음 번역하더라도 다음 진입에서 그대로 사용합니다.
        onLanguageChange(attempt.languages)
    }

    @MainActor private func translate(_ session: TranslationSession, attempt: SubtitleTranslationAttempt) async {
        // 실행 시작 시 캡처한 요청 ID를 사용해 늦게 시작하거나 돌아온 이전 세션을 무시합니다.
        guard activeAttempt == attempt else { return }
        defer {
            if activeAttempt == attempt, Task.isCancelled { cancelRequest() }
        }
        guard !Task.isCancelled else { return }
        let batch = requested
        guard !batch.isEmpty else { return }
        do {
            if let source = languages.first(where: { $0.minimalIdentifier == attempt.languages.sourceLanguage }),
               let target = languages.first(where: { $0.minimalIdentifier == attempt.languages.targetLanguage }) {
                let status = await LanguageAvailability().status(from: source, to: target)
                guard activeAttempt == attempt, !Task.isCancelled else { return }
                guard status != .unsupported else {
                    cancelRequest(); errorMessage = "선택한 언어 조합은 지원되지 않습니다."
                    return
                }
            }
            let windows = SubtitleContextWindow.plan(batch, rows: rows, duration: duration,
                sourceLanguage: attempt.languages.sourceLanguage, enabled: attempt.useContext)
            var pending: [CanvasOverlay] = []
            for window in windows {
                try Task.checkCancellation()
                guard activeAttempt == attempt else { return }
                if let marked = window.markedText {
                    if !pending.isEmpty {
                        try await translateIndividually(pending, session: session, attempt: attempt)
                        pending = []
                    }
                    guard activeAttempt == attempt, !Task.isCancelled else { return }
                    // 하나의 요청으로 인접 자막을 전달하여 번역 엔진이 앞뒤 문맥을 이용할 수 있게 합니다.
                    // 엔진이 경계를 수정했거나 실패하면 원래 UUID별 개별 번역으로 복귀합니다.
                    var matched: [UUID: String]?
                    do {
                        let response = try await session.translate(marked)
                        matched = window.decode(response.targetText)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try Task.checkCancellation()
                        guard activeAttempt == attempt else { return }
                        // 일반 요청으로 재시도하여 경계/길이 관련 실패를 격리합니다.
                    }
                    guard activeAttempt == attempt, !Task.isCancelled else { return }
                    if let matched {
                        results.merge(matched) { _, latest in latest }
                        contextMatched += matched.count
                    } else {
                        try await translateIndividually(window.items, session: session, attempt: attempt)
                    }
                } else {
                    pending.append(contentsOf: window.items)
                    if pending.count >= 24 {
                        try await translateIndividually(pending, session: session, attempt: attempt)
                        pending = []
                    }
                }
            }
            if !pending.isEmpty { try await translateIndividually(pending, session: session, attempt: attempt) }
            guard activeAttempt == attempt, !Task.isCancelled else { return }
            guard batch.allSatisfy({ !(results[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                cancelRequest(); errorMessage = "일부 자막을 번역하지 못했습니다. 언어를 확인해 주세요."; return
            }
            ready = true; activeAttempt = nil
        } catch {
            guard activeAttempt == attempt else { return }
            cancelRequest()
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
        }
    }

    @MainActor private func translateIndividually(_ items: [CanvasOverlay], session: TranslationSession,
                                                  attempt: SubtitleTranslationAttempt) async throws {
        try Task.checkCancellation()
        guard activeAttempt == attempt else { return }
        if attempt.languages.sourceLanguage.isEmpty {
            // 언어가 섞일 수 있는 자동 감지는 기존 항목별 요청을 유지합니다.
            for item in items {
                try Task.checkCancellation()
                guard activeAttempt == attempt else { return }
                let response = try await session.translate(item.text ?? "")
                guard activeAttempt == attempt, !Task.isCancelled else { return }
                results[item.id] = response.targetText
            }
            return
        }
        for offset in stride(from: 0, to: items.count, by: 24) {
            try Task.checkCancellation()
            guard activeAttempt == attempt else { return }
            let window = items[offset..<min(items.count, offset + 24)]
            let ids = Set(window.map(\.id))
            let requests = window.map { TranslationSession.Request(sourceText: $0.text ?? "", clientIdentifier: $0.id.uuidString) }
            var completed: [UUID: String] = [:]
            for try await response in session.translate(batch: requests) {
                try Task.checkCancellation()
                guard activeAttempt == attempt else { return }
                if let identifier = response.clientIdentifier, let id = UUID(uuidString: identifier),
                   ids.contains(id), !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    completed[id] = response.targetText
                }
            }
            for item in window where completed[item.id] == nil {
                try Task.checkCancellation()
                guard activeAttempt == attempt else { return }
                let response = try await session.translate(item.text ?? "")
                guard activeAttempt == attempt, !Task.isCancelled else { return }
                completed[item.id] = response.targetText
            }
            guard activeAttempt == attempt, !Task.isCancelled else { return }
            results.merge(completed) { _, latest in latest }
        }
    }

    private func cancelRequest() {
        // 실행별 호스트를 제거해 이전 세션을 종료하고 응답을 무효화합니다.
        // 언어·번역 범위·배치 설정은 유지해 즉시 다시 시작할 수 있습니다.
        activeAttempt = nil
        ready = false; requested = []; results = [:]; contextMatched = 0
    }

    @ViewBuilder
    private func translationLanguageOptions(_ scope: EditorRecentUsage.Scope) -> some View {
        let recent = EditorRecentUsage.ordered(languages, ids: EditorRecentUsage.ids(scope, in: recentUsageData), id: \.minimalIdentifier)
        let recentIDs = Set(recent.map(\.minimalIdentifier))
        if !recent.isEmpty {
            Section(FrameLocalization.text("최근 사용")) {
                ForEach(recent, id: \.minimalIdentifier) { language in
                    Text(verbatim: name(language)).tag(language.minimalIdentifier)
                }
            }
        }
        ForEach(languages.filter { !recentIDs.contains($0.minimalIdentifier) }, id: \.minimalIdentifier) { language in
            Text(verbatim: name(language)).tag(language.minimalIdentifier)
        }
    }

    private func apply() {
        let translated = requested.map { results[$0.id] ?? "" }
        if onApply(requested, translated, options) {
            EditorRecentUsage.remember(sourceLanguage, scope: .translationSource)
            EditorRecentUsage.remember(targetLanguage, scope: .translationTarget)
            dismiss()
        }
        else { errorMessage = "번역 중 원본이 변경되었거나 결과가 비어 있거나 저장하지 못했습니다. 다시 확인해 주세요." }
    }
}

// 매 시도마다 고유한 View ID와 별도의 구성 상태를 사용합니다.
// 같은 언어 조합으로 재시도해도 이전 translationTask의 수명을 재사용하지 않습니다.
@available(iOS 18.0, macCatalyst 26.0, *)
private struct SubtitleTranslationTaskHost: View {
    let attempt: SubtitleTranslationAttempt
    let action: @MainActor (TranslationSession, SubtitleTranslationAttempt) async -> Void
    @State private var configuration: TranslationSession.Configuration?

    init(attempt: SubtitleTranslationAttempt, source: Locale.Language?, target: Locale.Language,
         action: @escaping @MainActor (TranslationSession, SubtitleTranslationAttempt) async -> Void) {
        self.attempt = attempt
        self.action = action
        _configuration = State(initialValue: TranslationSession.Configuration(source: source, target: target))
    }

    var body: some View {
        Color.clear
            .translationTask(configuration) { session in await action(session, attempt) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#endif

// 번역 모델이 지원되지 않는 OS에서도 저장된 그룹은 관리할 수 있습니다.
struct SubtitleGroupManager: View {
    let items: [CanvasOverlay]
    let duration: Double
    let initialGroupID: UUID?
    let onAction: (SubtitleTranslationGroup, SubtitleGroupAction) -> Bool
    let onRetranslate: (SubtitleTranslationGroup) -> Bool
    let onExport: (SubtitleTranslationGroup) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var path: [UUID]
    @State private var pendingDelete: SubtitleTranslationGroup?
    @State private var pendingUngroup: SubtitleTranslationGroup?
    @State private var failed = false

    init(items: [CanvasOverlay], duration: Double, initialGroupID: UUID?,
         onAction: @escaping (SubtitleTranslationGroup, SubtitleGroupAction) -> Bool,
         onRetranslate: @escaping (SubtitleTranslationGroup) -> Bool,
         onExport: @escaping (SubtitleTranslationGroup) -> Bool) {
        self.items = items; self.duration = duration; self.initialGroupID = initialGroupID
        self.onAction = onAction; self.onRetranslate = onRetranslate; self.onExport = onExport
        _path = State(initialValue: initialGroupID.map { [$0] } ?? [])
    }

    private var groups: [SubtitleTranslationGroup] { SubtitleTranslationGroup.groups(items, duration: duration) }

    private func languageName(_ group: SubtitleTranslationGroup) -> String {
        let names = group.languages.map { locale.localizedString(forIdentifier: $0) ?? $0 }
        return names.isEmpty ? FrameLocalization.text("언어 정보 없음") : names.joined(separator: " · ")
    }

    var body: some View {
        let _ = locale
        NavigationStack(path: $path) {
            List {
                Section {
                    Text(FrameLocalization.text("번역 그룹은 한 번의 번역으로 생성된 자막입니다. 원문은 별도로 보존되며 그룹 조작은 번역본에만 적용됩니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if groups.isEmpty {
                    ContentUnavailableView(FrameLocalization.text("번역 그룹 없음"), systemImage: "character.bubble",
                        description: Text(FrameLocalization.text("원본과 번역을 함께 표시하도록 번역하면 그룹이 생성됩니다.")))
                }
                ForEach(groups) { group in
                    NavigationLink(value: group.id) { groupSummary(group) }
                }
            }
            .navigationTitle(FrameLocalization.text("번역 그룹 관리"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: "닫기") { dismiss() }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let group = groups.first(where: { $0.id == id }) {
                    groupDetail(group)
                } else {
                    ContentUnavailableView(FrameLocalization.text("번역 그룹 없음"), systemImage: "character.bubble")
                }
            }
        }
        .tint(AppTheme.accent)
        .alert(FrameLocalization.text("번역 그룹 삭제"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { group in
            Button(FrameLocalization.text("취소"), role: .cancel) { pendingDelete = nil }
            Button(FrameLocalization.text("삭제"), role: .destructive) { commit(group, .delete); pendingDelete = nil }
        } message: { _ in
            Text(FrameLocalization.text("이 그룹의 번역 자막만 삭제합니다. 원문과 다른 그룹은 유지됩니다."))
        }
        .alert(FrameLocalization.text("번역 그룹 해제"), isPresented: Binding(get: { pendingUngroup != nil }, set: { if !$0 { pendingUngroup = nil } }),
               presenting: pendingUngroup) { group in
            Button(FrameLocalization.text("취소"), role: .cancel) { pendingUngroup = nil }
            Button(FrameLocalization.text("그룹 해제")) { commit(group, .ungroup); pendingUngroup = nil }
        } message: { _ in
            Text(FrameLocalization.text("그룹 연결만 해제합니다. 모든 자막과 원문 연결은 그대로 유지됩니다."))
        }
        .alert(FrameLocalization.text("그룹을 변경할 수 없습니다"), isPresented: $failed) {
            Button(FrameLocalization.text("확인"), role: .cancel) {}
        } message: {
            Text(FrameLocalization.text("그룹이나 원문이 변경되었거나 잠겨 있거나 저장하지 못했습니다. 다시 확인해 주세요."))
        }
    }

    private func groupSummary(_ group: SubtitleTranslationGroup) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: languageName(group)).font(.headline)
                Spacer()
                if group.anyLocked { Image(systemName: "lock").accessibilityLabel(FrameLocalization.text("잠금")) }
                if group.allHidden { Image(systemName: "eye.slash").accessibilityLabel(FrameLocalization.text("숨김")) }
            }
            Text(FrameLocalization.format("번역 자막 %@개", String(group.members.count)))
                .font(.caption).foregroundStyle(.secondary)
            if let first = group.members.first {
                Text(verbatim: first.text ?? "").lineLimit(2)
            }
        }.padding(.vertical, 3)
    }

    private func groupDetail(_ group: SubtitleTranslationGroup) -> some View {
        let lookup = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let canRetranslate = SubtitleTranslationSupport.isAvailable &&
            group.retranslationSources(in: items, duration: duration) != nil
        return List {
            Section {
                groupSummary(group)
                Button(FrameLocalization.text("그룹 모두 표시")) { commit(group, .visibility(hidden: false)) }
                    .disabled(group.anyLocked || group.members.allSatisfy { $0.hidden != true })
                Button(FrameLocalization.text("그룹 모두 숨기기")) { commit(group, .visibility(hidden: true)) }
                    .disabled(group.anyLocked || group.allHidden)
                Button(FrameLocalization.text("그룹 모두 잠그기")) { commit(group, .lock(locked: true)) }
                    .disabled(group.allLocked)
                Button(FrameLocalization.text("그룹 모두 잠금 해제")) { commit(group, .lock(locked: false)) }
                    .disabled(!group.anyLocked)
                Button(FrameLocalization.text("그룹 다시 번역")) { if !onRetranslate(group) { failed = true } }
                    .disabled(!canRetranslate)
                if !canRetranslate {
                    Text(FrameLocalization.text("다시 번역하려면 지원 OS와 잠금·숨김이 없는 번역본, 시간이 일치하는 원문 연결이 모두 필요합니다. 이전 그룹의 원문은 자동 추정하지 않습니다."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(FrameLocalization.text("그룹 SRT 내보내기")) { if !onExport(group) { failed = true } }
                Text(FrameLocalization.text("그룹 SRT에는 숨긴 번역 자막도 포함됩니다.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(FrameLocalization.text("원문 및 번역")) {
                ForEach(group.members) { member in
                    memberRow(member, source: member.subtitleTranslationSourceID.flatMap { lookup[$0] })
                }
            }
            Section {
                Button(FrameLocalization.text("그룹 해제")) { pendingUngroup = group }.disabled(group.anyLocked)
                Button(FrameLocalization.text("번역 그룹 삭제"), role: .destructive) { pendingDelete = group }.disabled(group.anyLocked)
            }
        }
        .navigationTitle(FrameLocalization.text("번역 그룹 관리"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func memberRow(_ member: CanvasOverlay, source: CanvasOverlay?) -> some View {
        let interval = member.interval(duration: duration)
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: interval.lowerBound.timeLabel + " – " + interval.upperBound.timeLabel)
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if let source {
                Text(FrameLocalization.text("원문")).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: source.text ?? "").font(.subheadline)
                if source.interval(duration: duration) != interval {
                    Text(FrameLocalization.text("원문과 번역 시간이 다릅니다.")).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(FrameLocalization.text("연결된 원문 없음")).font(.caption).foregroundStyle(.secondary)
            }
            Text(FrameLocalization.text("번역 내용")).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: member.text ?? "")
            HStack {
                if member.hidden == true { Label(FrameLocalization.text("숨김"), systemImage: "eye.slash") }
                if member.locked == true { Label(FrameLocalization.text("잠금"), systemImage: "lock") }
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }

    private func commit(_ group: SubtitleTranslationGroup, _ action: SubtitleGroupAction) {
        guard onAction(group, action) else { failed = true; return }
        if action == .delete || action == .ungroup { path = [] }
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


// 음성 인식 언어는 기기가 제공하는 목록을 사용하며 서버 인식으로 전환하지 않습니다.
struct CaptionLanguagePicker: View {
    @AppStorage(EditorRecentUsage.key) private var recentUsageData = Data()
    let translateAfter: Bool
    @Binding var useMixedAudio: Bool
    @Binding var shortSegments: Bool
    let duration: Double
    let selectedRange: Range<Double>?
    let onSelect: (String, Range<Double>) -> Void
    @Environment(\.locale) private var displayLocale
    private enum Scope: String { case entire, selected, custom }
    @State private var scope = Scope.entire
    @State private var start = 0.0
    @State private var end = 0.0

    private var chosenRange: Range<Double>? {
        switch scope {
        case .entire: return CaptionRecognitionPolicy.scope(nil, duration: duration)
        case .selected: return selectedRange.flatMap { CaptionRecognitionPolicy.scope($0, duration: duration) }
        case .custom:
            guard start.isFinite, end.isFinite, end > start, start >= 0, end <= duration else { return nil }
            return start..<end
        }
    }
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var locales: [CaptionLanguageCatalog.Entry] = []
    @State private var reloadRevision = UUID()
    @State private var showAllLanguages = false
    @State private var settingsHelp = false
    @State private var loaded = false

    private func displayName(_ entry: CaptionLanguageCatalog.Entry) -> String {
        displayLocale.localizedString(forIdentifier: entry.id) ?? entry.id
    }

    private var filtered: [CaptionLanguageCatalog.Entry] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTerm = term.replacingOccurrences(of: "_", with: "-")
        return locales.filter { entry in
            (showAllLanguages || entry.offline) &&
            (term.isEmpty || displayName(entry).localizedCaseInsensitiveContains(term)
                || entry.id.localizedCaseInsensitiveContains(normalizedTerm)
                || (Locale(identifier: entry.id).localizedString(forIdentifier: entry.id) ?? "").localizedCaseInsensitiveContains(term))
        }
    }

    private var recentLanguages: [CaptionLanguageCatalog.Entry] {
        EditorRecentUsage.ordered(filtered.filter(\.offline),
            ids: EditorRecentUsage.ids(.caption, in: recentUsageData), id: \.id)
    }

    private func languageRow(_ entry: CaptionLanguageCatalog.Entry) -> some View {
        Button {
            guard let range = chosenRange else { return }
            onSelect(entry.recognitionIdentifier, range)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: displayName(entry))
                Text(verbatim: entry.offline ? entry.id : FrameLocalization.format("%@ · 오프라인 미지원", entry.id))
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.disabled(!entry.offline || chosenRange == nil)
    }

    var body: some View {
        let _ = displayLocale
        let recent = recentLanguages
        let recentIDs = Set(recent.map(\.id))
        return NavigationStack {
            List {
                Section {
                    Text(FrameLocalization.text("자동 자막은 기기에서 음성을 처리하며 소음과 작은 목소리를 자동 보정합니다. iOS 26 이상에서는 Apple 음성 모델이 필요할 때 다운로드될 수 있습니다. 인식 자체는 오프라인으로 처리합니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button { settingsHelp = true } label: {
                        Label(FrameLocalization.text("음성 언어 추가 및 설정"), systemImage: "gearshape")
                    }
                    Button { Task { await reloadLanguages() } } label: {
                        Label(FrameLocalization.text("언어 목록 새로고침"), systemImage: "arrow.clockwise")
                    }
                    Toggle(FrameLocalization.text("지원 언어 모두 보기"), isOn: $showAllLanguages)
                }
                Section(FrameLocalization.text("인식 범위")) {
                    Picker(FrameLocalization.text("인식 범위"), selection: $scope) {
                        Text(FrameLocalization.text("전체 프로젝트")).tag(Scope.entire)
                        if selectedRange != nil { Text(FrameLocalization.text("선택 클립")).tag(Scope.selected) }
                        Text(FrameLocalization.text("직접 시간 지정")).tag(Scope.custom)
                    }
                    if scope == .custom {
                        HStack {
                            Text(FrameLocalization.text("시작 시간 (초)"))
                            TextField(FrameLocalization.text("시작"), value: $start, format: .number.precision(.fractionLength(0...3)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        HStack {
                            Text(FrameLocalization.text("종료 시간 (초)"))
                            TextField(FrameLocalization.text("종료"), value: $end, format: .number.precision(.fractionLength(0...3)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        if chosenRange == nil { Text(FrameLocalization.text("프로젝트 안에서 시작보다 큰 종료 시간을 입력해 주세요.")).foregroundStyle(.orange) }
                    }
                    if let range = chosenRange {
                        Text(verbatim: range.lowerBound.timeLabel + " – " + range.upperBound.timeLabel)
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Section(FrameLocalization.text("인식 설정")) {
                    Toggle(FrameLocalization.text("전체 오디오 믹스 인식"), isOn: $useMixedAudio)
                    Text(FrameLocalization.text("켜면 원본 소리, PIP, 내레이션과 편집된 음량을 함께 인식합니다. 끄면 메인 영상 원본 음성을 인식합니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle(FrameLocalization.text("짧은 강조 자막"), isOn: $shortSegments)
                    Text(FrameLocalization.text("음성 인식기가 반환하는 실제 구간별로 짧은 강조 자막을 만듭니다. 기기와 언어에 따라 단어 대신 문구 단위가 될 수 있습니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !recent.isEmpty {
                    Section(FrameLocalization.text("최근 사용")) { ForEach(recent) { languageRow($0) } }
                }
                Section(FrameLocalization.text("음성 언어")) {
                    if !loaded { ProgressView(FrameLocalization.text("지원 언어 확인 중…")) }
                    else if filtered.isEmpty {
                        Text(verbatim: search.isEmpty ? FrameLocalization.text("사용 가능한 오프라인 음성 인식 언어가 없습니다.") : FrameLocalization.text("검색 결과가 없습니다."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered.filter { !recentIDs.contains($0.id) }) { entry in
                        languageRow(entry)
                    }
                }
            }
            .searchable(text: $search, prompt: Text(FrameLocalization.text("언어 검색")))
            .navigationTitle(translateAfter ? FrameLocalization.text("자동 자막 및 번역") : FrameLocalization.text("자동 자막"))
            .tint(AppTheme.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: "자동 자막 언어 선택 취소") { dismiss() }
                }
            }
            .alert(FrameLocalization.text("음성 언어 추가 및 설정"), isPresented: $settingsHelp) {
                Button(FrameLocalization.text("FRAME 설정 열기")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button(FrameLocalization.text("닫기"), role: .cancel) {}
            } message: {
                Text(FrameLocalization.text("기기의 설정에서 원하는 언어의 받아쓰기 및 음성 인식 권한을 확인하세요. 언어를 추가해도 오프라인 인식이 지원된다는 보장은 없습니다. 앱으로 돌아오면 언어 목록을 다시 확인합니다."))
            }
            .task { if end == 0 { end = duration }; await reloadLanguages() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await reloadLanguages() } }
            }
        }
    }

    @MainActor
    private func reloadLanguages() async {
        let revision = UUID()
        reloadRevision = revision
        let supported = SFSpeechRecognizer.supportedLocales()
        let offline = supported.filter {
            SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true
        }.map(\.identifier)
        var modern: [String] = []
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), SpeechTranscriber.isAvailable {
            modern = (await SpeechTranscriber.supportedLocales).map(\.identifier)
        }
        #endif
        guard !Task.isCancelled, reloadRevision == revision else { return }
        locales = CaptionLanguageCatalog.entries(legacy: supported.map(\.identifier),
            legacyOffline: offline, modern: modern).sorted {
                let order = displayName($0).localizedStandardCompare(displayName($1))
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        loaded = true
    }
}


// 텍스트 입력 전용 언어 목록. 실제 지원 언어와 지역만 알려진 미지원 언어를 구분합니다.
struct TextDictationLanguagePicker: View {
    @Environment(\.locale) private var frameDisplayLocale
    @AppStorage(EditorRecentUsage.key) private var recentUsageData = Data()
    @Binding var selection: String
    let onSelect: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var entries: [CaptionLanguageCatalog.Entry] = []
    @State private var search = ""
    @State private var loading = true
    @State private var revision = UUID()

    private var filtered: [CaptionLanguageCatalog.Entry] {
        guard !search.isEmpty else { return entries }
        return entries.filter {
            displayName($0).localizedCaseInsensitiveContains(search) ||
            $0.id.localizedCaseInsensitiveContains(search)
        }
    }

    private func displayName(_ entry: CaptionLanguageCatalog.Entry) -> String {
        FrameLocalization.currentLocale.localizedString(forIdentifier: entry.id) ?? entry.id
    }

    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            List {
                systemLanguageSection
                if !recentLanguages.isEmpty {
                    Section(FrameLocalization.text("최근 사용")) {
                        ForEach(recentLanguages) { entry in
                            Button { choose(entry.recognitionIdentifier) } label: { languageRow(entry) }
                        }
                    }
                }
                supportedLanguageSection
                unsupportedLanguageSection
            }
            .searchable(text: $search, prompt: Text(FrameLocalization.text("언어 검색")))
            .navigationTitle(FrameLocalization.text("음성 입력 언어"))
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: "음성 입력 언어 닫기") { dismiss() }
                }
            }
            .task { await reload() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await reload() } }
            }
        }
    }

    private var systemLanguageSection: some View {
        Section {
            Button {
                choose("")
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(FrameLocalization.text("시스템 언어"))
                        Text(FrameLocalization.currentLocale.localizedString(forIdentifier: TextDictationPolicy.requestedLocale("").identifier)
                             ?? TextDictationPolicy.requestedLocale("").identifier)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selection.isEmpty { Image(systemName: "checkmark") }
                }
            }
            Button(FrameLocalization.text("지원 언어 다시 확인")) { Task { await reload() } }
            Button(FrameLocalization.text("FRAME 설정 열기")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } footer: {
            Text(FrameLocalization.text("기기 내 인식만 사용합니다. 최신 OS에서 언어 모델을 처음 준비할 때 다운로드가 필요할 수 있습니다. 구형 OS에서는 시스템 설정의 키보드 및 받아쓰기/Siri 언어를 확인해 주세요. 관리 기기의 제한은 관리자에게 문의해야 합니다."))
        }
    }

    private var recentLanguages: [CaptionLanguageCatalog.Entry] {
        EditorRecentUsage.ordered(filtered.filter(\.offline),
            ids: EditorRecentUsage.ids(.dictation, in: recentUsageData), id: \.id)
    }

    private var supportedLanguageSection: some View {
        let ids = Set(recentLanguages.map(\.id))
        return Section(FrameLocalization.text("기기 내 음성 인식 지원 언어")) {
            if loading { ProgressView(FrameLocalization.text("지원 언어 확인 중…")) }
            else if filtered.filter(\.offline).isEmpty {
                Text(verbatim: search.isEmpty ? FrameLocalization.text("현재 확인된 지원 언어가 없습니다.") : FrameLocalization.text("검색 결과가 없습니다."))
                    .foregroundStyle(.secondary)
            }
            ForEach(filtered.filter { $0.offline && !ids.contains($0.id) }) { entry in
                Button { choose(entry.recognitionIdentifier) } label: {
                    languageRow(entry)
                }
            }
        }
    }

    @ViewBuilder
    private var unsupportedLanguageSection: some View {
        if !filtered.filter({ !$0.offline }).isEmpty {
            Section(FrameLocalization.text("현재 기기 내 인식 미지원")) {
                ForEach(filtered.filter { !$0.offline }) { entry in
                    languageRow(entry).foregroundStyle(.secondary).accessibilityHint(FrameLocalization.text("현재 선택할 수 없습니다."))
                }
            }
        }
    }

    private func languageRow(_ entry: CaptionLanguageCatalog.Entry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: displayName(entry))
                Text(verbatim: entry.offline ? entry.id : entry.id + FrameLocalization.text(" · 현재 오프라인 미지원"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !selection.isEmpty &&
                CaptionLanguageCatalog.canonicalIdentifier(selection).lowercased() == entry.id.lowercased() {
                Image(systemName: "checkmark")
            }
        }
    }

    private func choose(_ identifier: String) {
        selection = identifier
        EditorRecentUsage.remember(CaptionLanguageCatalog.canonicalIdentifier(identifier), scope: .dictation)
        onSelect()
        dismiss()
    }

    @MainActor
    private func reload() async {
        let current = UUID()
        revision = current
        loading = true
        let languages = await TextDictationController.supportedLanguages()
        guard !Task.isCancelled, revision == current else { return }
        entries = languages
        loading = false
    }
}

// 결과 수정 및 선택을 마친 뒤에만 자막 행을 한 번의 Undo로 추가합니다.
struct CaptionReviewPanel: View {
    @Environment(\.locale) private var frameDisplayLocale
    let review: CaptionGenerationReview
    let onApply: ([CaptionReviewRow]) -> Void
    let onCancel: () -> Void
    @State private var rows: [CaptionReviewRow]

    init(review: CaptionGenerationReview, onApply: @escaping ([CaptionReviewRow]) -> Void, onCancel: @escaping () -> Void) {
        self.review = review
        self.onApply = onApply
        self.onCancel = onCancel
        _rows = State(initialValue: CaptionReviewRow.rows(from: review.cues))
    }

    var body: some View {
        let _ = frameDisplayLocale
        let count = rows.filter { $0.included && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return NavigationStack {
            List {
                Section {
                    Text(FrameLocalization.format("선택한 자막 %lld개", count))
                    Text(FrameLocalization.text("인식된 문장을 수정하거나 제외할 수 있습니다. 적용하면 새 자막 트랙을 만들며 기존 자막은 보존합니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Button(FrameLocalization.text("전체 선택")) { for index in rows.indices { rows[index].included = true } }
                        Spacer()
                        Button(FrameLocalization.text("전체 해제")) { for index in rows.indices { rows[index].included = false } }
                    }.buttonStyle(.borderless)
                }
                ForEach($rows) { $row in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $row.included) {
                            Text(verbatim: row.original.start.timeLabel + " – " + row.original.end.timeLabel)
                                .font(.caption).monospacedDigit()
                        }
                        TextField(FrameLocalization.text("자막 내용"), text: $row.text, axis: .vertical)
                            .lineLimit(1...5)
                            .disabled(!row.included)
                    }.padding(.vertical, 4)
                }
            }
            .navigationTitle(FrameLocalization.text("자동 자막 검토"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(FrameLocalization.text("취소"), action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(FrameLocalization.text("적용")) { onApply(rows) }.disabled(count == 0)
                }
            }
        }
    }
}
