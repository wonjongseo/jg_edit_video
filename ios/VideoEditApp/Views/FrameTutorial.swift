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
    // Every practice is reachable from exactly one feature group.
    var practiceLessons: [TutorialLesson] {
        switch self {
        case .basic: return [.basic]
        case .timeline: return [.gestures]
        case .video: return [.speed, .stabilization, .interpolation]
        case .audio: return [.noise]
        case .layers: return [.compound, .multicam]
        case .effects: return [.color]
        case .canvas: return [.reframe]
        case .motion: return [.motion]
        case .smart: return [.mosaic]
        default: return []
        }
    }

    var lesson: TutorialLesson? {
        switch self {
        case .basic, .text: return .basic
        case .timeline: return .gestures
        case .video: return .speed
        case .motion: return .motion
        default: return nil
        }
    }
}

// 일반 팁은 진입 버튼이 아니라 실제로 열린 화면에 귀속된다.
// 화면/선택이 달라지면 동일한 토픽이라도 이전 요청을 다시 표시하지 않는다.
enum TutorialRoute: Equatable {
    case general, mainActions, mainSpeed, compoundSpeed, pipSpeed
    case textCreation, textEditor, audioHome, audioOther, layers, sticker, effects, color, canvas, motion
    case caption, export, curve, p1Options, other, covered

    func accepts(_ topic: TutorialTopic) -> Bool {
        switch (self, topic) {
        case (.mainActions, .basic), (.mainSpeed, .video), (.compoundSpeed, .video), (.pipSpeed, .video),
             (.textCreation, .text), (.textEditor, .text), (.audioHome, .audio), (.layers, .layers),
             (.sticker, .stickers), (.effects, .effects), (.color, .effects), (.canvas, .canvas),
             (.general, .motion), (.mainActions, .motion), (.motion, .motion),
             (.caption, .smart), (.export, .export): return true
        default: return false
        }
    }

    var helpTopic: TutorialTopic? {
        switch self {
        case .general: return .timeline
        case .mainActions: return .basic
        case .mainSpeed, .compoundSpeed, .pipSpeed, .curve: return .video
        case .textCreation, .textEditor: return .text
        case .audioHome, .audioOther: return .audio
        case .layers: return .layers
        case .sticker: return .stickers
        case .effects, .color: return .effects
        case .canvas: return .canvas
        case .motion: return .motion
        case .caption, .p1Options: return .smart
        case .export: return .export
        case .other, .covered: return nil
        }
    }

    var isPresentedSeparately: Bool {
        switch self { case .caption, .export, .curve, .p1Options: return true; default: return false }
    }
}

struct TutorialTipScope: Equatable {
    let route: TutorialRoute
    let clip: UUID?
    let track: TrackKind?
}

struct TutorialTipRequest: Equatable {
    let topic: TutorialTopic
    let scope: TutorialTipScope

    init?(topic: TutorialTopic, scope: TutorialTipScope) {
        guard scope.route.accepts(topic) else { return nil }
        self.topic = topic; self.scope = scope
    }

    func topic(in current: TutorialTipScope) -> TutorialTopic? {
        scope == current ? topic : nil
    }
}

enum TutorialLesson: String, Identifiable, CaseIterable {
    case basic, speed, motion, gestures, compound, mosaic, reframe, stabilization, interpolation, multicam, noise, color
    var id: String { rawValue }
    var title: AppString {
        switch self {
        case .basic: return .tutorialBasic
        case .speed: return .speed
        case .motion: return .tutorialMotion
        case .gestures: return .tutorialTimeline
        case .compound: return .p1Compound
        case .mosaic: return .p1AutoMosaic
        case .reframe: return .p1AutoReframe
        case .stabilization: return .p1Stabilization
        case .interpolation: return .p1FrameInterpolation
        case .multicam: return .p1Multicam
        case .noise: return .p1AINoise
        case .color: return .colorCorrection
        }
    }
    var steps: [TutorialStep] {
        switch self {
        case .basic: return [.scrub, .split, .text]
        case .speed: return [.speed, .curve]
        case .motion: return [.firstKey, .secondKey, .keyMotion]
        case .gestures: return [.zoom, .reorder]
        case .compound: return [.merge, .ungroup]
        case .mosaic: return [.mosaic, .mosaicReview]
        case .reframe: return [.reframe]
        case .stabilization: return [.stabilization]
        case .interpolation: return [.interpolation]
        case .multicam: return [.multicam]
        case .noise: return [.noise]
        case .color: return [.color]
        }
    }
}

enum TutorialStep: String {
    case scrub, split, text, speed, curve, firstKey, secondKey, keyMotion
    case zoom, reorder, merge, ungroup, mosaic, mosaicReview, reframe, stabilization, interpolation, multicam, noise, color

    var gesture: TutorialGesture {
        switch self {
        case .scrub, .speed, .curve, .keyMotion: return .drag
        case .zoom: return .pinch
        case .reorder: return .hold
        default: return .tap
        }
    }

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
        case .zoom: return .tutorialGuideZoom
        case .reorder: return .tutorialGuideReorder
        case .merge: return .tutorialGuideMerge
        case .ungroup: return .tutorialGuideUngroup
        case .mosaic: return .tutorialGuideMosaic
        case .mosaicReview: return .p1InspectFrameHint
        case .reframe: return .tutorialGuideReframe
        case .stabilization: return .tutorialGuideStabilize
        case .interpolation: return .tutorialGuideInterpolation
        case .multicam: return .tutorialGuideMulticam
        case .noise: return .tutorialGuideNoise
        case .color: return .tutorialGuideColor
        }
    }

    // 고정 화면 좌표나 번역 문자열이 아닌 도구 ID에 연결한다.
    func highlights(_ command: EditorToolbarCommand) -> Bool {
        switch self {
        case .split: return command == .primary(.trim) || command == .video(.split)
        case .text: return command == .primary(.text) || command == .extra(.addText)
        case .speed: return command == .primary(.trim) || command == .video(.speed)
        case .curve: return command == .primary(.trim) || command == .video(.more) || command == .video(.speed)
        case .merge, .multicam: return command == .primary(.trim) || command == .extra(.multiSelect)
        case .ungroup, .mosaic, .mosaicReview, .stabilization, .interpolation: return command == .primary(.trim) || command == .video(.more)
        case .reframe: return command == .primary(.canvas)
        case .noise: return command == .primary(.audio) || command == .extra(.voiceNoise)
        case .color: return command == .primary(.filters)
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
        case .scrub, .zoom, .reorder, .mosaicReview: return false // 실제 조작 이벤트로만 완료
        case .merge: return project.clips.contains { $0.compoundGroupID != nil }
        case .ungroup: return false // 병합 해제 명령 성공 이벤트로만 완료
        case .mosaic: return project.clips.contains { clip in
            guard let analysis=clip.subjectMosaic else{return false}
            return analysis.mosaicTracks?.tracks.contains { $0.samples.contains { $0.box != nil } } == true || analysis.mosaicTracks?.frameRepairs?.contains { !$0.regions.isEmpty } == true || analysis.samples.contains { !$0.boxes.isEmpty }
        }
        case .reframe: return project.clips.contains { $0.subjectReframe?.samples.contains { !$0.boxes.isEmpty } == true }
        case .stabilization: return project.clips.contains { $0.stabilization != nil }
        case .interpolation: return project.clips.contains { $0.interpolationOriginalFile != nil }
        case .multicam: return project.clips.contains { $0.multicam != nil }
        case .noise: return (project.cues ?? []).contains { $0.neuralSpeechMode == "speech" }
        case .color: return project.clips.contains { $0.advancedColor?.isNeutral == false }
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
    mutating func observeGesture(_ step: TutorialStep, changed: Bool) -> Bool {
        guard (step == .zoom || step == .reorder || step == .ungroup || step == .mosaicReview), current == step, changed else { return false }
        advance(); return true
    }
    mutating func observeSave(_ project: EditProject) -> Bool {
        guard current?.acceptsSavedProject(project) == true else { return false }
        advance(); return true
    }
}

struct TutorialSettingsView: View {
    var includeLessonCenter = false
    @AppStorage(TutorialPreferences.autoIntro) private var autoIntro = true
    @AppStorage(TutorialPreferences.home) private var showHome = true
    @AppStorage(TutorialPreferences.tips) private var tips = true
    @AppStorage(TutorialPreferences.highlights) private var highlights = true
    @Environment(\.locale) private var locale
    @State private var confirmReset = false

    var body: some View {
        let _ = locale
        Form {
            if includeLessonCenter {
                Section {
                    NavigationLink { TutorialLessonCenter() } label: {
                        FrameSettingsLabel(.settingsTutorialPractice, icon: "graduationcap")
                    }
                }
            }
            Section {
                Toggle(AppString.tutorialAutoIntro.localized, isOn: $autoIntro)
                Toggle(AppString.tutorialHome.localized, isOn: $showHome)
                Toggle(AppString.tutorialTips.localized, isOn: $tips)
                Toggle(AppString.tutorialHighlight.localized, isOn: $highlights)
            }
            Section {
                FramePreferenceResetRow {
                    autoIntro = true; showHome = true; tips = true; highlights = true
                }
            }
            Section {
                Button(AppString.tutorialReset.localized, role: .destructive) { confirmReset = true }
            } footer: { Text(AppString.tutorialResetNote.localized) }
        }
        .frameSettingsPage(includeLessonCenter ? .tutorialTitle : .tutorialSettings)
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

    private let pages: [(AppString, AppString, TutorialTopic)] = [
        (.tutorialWelcome, .tutorialIntroProject, .canvas),
        (.tutorialBasic, .tutorialIntroEditor, .basic),
        (.tutorialTimeline, .tutorialHelpTimeline, .timeline),
        (.tutorialExport, .tutorialHelpExport, .export)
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
                    TutorialFeatureDemo(kind: .init(topic: pages[page].2)).id(page)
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

    private var completedCount: Int {
        TutorialLesson.allCases.filter { TutorialPreferences.contains($0.id, in: completed) }.count
    }
    private var nextLesson: TutorialLesson? {
        TutorialLesson.allCases.first { !TutorialPreferences.contains($0.id, in: completed) }
    }

    var body: some View {
        let _ = locale
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                overview
                Text(AppString.tutorialTitle.localized).font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 10)], spacing: 10) {
                    ForEach(TutorialTopic.allCases) { topic in
                        NavigationLink {
                            TutorialFeaturePage(topic: topic, completed: completed, start: { practice = $0 })
                        } label: {
                            topicTile(topic)
                        }.buttonStyle(.plain)
                    }
                }
                Text(AppString.tutorialPracticeNote.localized)
                    .font(.footnote).foregroundStyle(.secondary)
            }.frame(maxWidth: 920).padding(16).frame(maxWidth: .infinity)
        }
        .background(AppTheme.background)
        .navigationTitle(AppString.tutorialTitle.localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink { TutorialSettingsView() } label: {
                    Image(systemName: "gearshape")
                }.accessibilityLabel(AppString.tutorialSettings.localized)
            }
        }
        .sheet(isPresented: $welcome, onDismiss: { introSeen = true }) {
            TutorialWelcomeView { introSeen = true; welcome = false }
        }
        .fullScreenCover(item: $practice) { lesson in TutorialPracticeHost(lesson: lesson) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { welcome = true } label: {
                Label(AppString.tutorialWelcome.localized, systemImage: "play.rectangle")
                    .font(.headline)
            }.buttonStyle(.plain)
            HStack {
                Text(AppString.tutorialPractice.localized).font(.subheadline)
                Spacer()
                Text(verbatim: "\(completedCount) / \(TutorialLesson.allCases.count)")
                    .font(.subheadline.monospacedDigit())
            }
            ProgressView(value: Double(completedCount), total: Double(TutorialLesson.allCases.count))
                .tint(AppTheme.accent)
            if let nextLesson {
                Button { practice = nextLesson } label: {
                    HStack {
                        Image(systemName: "play.circle.fill")
                        Text(nextLesson.title.localized)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.frame(minHeight: 34)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    .foregroundStyle(AppTheme.accentForeground)
            } else {
                Label(AppString.tutorialCompleted.localized, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.accent)
            }
        }.padding(16).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func topicTile(_ topic: TutorialTopic) -> some View {
        let count = topic.practiceLessons.filter { TutorialPreferences.contains($0.id, in: completed) }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: topic.icon).font(.title2).foregroundStyle(AppTheme.accent)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            Text(topic.title.localized).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !topic.practiceLessons.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: count == topic.practiceLessons.count ? "checkmark.circle.fill" : "play.circle")
                    Text(verbatim: "\(count) / \(topic.practiceLessons.count)")
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
    }
}

struct TutorialFeaturePage: View {
    let topic: TutorialTopic
    let completed: String
    let start: ((TutorialLesson) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TutorialFeatureDemo(kind: .init(topic: topic))
                Text(topic.detail.localized).font(.body)
                ForEach(topic.additionalDetails, id: \.rawValue) { detail in
                    Text(detail.localized).font(.subheadline).foregroundStyle(.secondary)
                }
                if let start, !topic.practiceLessons.isEmpty {
                    Text(AppString.tutorialPractice.localized).font(.headline)
                    ForEach(topic.practiceLessons) { lesson in
                        Button { start(lesson) } label: {
                            HStack {
                                Image(systemName: TutorialPreferences.contains(lesson.id, in: completed) ? "checkmark.circle.fill" : "play.circle")
                                    .foregroundStyle(AppTheme.accent)
                                Text(lesson.title.localized)
                                Spacer()
                                Text(verbatim: "\(lesson.steps.count)").font(.caption.monospacedDigit())
                                Image(systemName: "chevron.right").font(.caption)
                            }.padding(12).frame(minHeight: 44)
                                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(maxWidth: 560, alignment: .leading).padding(16).frame(maxWidth: .infinity)
        }.background(AppTheme.background).navigationTitle(topic.title.localized)
    }
}

// Lightweight, feature-specific diagrams; never enter the real editing or media pipeline.
enum TutorialDemoKind: Hashable {
    case split, timeline, speed, text, sticker, audio, layers, effects, canvas, motion, smart, preferences, export
    init(topic: TutorialTopic) {
        switch topic {
        case .basic: self = .split
        case .timeline: self = .timeline
        case .video: self = .speed
        case .text: self = .text
        case .stickers: self = .sticker
        case .audio: self = .audio
        case .layers: self = .layers
        case .effects: self = .effects
        case .canvas: self = .canvas
        case .motion: self = .motion
        case .smart: self = .smart
        case .preferences: self = .preferences
        case .export: self = .export
        }
    }
    init?(step: TutorialStep) {
        switch step {
        case .scrub, .zoom: self = .timeline
        case .split: self = .split
        case .text: self = .text
        case .speed: self = .speed
        case .firstKey, .secondKey, .keyMotion: self = .motion
        default: return nil
        }
    }
    var symbol: String {
        switch self {
        case .split: return "scissors"
        case .timeline: return "timeline.selection"
        case .speed: return "speedometer"
        case .text: return "textformat"
        case .sticker: return "star"
        case .audio: return "waveform"
        case .layers: return "rectangle.on.rectangle"
        case .effects: return "camera.filters"
        case .canvas: return "aspectratio"
        case .motion: return "diamond"
        case .smart: return "viewfinder"
        case .preferences: return "slider.horizontal.3"
        case .export: return "square.and.arrow.up"
        }
    }
}

private struct TutorialFeatureDemo: View {
    let kind: TutorialDemoKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playing = true
    @State private var applied = false
    @State private var sampleFrame: UIImage?

    var body: some View {
        VStack(spacing: 10) {
            preview
            timeline
            HStack {
                Image(systemName: kind.symbol).foregroundStyle(AppTheme.accent)
                if kind == .speed {
                    Text(verbatim: applied ? "2.0×" : "1.0×").monospacedDigit()
                } else {
                    Image(systemName: applied ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(applied ? AppTheme.accent : AppTheme.secondaryText)
                }
                Spacer()
                Button {
                    if reduceMotion { applied.toggle() } else { playing.toggle() }
                } label: {
                    Image(systemName: !reduceMotion && playing ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }.buttonStyle(.plain)
                    .accessibilityLabel((!reduceMotion && playing ? AppString.stop : AppString.play).localized)
            }.font(.subheadline)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
            .task {
                // Decode one small frame from the already bundled practice asset, not a second player.
                guard sampleFrame == nil,
                      let url = Bundle.main.url(forResource: "EffectSample", withExtension: "mp4") else { return }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 270)
                if let frame = try? await generator.image(at: .zero), !Task.isCancelled {
                    sampleFrame = UIImage(cgImage: frame.image)
                }
            }
            .task(id: playing && !reduceMotion) {
                guard playing, !reduceMotion else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(1600)) } catch { return }
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { applied.toggle() }
                }
            }
    }

    private var preview: some View {
        ZStack {
            Color.black
            Group {
                if let sampleFrame {
                    Image(uiImage: sampleFrame).resizable().scaledToFit()
                } else {
                    Image(systemName: "photo.fill").resizable().scaledToFit()
                        .padding(22).foregroundStyle(AppTheme.accent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .saturation(kind == .effects && applied ? 0.15 : 1)
            .scaleEffect(kind == .canvas && applied ? 1.22 : 1)
            .offset(x: kind == .motion && applied ? 30 : 0)
            if applied {
                switch kind {
                case .text:
                    Text(AppString.tutorialText.localized).font(.headline)
                        .padding(6).background(.black.opacity(0.7)).foregroundStyle(.white)
                case .sticker:
                    Image(systemName: "star.fill").font(.largeTitle).foregroundStyle(.yellow)
                case .layers:
                    Image(systemName: "photo.fill").font(.largeTitle).padding(8)
                        .background(AppTheme.elevated).offset(x: 44, y: 15)
                case .smart:
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.yellow, lineWidth: 2).frame(width: 64, height: 60)
                case .export:
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.white)
                case .preferences:
                    Image(systemName: "slider.horizontal.3").font(.largeTitle).foregroundStyle(.white)
                default: EmptyView()
                }
            }
        }.frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }

    private var timeline: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let split = kind == .split && applied
            let trackWidth = width * (kind == .speed && applied ? 0.5 : 1)
            ZStack(alignment: .topLeading) {
                HStack(spacing: split ? 5 : 0) {
                    ForEach(0..<(split ? 2 : 1), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3).fill(AppTheme.accent.opacity(0.4))
                            .overlay {
                                HStack(spacing: 1) {
                                    ForEach(0..<(split ? 2 : 4), id: \.self) { _ in
                                        if let sampleFrame {
                                            Image(uiImage: sampleFrame).resizable().scaledToFit()
                                        } else {
                                            Image(systemName: "film").font(.caption).foregroundStyle(AppTheme.primaryText)
                                        }
                                    }
                                }.clipped()
                            }
                    }
                }.frame(width: max(1, trackWidth), height: 26)
                if kind == .audio && applied {
                    Image(systemName: "waveform").foregroundStyle(AppTheme.accent)
                        .frame(width: width, height: 15).offset(y: 27)
                }
                if kind == .motion {
                    HStack {
                        Image(systemName: "diamond.fill")
                        Spacer()
                        Image(systemName: applied ? "diamond.fill" : "diamond")
                    }.font(.caption).foregroundStyle(.yellow).padding(6)
                }
                Rectangle().fill(AppTheme.primaryText).frame(width: 2, height: 40)
                    .offset(x: width * (kind == .timeline && applied ? 0.8 : 0.5))
            }
        }.frame(height: 42).accessibilityHidden(true)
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

// 앵커의 현재 위치를 읽으므로 재정렬/회전/창 크기 변경에도 좌표를 저장하지 않는다.
enum TutorialGesture: Hashable { case tap, drag, hold, pinch }

struct TutorialGuideOverlay: View {
    let anchors: [TutorialTargetAnchor]
    let title: AppString
    let instruction: AppString
    let progress: String?
    let gesture: TutorialGesture
    let completed: Bool
    let practicing: Bool
    let highlightEnabled: Bool
    @Binding var collapsed: Bool
    var stepFraction: Double? = nil
    var demoKind: TutorialDemoKind? = nil
    @State private var showDemo = false
    let finish: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let candidates = anchors.compactMap { item -> TutorialVisibleTarget? in
                guard let rect = TutorialVisibleTarget.resolve(proxy[item.anchor],
                    within: [bounds] + item.viewports.map { proxy[$0] }) else { return nil }
                return TutorialVisibleTarget(rect: rect, priority: item.priority)
            }
            let fitting = candidates.filter {
                !TutorialGuideLayout(size: proxy.size, target: $0.rect, collapsed: collapsed, compact: !practicing).frame.isNull
            }
            let target = completed ? nil : TutorialVisibleTarget.preferred(fitting)?.rect
            let layout = TutorialGuideLayout(size: proxy.size, target: target, collapsed: collapsed, compact: !practicing)
            let showCard = !layout.frame.isNull && (target != nil || practicing)
            ZStack {
                if let target, showCard, highlightEnabled, !collapsed, !completed {
                    // Keep the actual editor visible and interactive; only outline the target.
                    RoundedRectangle(cornerRadius: 9).strokeBorder(AppTheme.accent, lineWidth: 2)
                        .frame(width: target.width, height: target.height)
                        .position(x: target.midX, y: target.midY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if let target, showCard, highlightEnabled, !collapsed, !completed,
                   layout.frame.maxY <= target.minY || layout.frame.minY >= target.maxY {
                    let above = layout.frame.maxY <= target.minY
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 12))
                        .rotationEffect(.degrees(above ? 180 : 0))
                        .foregroundStyle(AppTheme.accent)
                        .position(x: min(max(target.midX, layout.frame.minX + 12), layout.frame.maxX - 12),
                                  y: above ? layout.frame.maxY + 4 : layout.frame.minY - 4)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if showCard {
                    card
                    .frame(width: layout.frame.width, height: layout.frame.height)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.accent.opacity(0.75), lineWidth: 1).allowsHitTesting(false) }
                    .position(x: layout.frame.midX, y: layout.frame.midY)
                    .accessibilityIdentifier("tutorial.guideCard")
                }
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: completed ? "checkmark.circle.fill" : "lightbulb.fill")
                    .foregroundStyle(AppTheme.accent).accessibilityHidden(true)
                Text(progress ?? title.localized).font(.caption.bold()).lineLimit(1)
                    .accessibilityLabel(title.localized + ", " + (progress ?? ""))
                    .accessibilityIdentifier("tutorial.practiceStep")
                Spacer(minLength: 0)
                if !completed {
                    Button { collapsed.toggle() } label: {
                        Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                            .frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(collapsed ? AppString.tutorialTitle.localized : AppString.tutorialGuideMinimize.localized)
                }
                Button(action: finish) {
                    Text((practicing && !completed ? AppString.tutorialSkip : AppString.tutorialDone).localized)
                        .font(.caption.bold()).frame(minHeight: 44)
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            if !collapsed {
                if let stepFraction, practicing {
                    ProgressView(value: stepFraction).tint(AppTheme.accent)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            if practicing && !completed { TutorialGestureDemonstration(gesture: gesture).id(gesture) }
                            Text(instruction.localized).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if practicing, !completed, let demoKind {
                            Button {
                                showDemo.toggle()
                            } label: {
                                Label(AppString.preview.localized, systemImage: showDemo ? "chevron.up" : "play.rectangle")
                                    .font(.caption).frame(minHeight: 44)
                            }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                            if showDemo { TutorialFeatureDemo(kind: demoKind).id(demoKind) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: demoKind) { _, _ in showDemo = false }
            }
        }.padding(.horizontal, 12).padding(.bottom, collapsed ? 0 : 8)
        .accessibilityElement(children: .contain)
    }
}

// 스크롤 콘텐츠의 실제 노출 범위. 화면 밖/가려진 버튼을 작은 가짜 앵커로 사용하지 않는다.
struct TutorialVisibleTarget {
    let rect: CGRect
    let priority: Int

    static func resolve(_ source: CGRect, within viewports: [CGRect]) -> CGRect? {
        guard !source.isNull, !source.isInfinite, source.width >= 18, source.height >= 18,
              [source.minX, source.minY, source.maxX, source.maxY].allSatisfy(\.isFinite) else { return nil }
        let visible = viewports.reduce(source) { $0.intersection($1) }
        guard !visible.isNull, visible.width >= 18, visible.height >= 18,
              visible.contains(CGPoint(x: source.midX, y: source.midY)),
              visible.width * visible.height >= source.width * source.height * 0.75 else { return nil }
        return viewports.reduce(visible.insetBy(dx: -3, dy: -3)) { $0.intersection($1) }
    }

    static func preferred(_ targets: [TutorialVisibleTarget]) -> TutorialVisibleTarget? {
        targets.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            let lhs = $0.rect.width * $0.rect.height, rhs = $1.rect.width * $1.rect.height
            if lhs != rhs { return lhs < rhs }
            if $0.rect.minY != $1.rect.minY { return $0.rect.minY < $1.rect.minY }
            return $0.rect.minX < $1.rect.minX
        }.first
    }
}

// 실제 대상 주변 네 방향을 검사한다. 대상과 겹치는 임의 좌표는 반환하지 않는다.
// 실습 진행/완료 안내에 한해 앵커가 없으면 화살표 없는 중앙 상단 안내를 사용한다.
struct TutorialGuideLayout {
    let frame: CGRect
    init(size: CGSize, target: CGRect?, collapsed: Bool, compact: Bool = false) {
        let margin: CGFloat = 8
        guard size.width.isFinite, size.height.isFinite, size.width >= 176, size.height >= 60 else {
            frame = .null; return
        }
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
        let width = min(360, bounds.width)
        let desiredHeight: CGFloat = collapsed ? 44 : (compact ? 112 : 160)
        let minHeight: CGFloat = collapsed ? 44 : 96
        guard let target else {
            let neutralWidth = min(width, 320)
            let height = min(collapsed ? 44 : 124, bounds.height)
            let y = min(bounds.minY + 52, bounds.maxY - height)
            frame = CGRect(x: bounds.midX - neutralWidth / 2, y: y, width: neutralWidth, height: height)
            return
        }
        let x = min(max(target.midX - width / 2, bounds.minX), bounds.maxX - width)
        var candidates: [CGRect] = []
        let above = min(desiredHeight, target.minY - margin - bounds.minY)
        let below = min(desiredHeight, bounds.maxY - target.maxY - margin)
        if above >= minHeight { candidates.append(CGRect(x: x, y: target.minY - margin - above, width: width, height: above)) }
        if below >= minHeight { candidates.append(CGRect(x: x, y: target.maxY + margin, width: width, height: below)) }
        let sideHeight = min(desiredHeight, bounds.height)
        let y = min(max(target.midY - sideHeight / 2, bounds.minY), bounds.maxY - sideHeight)
        let left = min(width, target.minX - margin - bounds.minX)
        let right = min(width, bounds.maxX - target.maxX - margin)
        if sideHeight >= minHeight && left >= 200 {
            candidates.append(CGRect(x: target.minX - margin - left, y: y, width: left, height: sideHeight))
        }
        if sideHeight >= minHeight && right >= 200 {
            candidates.append(CGRect(x: target.maxX + margin, y: y, width: right, height: sideHeight))
        }
        frame = candidates.filter { bounds.contains($0) && !$0.intersects(target) }.max {
            $0.width * $0.height < $1.width * $1.height
        } ?? .null
    }
}

struct TutorialGestureDemonstration: View {
    let gesture: TutorialGesture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(AppTheme.accent.opacity(0.12))
            switch gesture {
            case .tap, .hold:
                Circle().strokeBorder(AppTheme.accent, lineWidth: 1.5)
                    .frame(width: phase ? 32 : 15, height: phase ? 32 : 15)
                    .opacity(phase ? 0.35 : 1)
                #if targetEnvironment(macCatalyst)
                Image(systemName: "cursorarrow.click").offset(y: phase ? 5 : 0)
                #else
                Image(systemName: "hand.tap.fill").offset(y: phase ? 5 : 0)
                #endif
            case .drag:
                Image(systemName: "arrow.left.and.right").offset(y: -13)
                #if targetEnvironment(macCatalyst)
                Image(systemName: "cursorarrow").offset(x: phase ? 14 : -14, y: 8)
                #else
                Image(systemName: "hand.point.up.left.fill").offset(x: phase ? 14 : -14, y: 8)
                #endif
            case .pinch:
                Image(systemName: "arrow.up.left.and.arrow.down.right").offset(y: -14)
                #if targetEnvironment(macCatalyst)
                Image(systemName: phase ? "plus.magnifyingglass" : "minus.magnifyingglass").offset(y: 9)
                #else
                Image(systemName: "hand.point.up.left.fill").offset(x: phase ? -13 : -3, y: phase ? -1 : 7)
                Image(systemName: "hand.point.up.left.fill").offset(x: phase ? 13 : 3, y: phase ? 16 : 8)
                #endif
            }
        }.foregroundStyle(AppTheme.accent).font(.system(size: 19, weight: .medium))
            .frame(width: 58, height: 58)
            .accessibilityHidden(true).allowsHitTesting(false)
            .task(id: reduceMotion) {
                phase = false
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: gesture == .hold ? 0.9 : 0.45)) { phase.toggle() }
                    do { try await Task.sleep(for: .milliseconds(gesture == .hold ? 1300 : 750)) }
                    catch { return }
                }
            }
    }
}
