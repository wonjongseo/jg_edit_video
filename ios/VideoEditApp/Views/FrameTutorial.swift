import SwiftUI
import UIKit
import AVFoundation

// 앱 UI 설정만 저장하며 프로젝트/동기화/Undo에는 기록하지 않는다.
enum TutorialPreferences {
    static let autoIntro = "frame.tutorial.autoIntro.v1"
    static let home = "frame.tutorial.home.v1"
    static let tips = "frame.tutorial.tips.v1"
    static let highlights = "frame.tutorial.highlights.v1"
    static let introSeen = "frame.tutorial.introSeen.v1"
    static let completed = "frame.tutorial.completed.v1"
    static let seenTips = "frame.tutorial.seenTips.v1"

    static func contains(_ id: String, in value: String) -> Bool {
        value.split(separator: ",").contains(Substring(id))
    }

    static func enabled(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    static func mark(_ id: String, key: String, defaults: UserDefaults = .standard) {
        var ids = Set((defaults.string(forKey: key) ?? "").split(separator: ",").map(String.init))
        guard ids.insert(id).inserted else { return }
        defaults.set(ids.sorted().joined(separator: ","), forKey: key)
    }

    static func resetProgress(defaults: UserDefaults = .standard) {
        for key in [introSeen, completed, seenTips] { defaults.removeObject(forKey: key) }
    }
}

enum TutorialTopic: String, CaseIterable, Identifiable {
    case basic, timeline, video, text, stickers, audio, layers, effects, canvas, motion, smart, preferences, export
    var id: String { rawValue }
    var title: AppString {
        switch self {
        case .basic: return .tutorialBasic
        case .timeline: return .tutorialTimeline
        case .video: return .tutorialVideo
        case .text: return .tutorialText
        case .stickers: return .tutorialStickers
        case .effects: return .tutorialEffects
        case .canvas: return .tutorialCanvas
        case .audio: return .tutorialAudio
        case .layers: return .tutorialLayers
        case .motion: return .tutorialMotion
        case .smart: return .tutorialSmart
        case .preferences: return .tutorialPreferences
        case .export: return .tutorialExport
        }
    }
    var detail: AppString {
        switch self {
        case .basic: return .tutorialHelpBasic
        case .timeline: return .tutorialHelpTimeline
        case .video: return .tutorialHelpVideo
        case .text: return .tutorialHelpText
        case .stickers: return .tutorialHelpStickers
        case .effects: return .tutorialHelpEffects
        case .canvas: return .tutorialHelpCanvas
        case .audio: return .tutorialHelpAudio
        case .layers: return .tutorialHelpLayers
        case .motion: return .tutorialHelpMotion
        case .smart: return .tutorialHelpSmart
        case .preferences: return .tutorialHelpPreferences
        case .export: return .tutorialHelpExport
        }
    }
    var icon: String {
        switch self {
        case .basic: return "scissors"
        case .timeline: return "film"
        case .video: return "speedometer"
        case .text: return "textformat"
        case .stickers: return "star"
        case .effects: return "camera.filters"
        case .canvas: return "rectangle"
        case .audio: return "waveform"
        case .layers: return "rectangle.on.rectangle"
        case .motion: return "diamond"
        case .smart: return "sparkles"
        case .preferences: return "gearshape"
        case .export: return "square.and.arrow.up"
        }
    }
    var additionalDetails: [AppString] {
        switch self {
        case .video: return [.tutorialVideoDetail]
        case .text: return [.tutorialTextDetail]
        case .motion: return [.tutorialMotionDetail]
        case .audio: return [.tutorialAudioDetail]
        case .preferences: return [.tutorialPreferencesDetail]
        default: return []
        }
    }
    var lesson: TutorialLesson? {
        switch self {
        case .basic, .timeline, .text: return .basic
        case .video: return .speed
        case .motion: return .motion
        default: return nil
        }
    }
}

enum TutorialLesson: String, Identifiable, CaseIterable {
    case basic, speed, motion
    var id: String { rawValue }
    var title: AppString {
        switch self {
        case .basic: return .tutorialBasic
        case .speed: return .speed
        case .motion: return .tutorialMotion
        }
    }
    var steps: [TutorialStep] {
        switch self {
        case .basic: return [.scrub, .split, .text]
        case .speed: return [.speed, .curve]
        case .motion: return [.firstKey, .secondKey, .keyMotion]
        }
    }
}

enum TutorialStep: String {
    case scrub, split, text, speed, curve, firstKey, secondKey, keyMotion

    var instruction: AppString {
        switch self {
        case .scrub: return .tutorialStepScrub
        case .split: return .tutorialStepSplit
        case .text: return .tutorialStepText
        case .speed: return .tutorialStepSpeed
        case .curve: return .tutorialStepCurve
        case .firstKey: return .tutorialStepKey
        case .secondKey: return .tutorialStepKeyTwo
        case .keyMotion: return .tutorialStepMotionValue
        }
    }

    // 고정 화면 좌표나 번역 문자열이 아닌 도구 ID에 연결한다.
    func highlights(_ command: EditorToolbarCommand) -> Bool {
        switch self {
        case .split: return command == .primary(.trim) || command == .video(.split)
        case .text: return command == .primary(.text) || command == .extra(.addText)
        case .speed: return command == .primary(.trim) || command == .video(.speed)
        case .curve: return command == .primary(.trim) || command == .video(.more) || command == .video(.speed)
        default: return false
        }
    }

    func acceptsScrub(at time: Double, project: EditProject) -> Bool {
        guard self == .scrub, time.isFinite else { return false }
        var start = 0.0
        for clip in project.clips {
            let end = start + clip.duration
            if time > start + 0.15 && time < end - 0.15 { return true }
            start = end
        }
        return false
    }

    func acceptsSavedProject(_ project: EditProject) -> Bool {
        switch self {
        case .scrub: return false // 사용자 시간축 조작으로만 완료
        case .split:
            // 복제는 원본 시간 경계가 연결되지 않으므로 분할로 판정하지 않는다.
            return zip(project.clips, project.clips.dropFirst()).contains { left, right in
                left.fileName == right.fileName && left.duration > 0.12 && right.duration > 0.12 &&
                    abs(left.end - right.start) < 0.001
            }
        case .text:
            return project.canvasOverlays.contains { !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .speed: return project.clips.contains { abs($0.speed - 1) > 0.001 }
        case .curve: return project.clips.contains { $0.derivedEditType == .curve }
        case .firstKey, .secondKey, .keyMotion:
            return project.clips.contains { clip in
                guard let tracks = clip.mainMotion else { return false }
                let channels = VisualMotionChannel.transformChannels + [.positionX, .positionY]
                let times = Set(channels.flatMap { (tracks[$0] ?? []).map(\.time) })
                if self == .firstKey { return !times.isEmpty }
                if self == .secondKey { return times.count >= 2 }
                // 적어도 두 키 사이에 실제 위치/크기 변화가 있어야 움직임 실습을 완료한다.
                return [VisualMotionChannel.position, .positionX, .positionY, .scale, .scaleX, .scaleY].contains { channel in
                    guard let points = tracks[channel], let first = points.first else { return false }
                    return points.dropFirst().contains { abs($0.time - first.time) > 0.001 &&
                        (abs($0.x - first.x) > 0.001 || abs($0.y - first.y) > 0.001) }
                }
            }
        }
    }
}

struct TutorialPracticeProgress: Equatable {
    let lesson: TutorialLesson
    private(set) var index = 0
    var current: TutorialStep? { lesson.steps.indices.contains(index) ? lesson.steps[index] : nil }
    var complete: Bool { current == nil }
    mutating func advance() { if !complete { index += 1 } }
    mutating func observeScrub(at time: Double, project: EditProject) -> Bool {
        guard current?.acceptsScrub(at: time, project: project) == true else { return false }
        advance(); return true
    }
    mutating func observeSave(_ project: EditProject) -> Bool {
        guard current?.acceptsSavedProject(project) == true else { return false }
        advance(); return true
    }
}

struct TutorialHighlight: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.overlay {
            if active {
                RoundedRectangle(cornerRadius: 9).strokeBorder(AppTheme.accent, lineWidth: 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

// 기존 버튼의 ID와 현재 배치를 그대로 사용하며 사용자 입력을 가로채지 않는다.
extension View {
    func tutorialHighlight(_ active: Bool) -> some View { modifier(TutorialHighlight(active: active)) }
}

struct TutorialSettingsView: View {
    @AppStorage(TutorialPreferences.autoIntro) private var autoIntro = true
    @AppStorage(TutorialPreferences.home) private var showHome = true
    @AppStorage(TutorialPreferences.tips) private var tips = true
    @AppStorage(TutorialPreferences.highlights) private var highlights = true
    @Environment(\.locale) private var locale
    @State private var confirmReset = false

    var body: some View {
        let _ = locale
        Form {
            Section {
                Toggle(AppString.tutorialAutoIntro.localized, isOn: $autoIntro)
                Toggle(AppString.tutorialHome.localized, isOn: $showHome)
                Toggle(AppString.tutorialTips.localized, isOn: $tips)
                Toggle(AppString.tutorialHighlight.localized, isOn: $highlights)
            }
            Section {
                Button(AppString.tutorialReset.localized, role: .destructive) { confirmReset = true }
            } footer: { Text(AppString.tutorialResetNote.localized) }
        }
        .navigationTitle(AppString.tutorialSettings.localized)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(AppString.tutorialReset.localized, isPresented: $confirmReset) {
            Button(AppString.tutorialReset.localized, role: .destructive) { TutorialPreferences.resetProgress() }
            Button(AppString.cancel.localized, role: .cancel) {}
        } message: { Text(AppString.tutorialResetNote.localized) }
    }
}

struct TutorialWelcomeView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    let finish: () -> Void

    private let pages: [(AppString, AppString, String)] = [
        (.tutorialWelcome, .tutorialIntroProject, "film.stack"),
        (.tutorialBasic, .tutorialIntroEditor, "scissors"),
        (.tutorialTimeline, .tutorialHelpTimeline, "timeline.selection"),
        (.tutorialExport, .tutorialHelpExport, "square.and.arrow.up")
    ]

    var body: some View {
        let _ = locale
        VStack(spacing: 12) {
            HStack {
                Text(verbatim: "\(page + 1) / \(pages.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(AppString.tutorialSkip.localized, action: finish)
            }.padding()
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: pages[page].2).font(.system(size: 52, weight: .light))
                        .foregroundStyle(AppTheme.accent).accessibilityHidden(true)
                    Text(pages[page].0.localized).font(.title2.bold())
                    Text(pages[page].1.localized).font(.body).multilineTextAlignment(.center)
                }.frame(maxWidth: 420).frame(maxWidth: .infinity).padding(22)
                .id(page)
            }
            ProgressView(value: Double(page + 1), total: Double(pages.count)).padding(.horizontal, 22)
            HStack {
                if page > 0 { Button(AppString.tutorialPrevious.localized) { move(-1) } }
                Spacer()
                Button(page == pages.count - 1 ? AppString.tutorialDone.localized : AppString.tutorialNext.localized) {
                    if page == pages.count - 1 { finish() } else { move(1) }
                }.buttonStyle(.borderedProminent)
            }.padding(20)
        }.tint(AppTheme.accent).padding(.vertical, 6)
            .presentationDetents([.large])
    }
    private func move(_ delta: Int) {
        let next = min(pages.count - 1, max(0, page + delta))
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { page = next }
    }
}

struct TutorialLessonCenter: View {
    @AppStorage(TutorialPreferences.completed) private var completed = ""
    @AppStorage(TutorialPreferences.introSeen) private var introSeen = false
    @Environment(\.locale) private var locale
    @State private var welcome = false
    @State private var practice: TutorialLesson?

    var body: some View {
        let _ = locale
        List {
            Section {
                Button { welcome = true } label: { Label(AppString.tutorialWelcome.localized, systemImage: "play.rectangle") }
                NavigationLink { TutorialSettingsView() } label: { Label(AppString.tutorialSettings.localized, systemImage: "gearshape") }
            }
            Section {
                ForEach(TutorialLesson.allCases) { lesson in
                    Button { practice = lesson } label: {
                        HStack {
                            Text(lesson.title.localized)
                            Spacer()
                            if TutorialPreferences.contains(lesson.id, in: completed) {
                                Label(AppString.tutorialCompleted.localized, systemImage: "checkmark.circle.fill")
                                    .font(.caption).foregroundStyle(AppTheme.accent)
                            } else { Image(systemName: "play.circle").foregroundStyle(AppTheme.accent) }
                        }
                    }
                }
            } header: { Text(AppString.tutorialPractice.localized) }
            footer: { Text(AppString.tutorialPracticeNote.localized) }
            Section(AppString.tutorialTitle.localized) {
                ForEach(TutorialTopic.allCases) { topic in
                    NavigationLink {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                Image(systemName: topic.icon).font(.largeTitle).foregroundStyle(AppTheme.accent)
                                Text(topic.detail.localized).font(.body)
                                ForEach(topic.additionalDetails, id: \.rawValue) { detail in
                                    Text(detail.localized).font(.body)
                                }
                                if let lesson = topic.lesson {
                                    Button(AppString.tutorialPractice.localized) { practice = lesson }.buttonStyle(.borderedProminent)
                                }
                            }.frame(maxWidth: 560, alignment: .leading).padding(22).frame(maxWidth: .infinity, alignment: .leading)
                        }.navigationTitle(topic.title.localized)
                    } label: { Label(topic.title.localized, systemImage: topic.icon) }
                }
            }
        }
        .navigationTitle(AppString.tutorialTitle.localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $welcome, onDismiss: { introSeen = true }) {
            TutorialWelcomeView { introSeen = true; welcome = false }
        }
        .fullScreenCover(item: $practice) { lesson in TutorialPracticeHost(lesson: lesson) }
    }
}

// 임시 디렉터리의 인덱스/원본 복사본만 사용. 실제 홈 라이브러리 및 동기화는 주입하지 않는다.
@MainActor
final class TutorialPracticeSandbox {
    let directory: URL
    let library: ProjectLibrary
    let project: EditProject
    private init(directory: URL, library: ProjectLibrary, project: EditProject) {
        self.directory = directory; self.library = library; self.project = project
    }
    static func prepare() async throws -> TutorialPracticeSandbox {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FRAME-Tutorial-" + UUID().uuidString, isDirectory: true)
        let library = ProjectLibrary(documentsDirectory: directory, tutorialPractice: true)
        do {
            guard let first = Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"),
                  let second = Bundle.main.url(forResource: "TransitionSampleB", withExtension: "mp4") else { throw ProjectError.cannotReadSelectedMedia }
            var project = try await library.createProject(from: [first, second])
            try Task.checkCancellation()
            project.name = AppString.tutorialPractice.localized
            guard library.save(project) else { throw ProjectError.indexSaveFailed }
            return TutorialPracticeSandbox(directory: directory, library: library, project: project)
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct TutorialPracticeHost: View {
    let lesson: TutorialLesson
    @Environment(\.dismiss) private var dismiss
    @State private var sandbox: TutorialPracticeSandbox?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let sandbox {
                EditorView(project: sandbox.project, initialCursor: 0, tutorialLesson: lesson)
                    .environmentObject(sandbox.library)
                    .id(sandbox.project.id)
            } else {
                VStack(spacing: 18) {
                    if failed {
                        Text(AppString.tutorialPracticeError.localized).multilineTextAlignment(.center)
                        Button(AppString.retry.localized) { failed = false; attempt += 1 }
                    } else { ProgressView() }
                    Button(AppString.tutorialClose.localized) { dismiss() }
                }.padding(24)
            }
        }
        .task(id: attempt) {
            guard sandbox == nil else { return }
            do { sandbox = try await TutorialPracticeSandbox.prepare() }
            catch is CancellationError {}
            catch { failed = true }
        }
    }
}

extension EditorView {
    var isTutorialPractice: Bool { tutorialPractice != nil }
    var tutorialStep: TutorialStep? { tutorialPractice?.current }
    func tutorialHighlights(_ command: EditorToolbarCommand) -> Bool {
        tutorialStep?.highlights(command) == true && tutorialHighlightEnabled
    }
    var tutorialHighlightsKeyEditor: Bool { tutorialHighlightEnabled && tutorialStep == .keyMotion }
    var tutorialHighlightsKeyframe: Bool {
        tutorialHighlightEnabled && (tutorialStep == .firstKey || tutorialStep == .secondKey)
    }

    func advanceTutorialAfterSave(_ saved: Bool) {
        guard saved, var progress = tutorialPractice, progress.observeSave(project) else { return }
        updateTutorialProgress(progress)
    }

    func advanceTutorialAfterScrub(_ time: Double) {
        guard var progress = tutorialPractice, progress.observeScrub(at: time, project: project) else { return }
        updateTutorialProgress(progress)
    }

    private func updateTutorialProgress(_ progress: TutorialPracticeProgress) {
        tutorialPractice = progress
        if progress.complete { TutorialPreferences.mark(progress.lesson.id, key: TutorialPreferences.completed) }
        UIAccessibility.post(notification: .announcement,
            argument: progress.current?.instruction.localized ?? AppString.tutorialPracticeComplete.localized)
    }

    func offerTutorialTip(_ topic: TutorialTopic) {
        guard !isTutorialPractice, editorSnackbar == nil,
              TutorialPreferences.enabled(TutorialPreferences.tips),
              !TutorialPreferences.contains(topic.id, in: UserDefaults.standard.string(forKey: TutorialPreferences.seenTips) ?? "") else { return }
        showEditorSnackbar(topic.detail.rawValue, icon: "lightbulb")
        tutorialTipNoticeID = editorSnackbar?.id
        TutorialPreferences.mark(topic.id, key: TutorialPreferences.seenTips)
    }

    @ViewBuilder var tutorialPracticeBanner: some View {
        if let practice = tutorialPractice {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(practice.complete ? AppString.tutorialCompleted.localized :
                            AppString.tutorialStep.localized + " \(practice.index + 1)/\(practice.lesson.steps.count)")
                        .font(.caption.bold()).foregroundStyle(AppTheme.accent)
                    Text(practice.current?.instruction.localized ?? AppString.tutorialPracticeComplete.localized)
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(importing || advancedTask != nil || audioBusy || generatingCaptions)
                    .accessibilityLabel(AppString.tutorialExitNote.localized)
            }.padding(.horizontal, 12).padding(.vertical, 5)
            .background(AppTheme.elevated)
            .accessibilityIdentifier("tutorial.practiceStep")
        }
    }
}
