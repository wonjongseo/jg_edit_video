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

    func play(text: String, voice: AVSpeechSynthesisVoice, rateMultiplier: Double = 1) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = SpeechRatePolicy.utteranceRate(rateMultiplier)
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

// Audio-only TTS: the draft is local to this page and never creates a text overlay.
struct AudioSpeechGenerationPanel: View {
    @ObservedObject var dictation: TextDictationController
    @ObservedObject var audition: SpeechVoiceAudition
    let busy: Bool
    let prepareAudio: () -> Bool
    let restoreAudio: () -> Void
    let onGenerate: (String, String, Double) -> Void
    @Environment(\.locale) private var displayLocale
    @AppStorage("editor.speechGenerationLanguage") private var recentLanguage = ""
    @AppStorage("editor.speechGenerationVoice") private var recentVoice = ""
    @AppStorage("editor.dictation.language") private var dictationLanguage = ""
    @State private var draft = ""
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var language = ""
    @State private var voiceID = ""
    @State private var rate = 1.0
    @State private var loaded = false
    @State private var voiceQuery = ""
    @State private var showDictationLanguages = false
    @FocusState private var inputFocused: Bool

    private var languages: [String] {
        Set(voices.map(\.language)).sorted { languageName($0).localizedStandardCompare(languageName($1)) == .orderedAscending }
    }
    private var matchingVoices: [AVSpeechSynthesisVoice] {
        voices.filter { $0.language == language }.sorted {
            $0.name == $1.name ? $0.identifier < $1.identifier : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    private var selectedVoice: AVSpeechSynthesisVoice? {
        matchingVoices.first { $0.identifier == voiceID }
    }
    private var ready: Bool {
        !busy && !dictation.isBusy && selectedVoice != nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func languageName(_ identifier: String) -> String {
        displayLocale.localizedString(forIdentifier: identifier) ?? identifier
    }
    private func chooseLanguage(_ identifier: String) {
        language = identifier
        voiceID = matchingVoices.first(where: { $0.identifier == recentVoice })?.identifier ?? matchingVoices.first?.identifier ?? ""
        voiceQuery = ""
        audition.stop()
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(AppString.text.localized).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    if dictation.isBusy { dictation.stop(); return }
                    inputFocused = false
                    guard prepareAudio() else { return }
                    dictation.start(original: draft, localeIdentifier: dictationLanguage,
                        onUpdate: { draft = $0 }, onError: { _ in inputFocused = false },
                        restoreAudio: restoreAudio)
                } label: {
                    Image(systemName: dictation.isBusy ? "stop.fill" : "mic.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(dictation.isBusy ? Color.red : AppTheme.accent)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
                    .disabled(busy || dictation.phase == .finishing)
                    .accessibilityLabel(dictation.isBusy ? AppString.stopVoiceInput.localized : AppString.enterTextByVoice.localized)
                    .accessibilityIdentifier("editor.audioSpeech.microphone")
            }
            Group {
                if dictation.isBusy {
                    Text(verbatim: draft.isEmpty ? AppString.enterTextHere.localized : draft)
                        .foregroundStyle(draft.isEmpty ? AppTheme.secondaryText : AppTheme.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                        .textSelection(.enabled)
                } else {
                    TextField(AppString.enterTextHere.localized, text: $draft, axis: .vertical)
                        .lineLimit(3...8).focused($inputFocused)
                        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                        .disabled(busy)
                }
            }
            .padding(10).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityIdentifier("editor.audioSpeech.input")
            HStack(spacing: 8) {
                Text(verbatim: dictation.phase == .listening ? AppString.listening.localized :
                    dictation.phase == .preparing ? FrameLocalization.text(dictation.preparationStatus) :
                    dictation.phase == .finishing ? AppString.finalizingSpeechRecognition.localized : AppString.speakToEnterText.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 4)
                Button {
                    inputFocused = false; audition.stop(); showDictationLanguages = true
                } label: {
                    Label(dictationLanguage.isEmpty ? AppString.systemLanguage.localized : languageName(dictationLanguage), systemImage: "globe")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1).foregroundStyle(AppTheme.accent).frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(busy || dictation.isBusy)
                    .accessibilityLabel(AppString.dictationLanguage.localized)
                if inputFocused {
                    Button { inputFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                        .accessibilityLabel(AppString.hideKeyboard.localized)
                }
            }
            if let message = dictation.lastError {
                Text(FrameLocalization.text(message)).font(.system(size: 11)).foregroundStyle(.red)
            }
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(AppString.language.localized, selection: Binding(get: { language }, set: chooseLanguage)) {
                if languages.isEmpty { Text(AppString.select.localized).tag("") }
                ForEach(languages, id: \.self) { Text(verbatim: languageName($0)).tag($0) }
            }.pickerStyle(.menu).frame(minHeight: 44).disabled(languages.isEmpty)
            Rectangle().fill(AppTheme.line).frame(height: 1)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                TextField(AppString.uxSearchVoices.localized, text: $voiceQuery).font(.system(size: 13))
                if !voiceQuery.isEmpty {
                    Button { voiceQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                }
            }.padding(.horizontal, 10).frame(minHeight: 44)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 9))
            Picker(AppString.voice.localized, selection: $voiceID) {
                if matchingVoices.isEmpty { Text(AppString.select.localized).tag("") }
                ForEach(matchingVoices.filter { voiceQuery.isEmpty || $0.identifier == voiceID || $0.name.localizedCaseInsensitiveContains(voiceQuery) }, id: \.identifier) {
                    Text(verbatim: $0.name).tag($0.identifier)
                }
            }.pickerStyle(.menu).frame(minHeight: 44).disabled(matchingVoices.isEmpty)
            if !voiceQuery.isEmpty && !matchingVoices.contains(where: { $0.name.localizedCaseInsensitiveContains(voiceQuery) }) {
                Text(AppString.noResults.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if !loaded { Text(AppString.checkingSupportedLanguages.localized).font(.caption).foregroundStyle(AppTheme.secondaryText) }
            else if voices.isEmpty { Text(AppString.noSupportedVoicesAreAvailable.localized).font(.caption).foregroundStyle(AppTheme.secondaryText) }
            Rectangle().fill(AppTheme.line).frame(height: 1)
            HStack {
                Text(AppString.speed.localized).font(.system(size: 13, weight: .medium))
                Spacer()
                Text(verbatim: rate.formatted(.number.precision(.fractionLength(1))) + "×").monospacedDigit()
                    .font(.system(size: 13, weight: .semibold))
            }
            Slider(value: $rate, in: 0.5...1.5, step: 0.1).tint(AppTheme.accent)
                .accessibilityLabel(AppString.speed.localized)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
            .tint(AppTheme.accent).disabled(busy || dictation.isBusy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            inputCard
            voiceCard
            HStack(spacing: 8) {
                Button {
                    inputFocused = false
                    if audition.playing { audition.stop(); return }
                    guard let voice = selectedVoice, prepareAudio() else { return }
                    audition.play(text: draft.trimmingCharacters(in: .whitespacesAndNewlines), voice: voice, rateMultiplier: rate)
                } label: {
                    Label(audition.playing ? AppString.stopPreview.localized : AppString.previewAudio.localized,
                        systemImage: audition.playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AppTheme.primaryText)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).disabled(!ready)
                    .accessibilityIdentifier("editor.audioSpeech.preview")
                Button {
                    inputFocused = false
                    guard ready else { return }
                    audition.stop()
                    recentLanguage = language; recentVoice = voiceID
                    onGenerate(draft, voiceID, rate)
                } label: {
                    Label(AppString.addAudio.localized, systemImage: "plus")
                        .font(.system(size: 12, weight: .bold)).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AppTheme.accentForeground)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).disabled(!ready)
                    .accessibilityIdentifier("editor.audioSpeech.add")
            }
            if busy { EditorProgressStatus(title: AppString.generating.rawValue).frame(maxWidth: .infinity) }
        }
        .sheet(isPresented: $showDictationLanguages) {
            TextDictationLanguagePicker(selection: $dictationLanguage) { dictation.clearError() }
        }
        .task {
            guard !loaded else { return }
            voices = AVSpeechSynthesisVoice.speechVoices()
            let preferred = AVSpeechSynthesisVoice.currentLanguageCode()
            chooseLanguage(languages.contains(recentLanguage) ? recentLanguage :
                (languages.contains(preferred) ? preferred : languages.first ?? ""))
            loaded = true
        }
        .onChange(of: voiceID) { _, _ in audition.stop() }
        .onChange(of: rate) { _, _ in audition.stop() }
        .onChange(of: draft) { _, _ in if audition.playing { audition.stop() } }
        .onDisappear { dictation.cancel(); audition.stop() }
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
    @State private var voiceQuery = ""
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
                Section(AppString.language.localized) {
                    Picker(AppString.language.localized, selection: Binding(get: { language }, set: chooseLanguage)) {
                        if languages.isEmpty { Text(AppString.select.localized).tag("") }
                        ForEach(languages, id: \.self) { value in
                            Text(verbatim: languageName(value)).tag(value)
                        }
                    }.disabled(languages.isEmpty)
                    HStack {
                        Image(systemName:"magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                        TextField(AppString.uxSearchVoices.localized,text:$voiceQuery)
                        if !voiceQuery.isEmpty {
                            Button { voiceQuery="" } label:{ Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }
                                .buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                        }
                    }
                    Picker(AppString.voice.localized, selection: $voiceID) {
                        if matchingVoices.isEmpty { Text(AppString.select.localized).tag("") }
                        ForEach(matchingVoices.filter { voiceQuery.isEmpty || $0.identifier == voiceID || $0.name.localizedCaseInsensitiveContains(voiceQuery) }, id: \.identifier) { voice in
                            Text(verbatim: voice.name).tag(voice.identifier)
                        }
                    }.disabled(matchingVoices.isEmpty)
                    if !voiceQuery.isEmpty && !matchingVoices.contains(where:{$0.name.localizedCaseInsensitiveContains(voiceQuery)}) {
                        Text(AppString.noResults.localized).font(.caption).foregroundStyle(.secondary)
                    }
                    if !loaded { Text(AppString.checkingSupportedLanguages.localized).foregroundStyle(.secondary) }
                    else if voices.isEmpty { Text(AppString.noSupportedVoicesAreAvailable.localized).foregroundStyle(.secondary) }
                }
                Section(AppString.originalText.localized) {
                    Text(verbatim: item.text ?? "").textSelection(.enabled)
                }
                Button {
                    if audition.playing { audition.stop() }
                    else if let voice = matchingVoices.first(where: { $0.identifier == voiceID }) {
                        audition.play(text: item.text ?? "", voice: voice)
                    }
                } label: {
                    Label(audition.playing ? AppString.stopPreview.localized : AppString.previewAudio.localized,
                          systemImage: audition.playing ? "stop.circle" : "play.circle")
                }.disabled(voiceID.isEmpty || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(AppString.textToSpeech.localized) {
                    audition.stop()
                    guard matchingVoices.contains(where: { $0.identifier == voiceID }) else { return }
                    recentLanguage = language; recentVoice = voiceID
                    onGenerate(voiceID); dismiss()
                }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                .disabled(voiceID.isEmpty || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle(AppString.textToSpeech.localized)
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) { dismiss() }
                }
            }
        }
        .onChange(of: voiceID) { _, _ in audition.stop() }
        .onChange(of: language) { _, _ in voiceQuery=""; audition.stop() }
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

    private var canApplyTranslation: Bool {
        ready && !isTranslating && !requested.isEmpty &&
            requested.allSatisfy { !(results[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        let _ = displayLocale
        NavigationStack {
            VStack(spacing: 0) {
                translationForm
                    // 폼만 교체하고 세션 및 화면 수명은 상위 컨테이너에서 유지합니다.
                    .id(formStage)
                Divider()
                translationFooter
            }
            .background(AppTheme.background)
            .background {
                if let attempt = activeAttempt,
                   let target = languages.first(where: { $0.minimalIdentifier == attempt.languages.targetLanguage }) {
                    SubtitleTranslationTaskHost(attempt: attempt,
                        source: languages.first { $0.minimalIdentifier == attempt.languages.sourceLanguage },
                        target: target, action: translate)
                        .id(attempt.id)
                }
            }
            .navigationTitle(replacementGroup == nil ? AppString.translateCaptions.localized : AppString.retranslateGroup.localized)
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancelSubtitleTranslation.rawValue) {
                        cancelRequest(); dismiss()
                    }
                }
            }
        }
        .alert(AppString.customColor.localized, isPresented: $showColorHexEditor) {
            TextField("RRGGBB", text: $colorHexDraft)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.apply.localized) {
                if let hex = OverlayArtwork.normalizedHex(colorHexDraft) { color = hex }
            }.disabled(OverlayArtwork.normalizedHex(colorHexDraft) == nil)
        } message: {
            Text(AppString.enterA6DigitHexColorCodeEGFf6347.localized)
        }
        .interactiveDismissDisabled(isTranslating)
        .task { await loadLanguages() }
        .onDisappear { cancelRequest() }
        .alert(AppString.cannotTranslate.localized, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(AppString.ok.localized, role: .cancel) { errorMessage = nil }
        } message: { Text(FrameLocalization.text(errorMessage ?? "")) }
    }

    private var translationForm: some View {
        Form {
            // 새 번역을 시작하면 상단에서 진행 상태를 먼저 보여 줍니다.
            if isTranslating {
                Section(AppString.translationProgress.localized) {
                    ProgressView(value: Double(results.count), total: Double(max(1, requested.count)))
                    Text(AppString.valueValueValue.format( String(describing: results.count), String(describing: requested.count), String(describing: Int(Double(results.count) / Double(max(1, requested.count)) * 100))))
                    Text(AppString.theSystemOffersADownloadIfALanguageModelIsRequired.localized).font(.footnote).foregroundStyle(.secondary)
                    Button(AppString.stopTranslation.localized, role: .destructive) { cancelRequest() }
                }
            }
            if !ready { setup }
            else { resultPreview }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // Keep the primary action outside the scrollable form, including when reviewing hundreds of captions.
    private var translationFooter: some View {
        VStack(spacing: 6) {
            if ready {
                Button(AppString.returnToTranslationSettings.localized) { cancelRequest() }
                    .buttonStyle(.borderless)
                Button { apply() } label: {
                    Text(AppString.applyToTimeline.localized)
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                .disabled(!canApplyTranslation)
                .accessibilityIdentifier("subtitleTranslationApply")
            } else {
                Button { begin() } label: {
                    Text(AppString.translationPreview.localized)
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent)
                .disabled(!canStart)
                .accessibilityIdentifier("subtitleTranslationPreview")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppTheme.background)
    }

    private var setup: some View {
        Group {
            Section(AppString.language.localized) {
                Picker(AppString.sourceLanguage.localized, selection: Binding(get: { sourceLanguage }, set: { language in
                    sourceLanguage = language
                    onLanguageChange(languageSettings)
                })) {
                    Text(AppString.autoDetect.localized).tag("")
                    translationLanguageOptions(.translationSource)
                }
                Picker(AppString.targetLanguage.localized, selection: Binding(get: { targetLanguage }, set: { language in
                    targetLanguage = language
                    onLanguageChange(languageSettings)
                })) {
                    Text(AppString.select.localized).tag("")
                    translationLanguageOptions(.translationTarget)
                }
                if languages.isEmpty { Text(AppString.checkingSupportedLanguages.localized).foregroundStyle(.secondary) }
            }.disabled(languages.isEmpty)
            Section(AppString.translationScope.localized) {
                if replacementGroup != nil {
                    Text(AppString.retranslatesAllLinkedOriginalsInThisGroupWhilePreservingTheP_d0e829.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker(AppString.target.localized, selection: $scope) {
                        ForEach(SubtitleTranslationScope.allCases) { value in Text(value.titleKey.localized).tag(value) }
                    }.pickerStyle(.segmented)
                    if scope == .selected {
                        ForEach(SubtitleTranslationPolicy.eligible(items)) { item in
                            Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                                if value { selected.insert(item.id) } else { selected.remove(item.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.text ?? "").lineLimit(2)
                                    Text(AppString.valueValue_ce126c.format( String(describing: item.interval(duration: duration).lowerBound.timeLabel), String(describing: FrameLocalization.text(item.subtitleRole == "caption" ? AppString.captions.rawValue : AppString.text.rawValue))))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        Toggle(AppString.alsoTranslateTitlesAndManuallyAddedText.localized, isOn: $includeGeneralText)
                        Text(AppString.offTranslateOnlyAutoGeneratedOrImportedSrtCaptionsOnAlsoIncl_3f0995.localized)
                            .font(.footnote).foregroundStyle(.secondary)
                        if scope == .range {
                            TextField(AppString.startS.localized, value: $rangeStart, format: .number).keyboardType(.decimalPad)
                            TextField(AppString.endS.localized, value: $rangeEnd, format: .number).keyboardType(.decimalPad)
                            Text(AppString.value0ValueTranslateAllCaptionsOverlappingTheRange.format( duration.timeLabel)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(AppString.valueItemsToTranslate.format( Int64(targets.count))).font(.footnote).foregroundStyle(.secondary)
                if targets.isEmpty {
                    Text(verbatim: replacementGroup == nil ? AppString.selectCaptionsOrEnableTranslationOfOtherText.localized :
                        AppString.cannotChangeGroup.localized).font(.footnote)
                }
            }
            Section(AppString.contextualTranslation.localized) {
                Toggle(AppString.translateConsecutiveSubtitlesTogether.localized, isOn: $useContext)
                Text(AppString.translatesConsecutiveSubtitlesOnTheSameTrackTogetherAutoDete_60e576.localized)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if replacementGroup == nil { displayOptions }
        }.disabled(isTranslating)
    }

    private var displayOptions: some View {
        Section(AppString.translatedCaptionLayoutAndStyle.localized) {
            Toggle(AppString.showBothOriginalAndTranslation.localized, isOn: $keepOriginal)
            if keepOriginal {
                Picker(AppString.translationPosition.localized, selection: $verticalOffset) {
                    Text(AppString.aboveOriginal.localized).tag(-0.12)
                    Text(AppString.belowOriginal.localized).tag(0.12)
                    Text(AppString.samePosition.localized).tag(0.0)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(AppString.fontSize.localized)
                    Spacer()
                    Text(verbatim: scaleMultiplier == 1 ? AppString.original100.localized : "\(Int((scaleMultiplier * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(.secondary)
                    Button(AppString.original.localized) { scaleMultiplier = 1 }.buttonStyle(.borderless)
                }
                Slider(value: $scaleMultiplier, in: 0.5...2.0, step: 0.05) {
                    Text(AppString.fontSize.localized)
                } minimumValueLabel: { Text("50%").font(.caption) }
                  maximumValueLabel: { Text("200%").font(.caption) }
                Text(AppString.ratioRelativeToTheOriginalWithinTheEditorsSizeLimits.localized)
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(AppString.textColor_308fcc.localized)
                SharedTextColorControls(current: currentSubtitleColor, transparent: false,
                    selectedHex: OverlayArtwork.hexString(for: currentSubtitleColor) ?? "FFFFFF",
                    resetLabel: AppString.keepOriginal.rawValue, isReset: color.isEmpty,
                    onColor: { color = $0 },
                    onHex: {
                        colorHexDraft = OverlayArtwork.hexString(for: currentSubtitleColor) ?? "FFFFFF"
                        showColorHexEditor = true
                    }, onReset: { color = "" })
                SharedTextColorSwatches(selectedHex: color.isEmpty ? nil : color,
                    label: AppString.textColor_04b9d4.rawValue, onColor: { color = $0 })
                    .editorBrowsePosition($colorBrowseMemory, key: EditorBrowseKey(page: "subtitle.colors"), anchor: .leading)
                    .frame(height: 83)
            }
            Text(AppString.layoutAndStyleAreAppliedTogetherExistingDisplayTimesAreRetained.localized).font(.footnote).foregroundStyle(.secondary)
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
            Section(AppString.translationResultsValue.format( String(describing: requested.count))) {
                if useContext {
                    Text(AppString.valueWithContextValueIndividually.format( String(contextMatched), String(requested.count - contextMatched)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(requested) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: item.interval(duration: duration).lowerBound.timeLabel).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: item.text ?? "").font(.subheadline).foregroundStyle(.secondary)
                        TextField(AppString.translatedText.localized, text: Binding(get: { results[item.id] ?? "" },
                            set: { results[item.id] = $0 }), axis: .vertical)
                            .lineLimit(1...5)
                        if replacementGroup == nil {
                            VStack(spacing: 0) {
                                ForEach(Array(SubtitleLineLayout.lines(results[item.id] ?? "").enumerated()), id: \.offset) { _, line in
                                    Text(verbatim: line.isEmpty ? " " : line)
                                        .lineLimit(1).minimumScaleFactor(0.01)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                                .font(.system(size: CGFloat(18 * (scaleMultiplier == 1 ? item.safeScale : min(2, max(0.35, item.safeScale * scaleMultiplier))))))
                                .foregroundStyle(Color(uiColor: color.isEmpty ? OverlayArtwork.textForegroundColor(for: item) : (OverlayArtwork.color(hex: color) ?? .white)))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(8)
                                .background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                                .accessibilityLabel(AppString.fontSizeAndColorExample.localized)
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
        if languages.isEmpty { errorMessage = AppString.couldNotCheckAvailableTranslationLanguagesOnThisDevice.rawValue }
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
                    cancelRequest(); errorMessage = AppString.selectedLanguagePairIsNotSupported.rawValue
                    return
                }
            }
            let multiline = batch.filter { SubtitleLineLayout.lines($0.text ?? "").count > 1 }
            for item in multiline {
                var translatedLines: [String] = []
                for line in SubtitleLineLayout.lines(item.text ?? "") {
                    try Task.checkCancellation()
                    guard activeAttempt == attempt else { return }
                    if line.trimmingCharacters(in: .whitespaces).isEmpty { translatedLines.append(line); continue }
                    let response = try await session.translate(line)
                    guard activeAttempt == attempt, !Task.isCancelled else { return }
                    let value = SubtitleLineLayout.singleLine(response.targetText)
                    guard !value.isEmpty else {
                        cancelRequest(); errorMessage = AppString.someSubtitlesCouldNotBeTranslatedCheckTheLanguage.rawValue; return
                    }
                    translatedLines.append(value)
                }
                results[item.id] = translatedLines.joined(separator: "\n")
            }
            let windows = SubtitleContextWindow.plan(batch.filter { SubtitleLineLayout.lines($0.text ?? "").count == 1 }, rows: rows, duration: duration,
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
            for item in batch where SubtitleLineLayout.lines(item.text ?? "").count == 1 {
                results[item.id] = SubtitleLineLayout.singleLine(results[item.id] ?? "")
            }
            guard batch.allSatisfy({ !(results[$0.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                cancelRequest(); errorMessage = AppString.someSubtitlesCouldNotBeTranslatedCheckTheLanguage.rawValue; return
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
            Section(AppString.recentlyUsed.localized) {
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
        guard canApplyTranslation else { return }
        let translated = requested.map { results[$0.id] ?? "" }
        if onApply(requested, translated, options) {
            EditorRecentUsage.remember(sourceLanguage, scope: .translationSource)
            EditorRecentUsage.remember(targetLanguage, scope: .translationTarget)
            dismiss()
        }
        else { errorMessage = AppString.theOriginalChangedDuringTranslationAResultIsEmptyOrSavingFai_6d4b1c.rawValue }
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
        return names.isEmpty ? AppString.noLanguageInformation.localized : names.joined(separator: " · ")
    }

    var body: some View {
        let _ = locale
        NavigationStack(path: $path) {
            List {
                Section {
                    Text(AppString.aTranslationGroupContainsSubtitlesCreatedInOneTranslationOpe_5d67f9.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if groups.isEmpty {
                    ContentUnavailableView(AppString.noTranslationGroups.localized, systemImage: "character.bubble",
                        description: Text(AppString.aGroupIsCreatedWhenYouTranslateWhileKeepingBothTheOriginalAn_cae4b1.localized))
                }
                ForEach(groups) { group in
                    NavigationLink(value: group.id) { groupSummary(group) }
                }
            }
            .navigationTitle(AppString.manageTranslationGroups.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.close.rawValue) { dismiss() }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let group = groups.first(where: { $0.id == id }) {
                    groupDetail(group)
                } else {
                    ContentUnavailableView(AppString.noTranslationGroups.localized, systemImage: "character.bubble")
                }
            }
        }
        .tint(AppTheme.accent)
        .alert(AppString.deleteTranslationGroup.localized, isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { group in
            Button(AppString.cancel.localized, role: .cancel) { pendingDelete = nil }
            Button(AppString.delete.localized, role: .destructive) { commit(group, .delete); pendingDelete = nil }
        } message: { _ in
            Text(AppString.deletesOnlyThisGroupsTranslatedSubtitlesOriginalsAndOtherGro_4f284d.localized)
        }
        .alert(AppString.ungroupTranslations.localized, isPresented: Binding(get: { pendingUngroup != nil }, set: { if !$0 { pendingUngroup = nil } }),
               presenting: pendingUngroup) { group in
            Button(AppString.cancel.localized, role: .cancel) { pendingUngroup = nil }
            Button(AppString.ungroup.localized) { commit(group, .ungroup); pendingUngroup = nil }
        } message: { _ in
            Text(AppString.onlyTheGroupIsRemovedAllSubtitlesAndTheirSourceLinksArePreserved.localized)
        }
        .alert(AppString.cannotChangeGroup.localized, isPresented: $failed) {
            Button(AppString.ok.localized, role: .cancel) {}
        } message: {
            Text(AppString.theGroupOrOriginalHasChangedIsLockedOrCouldNotBeSavedPleaseC_b2dc79.localized)
        }
    }

    private func groupSummary(_ group: SubtitleTranslationGroup) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: languageName(group)).font(.headline)
                Spacer()
                if group.anyLocked { Image(systemName: "lock").accessibilityLabel(AppString.lock.localized) }
                if group.allHidden { Image(systemName: "eye.slash").accessibilityLabel(AppString.hidden.localized) }
            }
            Text(AppString.valueTranslatedSubtitles.format( String(group.members.count)))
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
                Button(AppString.showAllInGroup.localized) { commit(group, .visibility(hidden: false)) }
                    .disabled(group.anyLocked || group.members.allSatisfy { $0.hidden != true })
                Button(AppString.hideAllInGroup.localized) { commit(group, .visibility(hidden: true)) }
                    .disabled(group.anyLocked || group.allHidden)
                Button(AppString.lockAllInGroup.localized) { commit(group, .lock(locked: true)) }
                    .disabled(group.allLocked)
                Button(AppString.unlockAllInGroup.localized) { commit(group, .lock(locked: false)) }
                    .disabled(!group.anyLocked)
                Button(AppString.retranslateGroup.localized) { if !onRetranslate(group) { failed = true } }
                    .disabled(!canRetranslate)
                if !canRetranslate {
                    Text(AppString.retranslationRequiresASupportedOsVisibleAndUnlockedTranslati_007d7e.localized)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(AppString.exportGroupAsSrt.localized) { if !onExport(group) { failed = true } }
                Text(AppString.groupSrtAlsoIncludesHiddenTranslatedSubtitles.localized).font(.caption).foregroundStyle(.secondary)
            }
            Section(AppString.originalsAndTranslations.localized) {
                ForEach(group.members) { member in
                    memberRow(member, source: member.subtitleTranslationSourceID.flatMap { lookup[$0] })
                }
            }
            Section {
                Button(AppString.ungroup.localized) { pendingUngroup = group }.disabled(group.anyLocked)
                Button(AppString.deleteTranslationGroup.localized, role: .destructive) { pendingDelete = group }.disabled(group.anyLocked)
            }
        }
        .navigationTitle(AppString.manageTranslationGroups.localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func memberRow(_ member: CanvasOverlay, source: CanvasOverlay?) -> some View {
        let interval = member.interval(duration: duration)
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: interval.lowerBound.timeLabel + " – " + interval.upperBound.timeLabel)
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if let source {
                Text(AppString.originalText.localized).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: source.text ?? "").font(.subheadline)
                if source.interval(duration: duration) != interval {
                    Text(AppString.theOriginalAndTranslationHaveDifferentTimings.localized).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(AppString.noLinkedOriginal.localized).font(.caption).foregroundStyle(.secondary)
            }
            Text(AppString.translatedText.localized).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: member.text ?? "")
            HStack {
                if member.hidden == true { Label(AppString.hidden.localized, systemImage: "eye.slash") }
                if member.locked == true { Label(AppString.lock.localized, systemImage: "lock") }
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
    @Binding var translateAfter: Bool
    @Binding var useMixedAudio: Bool
    @Binding var shortSegments: Bool
    let duration: Double
    let selectedRange: Range<Double>?
    var tutorialRangeTarget = false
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
                Text(verbatim: entry.offline ? entry.id : AppString.valueOfflineUnavailable.format( entry.id))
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
                    Text(AppString.autoCaptionsProcessSpeechOnDeviceAndAutomaticallyAdjustNoise_a552cd.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                    Button { settingsHelp = true } label: {
                        Label(AppString.addAndConfigureSpeechLanguages.localized, systemImage: "gearshape")
                    }
                    Button { Task { await reloadLanguages() } } label: {
                        Label(AppString.refreshLanguageList.localized, systemImage: "arrow.clockwise")
                    }
                    Toggle(AppString.showAllSupportedLanguages.localized, isOn: $showAllLanguages)
                }
                Section(AppString.recognitionRange.localized) {
                    Picker(AppString.recognitionRange.localized, selection: $scope) {
                        Text(AppString.entireProject.localized).tag(Scope.entire)
                        if selectedRange != nil { Text(AppString.selectedClip.localized).tag(Scope.selected) }
                        Text(AppString.customTimeRange.localized).tag(Scope.custom)
                    }
                    .tutorialHighlight(tutorialRangeTarget)
                    if scope == .custom {
                        HStack {
                            Text(AppString.startTimeS.localized)
                            TextField(AppString.start.localized, value: $start, format: .number.precision(.fractionLength(0...3)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        HStack {
                            Text(AppString.endTimeS.localized)
                            TextField(AppString.end.localized, value: $end, format: .number.precision(.fractionLength(0...3)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        if chosenRange == nil { Text(AppString.enterAnEndTimeAfterTheStartWithinTheProjectDuration.localized).foregroundStyle(.orange) }
                    }
                    if let range = chosenRange {
                        Text(verbatim: range.lowerBound.timeLabel + " – " + range.upperBound.timeLabel)
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Section(AppString.recognitionSettings.localized) {
                    if SubtitleTranslationSupport.isAvailable {
                        Toggle(AppString.autoCaptionsAndTranslation.localized, isOn: $translateAfter)
                    }
                    Toggle(AppString.recognizeFullAudioMix.localized, isOn: $useMixedAudio)
                    Text(AppString.onRecognizeOriginalAudioPipNarrationAndEditedVolumeTogetherO_1fe367.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle(AppString.shortEmphasisCaptions.localized, isOn: $shortSegments)
                    Text(AppString.createsShortHighlightedCaptionsForTheActualSpeechRecognition_56c32b.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !recent.isEmpty {
                    Section(AppString.recentlyUsed.localized) { ForEach(recent) { languageRow($0) } }
                }
                Section(AppString.speechLanguage.localized) {
                    if !loaded { ProgressView(AppString.checkingSupportedLanguages.localized) }
                    else if filtered.isEmpty {
                        Text(verbatim: search.isEmpty ? AppString.noOfflineSpeechRecognitionLanguagesAreAvailable.localized : AppString.noSearchResults.localized)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered.filter { !recentIDs.contains($0.id) }) { entry in
                        languageRow(entry)
                    }
                }
            }
            .tutorialTargetViewport()
            .searchable(text: $search, prompt: Text(AppString.searchLanguages.localized))
            .navigationTitle(translateAfter ? AppString.autoCaptionsAndTranslation.localized : AppString.autoCaptions.localized)
            .tint(AppTheme.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancelAutomaticCaptionLanguageSelection.rawValue) { dismiss() }
                }
            }
            .alert(AppString.addAndConfigureSpeechLanguages.localized, isPresented: $settingsHelp) {
                Button(AppString.openFrameSettings.localized) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button(AppString.close.localized, role: .cancel) {}
            } message: {
                Text(AppString.checkDictationAndSpeechRecognitionPermissionsForTheDesiredLa_e1dfd1.localized)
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
                    Section(AppString.recentlyUsed.localized) {
                        ForEach(recentLanguages) { entry in
                            Button { choose(entry.recognitionIdentifier) } label: { languageRow(entry) }
                        }
                    }
                }
                supportedLanguageSection
                unsupportedLanguageSection
            }
            .searchable(text: $search, prompt: Text(AppString.searchLanguages.localized))
            .navigationTitle(AppString.dictationLanguage.localized)
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppTheme.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.closeDictationLanguages.rawValue) { dismiss() }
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
                        Text(AppString.systemLanguage.localized)
                        Text(FrameLocalization.currentLocale.localizedString(forIdentifier: TextDictationPolicy.requestedLocale("").identifier)
                             ?? TextDictationPolicy.requestedLocale("").identifier)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selection.isEmpty { Image(systemName: "checkmark") }
                }
            }
            Button(AppString.recheckSupportedLanguages.localized) { Task { await reload() } }
            Button(AppString.openFrameSettings.localized) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } footer: {
            Text(AppString.onlyOnDeviceRecognitionIsUsedNewerOsVersionsMayRequireAnInit_69b293.localized)
        }
    }

    private var recentLanguages: [CaptionLanguageCatalog.Entry] {
        EditorRecentUsage.ordered(filtered.filter(\.offline),
            ids: EditorRecentUsage.ids(.dictation, in: recentUsageData), id: \.id)
    }

    private var supportedLanguageSection: some View {
        let ids = Set(recentLanguages.map(\.id))
        return Section(AppString.onDeviceSpeechLanguages.localized) {
            if loading { ProgressView(AppString.checkingSupportedLanguages.localized) }
            else if filtered.filter(\.offline).isEmpty {
                Text(verbatim: search.isEmpty ? AppString.noSupportedLanguagesHaveBeenConfirmed.localized : AppString.noSearchResults.localized)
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
            Section(AppString.onDeviceRecognitionUnavailable.localized) {
                ForEach(filtered.filter { !$0.offline }) { entry in
                    languageRow(entry).foregroundStyle(.secondary).accessibilityHint(AppString.currentlyUnavailable.localized)
                }
            }
        }
    }

    private func languageRow(_ entry: CaptionLanguageCatalog.Entry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: displayName(entry))
                Text(verbatim: entry.offline ? entry.id : entry.id + AppString.offlineUnavailable.localized)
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
@MainActor
final class CaptionRetryFeedback: ObservableObject {
    @Published var stage: CaptionRecognitionStage = .preparingLanguage
    @Published var progress: Double?
}

struct CaptionReviewPanel: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.locale) private var frameDisplayLocale
    @Environment(\.scenePhase) private var scenePhase
    let review: CaptionGenerationReview
    let project: EditProject
    let library: ProjectLibrary
    @StateObject private var playback = EditorReviewPlayback()
    @State private var query = ""
    private var matchingIDs: Set<Int> {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Set(rows.filter { term.isEmpty || $0.text.localizedCaseInsensitiveContains(term) }.map(\.id))
    }
    let onRetry: @MainActor ([Range<Double>], CaptionRetryFeedback) async throws -> CaptionRecognitionResult
    let onApply: ([CaptionReviewRow]) -> Void
    let onCancel: () -> Void
    @State private var rows: [CaptionReviewRow]
    @State private var failures: [CaptionFailedRange]
    @State private var retryTask: Task<Void, Never>?
    @State private var retryBackgroundWork: FrameContinuedWork?
    @StateObject private var feedback = CaptionRetryFeedback()
    @State private var retryError: String?
    @State private var confirmPartialApply = false
    private var retrying: Bool { retryTask != nil }

    init(review: CaptionGenerationReview, project: EditProject, library: ProjectLibrary,
         onRetry: @escaping @MainActor ([Range<Double>], CaptionRetryFeedback) async throws -> CaptionRecognitionResult,
         onApply: @escaping ([CaptionReviewRow]) -> Void, onCancel: @escaping () -> Void) {
        self.review = review; self.project = project; self.library = library
        self.onRetry = onRetry
        self.onApply = onApply
        self.onCancel = onCancel
        _rows = State(initialValue: CaptionReviewRow.rows(from: review.cues))
        _failures = State(initialValue: review.failures)
    }

    private func retryFailed() {
        guard !retrying, !failures.isEmpty else { return }
        let ranges = failures.map(\.range)
        feedback.stage = .preparingLanguage; feedback.progress = nil; retryError = nil
        let background = FrameContinuedWork(title: AppString.autoCaptions.localized,
            progress: { feedback.progress }, cancel: { retryTask?.cancel() })
        retryBackgroundWork = background
        retryTask = Task { @MainActor in
            defer { background.finish(); retryBackgroundWork = nil; retryTask = nil }
            do {
                let result = try await onRetry(ranges, feedback)
                try Task.checkCancellation()
                rows = CaptionReviewRow.appendingRecognized(result.cues, to: rows)
                failures = result.failures
                background.succeed()
            } catch is CancellationError {
                // 기존 검토 내용과 실패 범위는 그대로 남깁니다.
            } catch {
                if !Task.isCancelled { retryError = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private var failureSection: some View {
        if !failures.isEmpty {
            Section(AppString.captionFailedRanges.localized) {
                Text(AppString.captionPartialFailure.localized)
                    .font(.footnote).foregroundStyle(.orange)
                ForEach(Array(failures.enumerated()), id: \.offset) { _, failed in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: failed.range.lowerBound.timeLabel + " – " + failed.range.upperBound.timeLabel)
                            .font(.caption.monospacedDigit())
                        Text(verbatim: failed.detail).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if retrying {
                    Text(feedback.stage.titleKey.localized).font(.caption)
                    if let progress = feedback.progress { ProgressView(value: progress) }
                    else { ProgressView() }
                    Button(AppString.cancel.localized) { retryTask?.cancel() }
                } else {
                    Button(AppString.captionRetryFailedRanges.localized) { retryFailed() }
                }
            }
        }
    }

    var body: some View {
        let _ = frameDisplayLocale
        let count = rows.filter { $0.included && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return NavigationStack {
            VStack(spacing: 0) {
                let layout = verticalSizeClass == .compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                EditorReviewPreview(project: project, library: library, playback: playback).padding(.horizontal, 12)
                    .frame(maxWidth: verticalSizeClass == .compact ? 300 : .infinity)
                VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText)
                    TextField(AppString.uxSearchCaptions.localized, text: $query)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                            .buttonStyle(.plain).accessibilityLabel(AppString.clearSearch_13121d.localized)
                    }
                }.padding(.horizontal, 12).frame(minHeight: 44).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9)).padding(8)
                List {
                failureSection
                if rows.isEmpty && failures.isEmpty {
                    Text(AppString.noSpeechRecognizedInTheVideoCheckThatOriginalSpeechIsAudible_59810c.localized)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Text(AppString.valueCaptionsSelected.format(count))
                    Text(AppString.editOrExcludeRecognizedTextApplyingCreatesANewCaptionTrackAn_af200c.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Button(AppString.selectAll.localized) { for index in rows.indices { rows[index].included = true } }
                        Spacer()
                        Button(AppString.deselectAll.localized) { for index in rows.indices { rows[index].included = false } }
                    }.buttonStyle(.borderless).disabled(retrying)
                }
                let matches = matchingIDs
                if matches.isEmpty && !query.isEmpty { Text(AppString.noResults.localized).foregroundStyle(.secondary) }
                ForEach($rows) { $row in
                    if matches.contains(row.id) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                        Toggle(isOn: $row.included) {
                            Text(verbatim: row.original.start.timeLabel + " – " + row.original.end.timeLabel)
                                .font(.caption).monospacedDigit()
                        }
                        Button { playback.seek(row.original.start, playUntil: row.original.end, autoplay: true) } label: {
                            Image(systemName: "play.circle").frame(width: 44, height: 44).foregroundStyle(AppTheme.accent)
                        }.buttonStyle(.borderless).disabled(!playback.ready || playback.loading)
                            .accessibilityLabel(AppString.previewBeforeApplying.localized)
                        }
                        TextField(AppString.captionText.localized, text: $row.text, axis: .vertical)
                            .lineLimit(1...5)
                            .disabled(!row.included)
                    }.padding(.vertical, 4).disabled(retrying)
                        .listRowBackground(playback.time >= row.original.start && playback.time < row.original.end ? AppTheme.accent.opacity(0.13) : Color.clear)
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
                }
                }
                Divider()
                Button {
                    playback.pause()
                    if failures.isEmpty { onApply(rows) } else { confirmPartialApply = true }
                } label: {
                    Text(AppString.uxApplySelectedCaptions.localized).font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(count == 0 || retrying).padding(12)
            }.background(AppTheme.background)
            .navigationTitle(AppString.reviewAutomaticCaptions.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) { playback.pause(); retryTask?.cancel(); onCancel() }
                }
            }
            .confirmationDialog(AppString.captionApplyPartial.localized, isPresented: $confirmPartialApply, titleVisibility: .visible) {
                Button(AppString.apply.localized) { onApply(rows) }
                Button(AppString.cancel.localized, role: .cancel) {}
            }
            .alert(AppString.autoCaptionProcessingFailed.localized, isPresented: Binding(get: { retryError != nil }, set: { if !$0 { retryError = nil } })) {
                Button(AppString.ok.localized) { retryError = nil }
            } message: { Text(verbatim: retryError ?? "") }
        }
        .onDisappear { retryTask?.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase == .background && retryBackgroundWork?.isProtected != true { retryTask?.cancel() } }
    }
}
