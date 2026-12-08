// 스토어 이미지 촬영용 시뮬레이터 전용 도구. 배포 빌드/실기기에는 포함되지 않습니다.
#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftUI
import AVFoundation

struct StoreScreenshotSession {
    enum Scene: String, CaseIterable {
        case editor, keyframes, captions, filters, mosaic, speed, audio, export, layers, tracking
    }
    struct Manifest: Decodable {
        let videos: [String]
        let faceVideo: String?
        let speechVideo: String?
        let audio: String?
        let name: String
        let captions: [String]
        let audioLabel: String
    }

    let scene: Scene
    let directory: URL
    let language: String
    let speechLanguage: String?

    static var current: Self? {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "com.wonjongseo.frame.screenshots",
              let id = env["FRAME_SCREENSHOT_SESSION"], let uuid = UUID(uuidString: id),
              let route = env["FRAME_SCREENSHOT_SCENE"], let scene = Scene(rawValue: route),
              let language = env["FRAME_SCREENSHOT_LANGUAGE"],
              ["en", "ko", "ja", "de", "fr", "es", "zh-Hans"].contains(language) else { return nil }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("FrameStoreScreenshots", isDirectory: true)
            .appendingPathComponent(uuid.uuidString, isDirectory: true)
        return .init(scene: scene, directory: folder, language: language,
                     speechLanguage: env["FRAME_SCREENSHOT_SPEECH_LANGUAGE"].flatMap { $0.isEmpty ? nil : $0 })
    }

    var workspace: URL { directory.appendingPathComponent("Workspace", isDirectory: true) }
    var statusURL: URL { directory.appendingPathComponent("status.txt") }

    // 원본 파일은 촬영 세션의 명시적 입력 파일만 읽습니다.
    func input(_ file: String) throws -> URL {
        guard !file.isEmpty, file == (file as NSString).lastPathComponent,
              file != ".", file != ".." else { throw DemoError.invalidInput }
        let url = directory.appendingPathComponent(file)
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else { throw DemoError.invalidInput }
        return url
    }

    enum DemoError: LocalizedError {
        case invalidInput, shortClip, saveFailed
        var errorDescription: String? {
            switch self {
            case .invalidInput: "Invalid demo media input." // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            case .shortClip: "Use footage at least 3 seconds long." // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            case .saveFailed: "Could not save the isolated screenshot project." // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            }
        }
    }

    func report(_ message: String) {
        try? Data(message.utf8).write(to: statusURL, options: .atomic)
    }
    func fail(_ message: String) { report("ERROR " + message) }
    func ready(_ expected: Scene) {
        guard scene == expected else { return }
        report("READY " + expected.rawValue)
    }

    @MainActor func makeProject(in library: ProjectLibrary) async throws -> EditProject {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: input("manifest.json")))
        guard !manifest.videos.isEmpty, manifest.videos.count <= 3 else { throw DemoError.invalidInput }
        var videoNames = manifest.videos
        if scene == .mosaic || scene == .tracking, let face = manifest.faceVideo {
            videoNames[0] = face
        }
        if scene == .captions, let speech = manifest.speechVideo {
            videoNames[0] = speech
        }
        var project = try await library.createProject(from: videoNames.map(input))
        guard project.clips.allSatisfy({ !$0.isStillImage && $0.duration >= 3 }) else { throw DemoError.shortClip }
        project.name = manifest.name
        // 편집 예시는 실제 영상 구간을 사용합니다. 영상 합성/파형을 위조하지 않습니다.
        if project.clips.count == 1, let original = project.clips.first {
            let segment = min(4, original.duration / 3)
            project.clips = (0..<3).map { index in
                var clip = original
                clip.id = UUID()
                clip.start = original.start + Double(index) * segment
                clip.end = clip.start + segment
                return clip
            }
        } else {
            for index in project.clips.indices {
                project.clips[index].end = min(project.clips[index].end, project.clips[index].start + 5)
            }
        }
        if scene == .keyframes {
            let clip = project.clips[0]
            project.clips[0].mainMotion = VisualMotionTracks(scale: [
                MotionPoint(time: clip.start, x: 1, y: 0, easing: "easeInOut"),
                MotionPoint(time: clip.start + clip.duration * 0.5, x: 1.26, y: 0, easing: "easeOut"),
                MotionPoint(time: clip.end, x: 1.06, y: 0)
            ])
        }
        if scene == .filters {
            project.clips[0].tintFilter = "grade_sunlit"
            project.clips[0].filterIntensity = 0.75
        }
        let duration = project.duration
        if [.editor, .captions, .layers].contains(scene) && !(scene == .captions && speechLanguage != nil) {
            let track = UUID()
            project.overlays = manifest.captions.prefix(3).enumerated().map { index, text in
                let length = duration / Double(min(3, manifest.captions.count))
                var item = CanvasOverlay(text: text, x: 0.5, y: 0.82)
                item.textTrackID = track
                item.visibleFrom = Double(index) * length
                item.visibleUntil = min(duration, Double(index + 1) * length)
                item.subtitleRole = "caption"; item.subtitleLanguage = language
                BuiltInTextStyle.all.first(where: { $0.id == "caption" })?.apply(to: &item)
                return item
            }
        }
        if [.editor, .tracking].contains(scene) {
            // 실제 도형 레이어: 추적 완료로 표시하지 않고 영역 준비 화면을 보여 줍니다.
            var sticker = CanvasOverlay(text: nil, x: 0.7, y: 0.32,
                                        visibleFrom: 0, visibleUntil: duration, shape: "arrow")
            sticker.textColor = "FFE166"; sticker.scale = 0.7
            project.overlays = (project.overlays ?? []) + [sticker]
        }
        if scene == .editor || scene == .layers, let other = project.clips.last {
            var clip = other
            clip.id = UUID(); clip.volume = 0
            clip.end = min(clip.end, clip.start + project.clips[0].duration)
            var layer = VideoLayer(clip: clip, start: 0)
            layer.x = 0.78; layer.y = 0.22
            layer.scale = 0.85
            project.videoLayers = [layer]
        }
        if scene == .editor || scene == .audio {
            if let file = manifest.audio {
                let url = try input(file)
                let asset = AVURLAsset(url: url)
                let length = try await asset.load(.duration).seconds
                let saved = try await library.importMusic(url, projectID: project.id)
                guard length.isFinite, length > 0 else { throw DemoError.invalidInput }
                project.cues = [AudioCue(file: saved, label: manifest.audioLabel, start: 0,
                                         length: min(length, duration), volume: 0.7, kind: "music")]
            } else if let entry = AudioCatalog.effects.first(where: { AudioCatalog.resourceURL(for: $0) != nil }) {
                let file = try await library.prepareBuiltInAudio(entry, projectID: project.id)
                project.cues = [AudioCue(file: file, label: entry.displayTitle(language: language),
                                         start: 0.2, length: min(duration - 0.2, entry.duration), volume: 0.7, kind: "effect")]
            }
        }
        guard library.save(project) else { throw DemoError.saveFailed }
        return project
    }
}

@MainActor
struct StoreScreenshotRoot: View {
    let session: StoreScreenshotSession
    @StateObject private var library: ProjectLibrary
    @State private var project: EditProject?
    @State private var error: String?

    init(session: StoreScreenshotSession) {
        self.session = session
        _library = StateObject(wrappedValue: ProjectLibrary(documentsDirectory: session.workspace, tutorialPractice: true))
    }

    var body: some View {
        Group {
            if let project {
                EditorView(project: project, initialCursor: min(1.0, project.clips[0].duration * 0.35),
                           initialTimelineZoom: EditorTimelineZoomPreference(zoom: 1, fitActive: true))
                    .environmentObject(library)
            } else if let error {
                Text(verbatim: error).padding()
            } else {
                ProgressView()
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.locale, FrameLocalization.locale(for: session.language))
        .task {
            guard project == nil, error == nil else { return }
            do { project = try await session.makeProject(in: library) }
            catch {
                self.error = error.localizedDescription
                session.fail(error.localizedDescription)
            }
        }
    }
}
extension EditorView {
    // 자동 촬영에서도 동일한 편집 동작만 호출합니다. 분석 결과나 화면을 모방하지 않습니다.
    @MainActor func prepareStoreScreenshot(_ session: StoreScreenshotSession) async {
        // 초기 편집기 프레임이 실제로 렌더링될 때까지 기다립니다.
        guard await waitForStorePreview() else {
            session.fail(previewError ?? previewStillError ?? "Editor preview did not become ready.") // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            return
        }
        switch session.scene {
        case .editor:
            break
        case .keyframes:
            guard let clip = selectedClip else { session.fail("No selected clip."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            beginMotionEditor(target: .main(clip.id))
            guard motionDraft != nil else { session.fail("Keyframe editor unavailable."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            motionTab = .curve; motionChannel = .scale
        case .captions:
            chooseTool(.text)
            if let language = session.speechLanguage {
                // 요청한 실제 음성을 분석합니다. 인식 결과가 없는 경우에는 실패로 기록합니다.
                captionUseMixedAudio = false
                generateCaptions(locale: language)
                for _ in 0..<1200 {
                    if Task.isCancelled { return }
                    if let captionError { session.fail(captionError); return }
                    if let review = captionReview {
                        if review.cues.isEmpty || !review.failures.isEmpty {
                            session.fail("Speech recognition did not produce a complete caption result.") // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
                        }
                        return // 검토 화면의 실제 영상이 준비된 후 기록합니다.
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                session.fail("Speech recognition timed out; check simulator permissions and speech support.") // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            } else {
                // 인식 결과를 위조하지 않고 지원 언어를 선택하는 실제 화면을 촬영합니다.
                showCaptionLanguagePicker = true
            }
            return
        case .filters:
            chooseTool(.filters)
            guard colorDraft != nil else { session.fail("Color editor unavailable."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            colorTab = .filters
        case .mosaic:
            beginMosaicWorkspace()
            if mosaicWorkspace == nil { session.fail("Mosaic editor unavailable.") } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            return // 실제 자동 얼굴 분석 및 가림 프레임이 준비된 뒤 화면에서 기록합니다.
        case .speed:
            beginAdvancedTime(.curve)
            if advancedTimeRequest == nil { session.fail("Speed curve unavailable.") } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            return
        case .audio:
            beginAudioMode(tab: .effects)
            guard audioMode else { session.fail("Audio catalog unavailable."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
        case .export:
            showExport = true
            suspendPreviewForExport()
            return // 실제 소스 분석 완료 후 ExportSheet에서 기록합니다.
        case .layers:
            guard let layer = project.videoLayers?.first else { session.fail("No video layer."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            selectPreviewObject(.pip(layer.id))
            activeTool = .videoLayer; inspectorOpen = true
            guard selectedTrack == .pip(layer.id) else { session.fail("Could not select video layer."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
        case .tracking:
            guard let sticker = project.canvasOverlays.first(where: { $0.text == nil }) else {
                session.fail("No sticker."); return // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            }
            selectPreviewObject(.overlay(sticker.id))
            guard selectedTrack == .overlay(sticker.id) else { session.fail("Could not select sticker."); return } // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
            pausePlayback(); trackingBoxSize = 0.2; subjectTrackingError = nil; contextualOption = .tracking
        }
        // 상태 전환 후 실제 새 프리뷰가 표시될 시간을 허용합니다.
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard await waitForStorePreview() else {
            session.fail(previewError ?? previewStillError ?? "Updated preview did not become ready."); return // l10n-ignore: 배포 제외 시뮬레이터 촬영 CLI 진단
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard !Task.isCancelled else { return }
        session.ready(session.scene)
    }

    @MainActor private func waitForStorePreview() async -> Bool {
        for _ in 0..<240 {
            if Task.isCancelled { return false }
            if previewError != nil || previewStillError != nil { return false }
            if !previewLoading, !isSeeking, previewStillImage != nil, previewCanvas.width > 0 { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
    }
}
#endif
