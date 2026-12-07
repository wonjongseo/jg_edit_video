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
        case .basic, .text: return .basic
        case .timeline: return .gestures
        case .video: return .speed
        case .motion: return .motion
        default: return nil
        }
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
        case .scrub: return .drag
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
            return analysis.mosaicTracks?.tracks.contains { $0.samples.contains { $0.box != nil } } == true || analysis.samples.contains { !$0.boxes.isEmpty }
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
                    TutorialGestureDemonstration(gesture: page == 2 ? .drag : .tap).id(page)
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

// 앵커의 현재 위치를 읽으므로 재정렬/회전/창 크기 변경에도 좌표를 저장하지 않는다.
enum TutorialGesture: Hashable { case tap, drag, hold, pinch }

struct TutorialGuideOverlay: View {
    let anchors: [Anchor<CGRect>]
    let title: AppString
    let instruction: AppString
    let progress: String?
    let gesture: TutorialGesture
    let completed: Bool
    let practicing: Bool
    @Binding var collapsed: Bool
    let finish: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let target = anchors.compactMap { anchor -> CGRect? in
                let rect = proxy[anchor].intersection(bounds)
                guard !rect.isNull, rect.width >= 18, rect.height >= 18 else { return nil }
                return rect.insetBy(dx: -3, dy: -3).intersection(bounds)
            }.min { $0.width * $0.height < $1.width * $1.height }
            let layout = TutorialGuideLayout(size: proxy.size, target: target, collapsed: collapsed)
            ZStack {
                if let target, !collapsed, !completed, practicing || !layout.frame.intersects(target) {
                    Path { path in
                        path.addRect(bounds)
                        path.addRoundedRect(in: target, cornerSize: CGSize(width: 9, height: 9))
                    }.fill(.black.opacity(0.52), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false).accessibilityHidden(true)
                    RoundedRectangle(cornerRadius: 9).strokeBorder(AppTheme.accent, lineWidth: 2)
                        .frame(width: target.width, height: target.height)
                        .position(x: target.midX, y: target.midY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if let target, !collapsed, !completed, !layout.frame.intersects(target),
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
                if practicing || (target.map { !layout.frame.intersects($0) } ?? false) {
                    card
                    .frame(width: layout.frame.width, height: layout.frame.height)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.accent.opacity(0.75), lineWidth: 1).allowsHitTesting(false) }
                    .position(x: layout.frame.midX, y: layout.frame.midY)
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
                ScrollView {
                    HStack(alignment: .top, spacing: 8) {
                        if !completed { TutorialGestureDemonstration(gesture: gesture).id(gesture) }
                        Text(instruction.localized).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(.horizontal, 12).padding(.bottom, collapsed ? 0 : 8)
        .accessibilityElement(children: .contain)
    }
}

// 작은 창에서는 더 넓은 쪽에 표시하며, 좁은 경우 접기 버튼을 통해 작업 공간을 확보한다.
struct TutorialGuideLayout {
    let frame: CGRect
    init(size: CGSize, target: CGRect?, collapsed: Bool) {
        let margin: CGFloat = 8
        let width = max(1, min(360, size.width - margin * 2))
        let top = target.map { max(0, $0.minY - margin * 2) } ?? max(0, size.height - margin * 2)
        let bottom = target.map { max(0, size.height - $0.maxY - margin * 2) } ?? 0
        let above = top >= bottom
        let available = max(top, bottom)
        if let target, available < 120, size.width > 360 {
            let left = max(0, target.minX - margin * 2)
            let right = max(0, size.width - target.maxX - margin * 2)
            let side = max(left, right)
            if side >= 210 {
                let sideWidth = min(width, side)
                let sideHeight = max(1, min(collapsed ? 44 : 160, size.height - margin * 2))
                let x = left >= right ? target.minX - margin - sideWidth : target.maxX + margin
                let y = min(max(margin, target.midY - sideHeight / 2), max(margin, size.height - margin - sideHeight))
                frame = CGRect(x: x, y: y, width: sideWidth, height: sideHeight)
                return
            }
        }
        let height = max(1, min(collapsed ? 44 : 160, max(44, available), max(1, size.height - margin * 2)))
        let x = min(max(target.map { $0.midX - width / 2 } ?? margin, margin), max(margin, size.width - margin - width))
        let preferredY = target.map { above ? $0.minY - margin - height : $0.maxY + margin } ?? margin
        let y = min(max(margin, preferredY), max(margin, size.height - height - margin))
        frame = CGRect(x: x, y: y, width: width, height: height)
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
                Image(systemName: "hand.tap.fill").offset(y: phase ? 5 : 0)
            case .drag:
                Image(systemName: "arrow.left.and.right").offset(y: -13)
                Image(systemName: "hand.point.up.left.fill").offset(x: phase ? 14 : -14, y: 8)
            case .pinch:
                Image(systemName: "arrow.up.left.and.arrow.down.right").offset(y: -14)
                Image(systemName: "hand.point.up.left.fill").offset(x: phase ? -13 : -3, y: phase ? -1 : 7)
                Image(systemName: "hand.point.up.left.fill").offset(x: phase ? 13 : 3, y: phase ? 16 : 8)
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
