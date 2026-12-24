import XCTest
import UIKit
import SwiftUI
import Combine
import AVFoundation
import ImageIO
import CoreImage
import UniformTypeIdentifiers
@testable import VideoEditApp

// HomeView와 동일한 item 기반 NavigationStack 및 실제 HomeEditorDestination을 사용합니다.
@MainActor
private final class EditorHomeRouteDriver: ObservableObject {
    @Published var project: EditProject?
}

private struct EditorHomeRouteHost: View {
    @ObservedObject var driver: EditorHomeRouteDriver
    let editingChanged: (Bool) -> Void
    var body: some View {
        NavigationStack {
            Color.clear.navigationDestination(item: $driver.project) { project in
                HomeEditorDestination(project: project, onEditingChanged: editingChanged)
            }
        }
    }
}

private struct PlaybackToolbarFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

final class EditorPerformanceTests: XCTestCase {
    @MainActor
    func testContinuedWorkDisabledFallbackAndIdempotentFinish() {
        var cancelled = false
        let work = FrameContinuedWork(title: AppString.export.localized, enabled: false,
            progress: { 0.25 }, cancel: { cancelled = true })
        XCTAssertFalse(work.isProtected)
        XCTAssertFalse(work.expired)
        work.succeed()
        work.finish()
        work.finish()
        XCTAssertFalse(cancelled)
        XCTAssertFalse(work.isProtected)
    }

    func testQA92ReviewPlaybackBoundsAndMotionViewport() throws {
        XCTAssertEqual(EditorReviewUXMath.playbackRange(start: 3, end: 5, duration: 10), 3...5)
        XCTAssertEqual(EditorReviewUXMath.playbackRange(start: -2, end: 99, duration: 10), 0...10)
        XCTAssertNil(EditorReviewUXMath.playbackRange(start: .nan, end: 3, duration: 10))
        XCTAssertNil(EditorReviewUXMath.playbackRange(start: 1, end: .infinity, duration: 10))
        XCTAssertNil(EditorReviewUXMath.playbackRange(start: 0, end: 1, duration: 0))
        let tail = try XCTUnwrap(EditorReviewUXMath.playbackRange(start: 12, end: 12, duration: 10))
        XCTAssertEqual(tail.lowerBound, 9.999, accuracy: 0.000001)
        XCTAssertEqual(tail.upperBound, 10, accuracy: 0.000001)
        XCTAssertEqual(EditorReviewUXMath.motionWindow(full: 10...26, center: 18, zoom: 1), 10...26)
        XCTAssertEqual(EditorReviewUXMath.motionWindow(full: 10...26, center: 18, zoom: 4), 16...20)
        XCTAssertEqual(EditorReviewUXMath.motionWindow(full: 10...26, center: -1, zoom: 16), 10...11)
        XCTAssertEqual(EditorReviewUXMath.motionWindow(full: 10...26, center: 90, zoom: 16), 25...26)
        XCTAssertEqual(EditorReviewUXMath.motionWindow(full: 2...2, center: 2, zoom: 4), 2...2)
    }

    @MainActor
    func testQA72PlaybackToolbarRuntimeLayout() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        // 실제 공통 SwiftUI 배치를 여러 폭과 선택 상태에서 독립 마운트합니다.
        let cases: [(CGFloat, Bool, CGFloat)] = [(240, true, 44), (312, true, 44), (312, false, 44), (700, true, 48)]
        for (width, selected, target) in cases {
            let layout = EditorCenteredTransportLayout(width: width, precision: true, preferredButtonWidth: target)
            let window = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: AnyView(Color.clear))
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
            var frames: [String: CGRect] = [:]
            func probe(_ name: String, width: CGFloat, height: CGFloat) -> AnyView {
                AnyView(Color.clear.frame(width: width, height: height)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: PlaybackToolbarFrames.self, value: [name: geo.frame(in: .named("playbackQA"))])
                    }))
            }
            let lead = selected ? probe("keys", width: layout.historyButtonWidth * 2, height: target) : AnyView(Color.clear)
            let center = probe("play", width: layout.transportButtonWidth, height: target)
            let right = probe("settings", width: layout.showsQuickZoom ? target * 2 : min(target, layout.sideWidth), height: target)
            host.rootView = AnyView(WorkspacePlaybackToolbarLayout(layout: layout, buttonHeight: target,
                leading: lead, center: center, trailing: right)
                .frame(width: width, height: target)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: PlaybackToolbarFrames.self, value: ["toolbar": geo.frame(in: .named("playbackQA"))])
                })
                .coordinateSpace(name: "playbackQA")
                .onPreferenceChange(PlaybackToolbarFrames.self) { frames = $0 })
            for _ in 0..<30 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if frames["play"] != nil && frames["settings"] != nil && frames["toolbar"] != nil && (!selected || frames["keys"] != nil) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(host.view.window === window)
            let play = try XCTUnwrap(frames["play"])
            let settings = try XCTUnwrap(frames["settings"])
            let toolbar = try XCTUnwrap(frames["toolbar"])
            XCTAssertEqual(play.midX, width / 2, accuracy: 0.5)
            XCTAssertNil(frames["time"])
            XCTAssertEqual(toolbar.height, target, accuracy: 0.5)
            XCTAssertEqual(toolbar.minY, play.minY, accuracy: 0.5)
            XCTAssertEqual(toolbar.maxY, play.maxY, accuracy: 0.5)
            XCTAssertEqual(settings.midY, play.midY, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(settings.minX + 0.5, play.maxX)
            if selected {
                let keys = try XCTUnwrap(frames["keys"])
                XCTAssertEqual(keys.midY, play.midY, accuracy: 0.5)
                XCTAssertLessThanOrEqual(keys.maxX, play.minX + 0.5)
            }
            host.rootView = AnyView(Color.clear)
            window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
    }

    @MainActor
    func testQA78PanZoomPresetBrowserRuntimeMount() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene:scene)
        let host = UIHostingController(rootView:AnyView(Color.clear))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = VisualMotionDraft(target:.main(UUID()),label:"Pan Zoom",timelineStart:0,duration:5,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        for width in [CGFloat(240),CGFloat(700)] {
            for category in PanZoomCategory.allCases {
                var settings = PanZoomSettings(draft:draft)
                if let preset = VisualMotionPreset.allCases.first(where:{$0.category == category}) {
                    settings.choose(preset,intensity:.strong); settings.curve = .easeIn
                }
                if category == .custom { settings.remove(in:draft) }
                host.rootView = AnyView(ScrollView {
                    PanZoomPresetBrowser(category:.constant(category),settings:settings,canEdit:true,
                        recentIDs:["panLeft","zoomInLeft"],perform:{ _ in })
                }.frame(width:width,height:480))
                for _ in 0..<3 {
                    host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                    try await Task.sleep(for:.milliseconds(100))
                }
                XCTAssertTrue(host.view.window === window)
            }
        }
        host.rootView = AnyView(Color.clear)
    }

    func testTutorialProgressRequiresActualEditsAndDistinctKeys() {
        let first = EditClip(fileName: "sample_a.mp4", sourceDuration: 3, end: 3)
        let second = EditClip(fileName: "sample_b.mp4", sourceDuration: 3, end: 3)
        var project = EditProject(name: "practice", clips: [first, second])
        var basic = TutorialPracticeProgress(lesson: .basic)
        XCTAssertFalse(basic.observeSave(project))
        XCTAssertFalse(basic.observeScrub(at: 0, project: project))
        XCTAssertFalse(basic.observeScrub(at: 3, project: project))
        XCTAssertTrue(basic.observeScrub(at: 1.5, project: project))
        var duplicate = first; duplicate.id = UUID()
        project.clips = [first, duplicate, second]
        XCTAssertFalse(basic.observeSave(project))
        var left = first; left.end = 1.5
        var right = duplicate; right.start = 1.5
        project.clips = [left, right, second]
        XCTAssertTrue(basic.observeSave(project))
        XCTAssertFalse(basic.observeSave(project))
        project.overlays = [CanvasOverlay(text: "Practice", x: 0.5, y: 0.5)]
        XCTAssertTrue(basic.observeSave(project))
        XCTAssertTrue(basic.complete)
        XCTAssertFalse(basic.observeSave(project))

        var motion = TutorialPracticeProgress(lesson: .motion)
        project.clips = [first, second]
        XCTAssertFalse(motion.observeSave(project))
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time: 0.5, x: 0.5, y: 0.5)]
        project.clips[0].mainMotion = tracks
        XCTAssertTrue(motion.observeSave(project))
        XCTAssertFalse(motion.observeSave(project))
        tracks.position?.append(MotionPoint(time: 1.5, x: 0.5, y: 0.5))
        project.clips[0].mainMotion = tracks
        XCTAssertTrue(motion.observeSave(project))
        XCTAssertFalse(motion.observeSave(project)) // 키가 있어도 같은 값이면 동작 실습 미완료
        tracks.position = [MotionPoint(time: 0.5, x: 0.5, y: 0.5), MotionPoint(time: 1.5, x: 0.8, y: 0.5)]
        project.clips[0].mainMotion = tracks
        XCTAssertTrue(motion.observeSave(project))
        XCTAssertTrue(motion.complete)

        var speed = TutorialPracticeProgress(lesson: .speed)
        XCTAssertFalse(speed.observeSave(project))
        project.clips[0].speed = 2
        XCTAssertTrue(speed.observeSave(project))
        XCTAssertFalse(speed.observeSave(project))
        project.clips[0].derivedEditType = .curve
        XCTAssertTrue(speed.observeSave(project))
        XCTAssertTrue(speed.complete)
    }

    func testTutorialGuideLayoutAndAdvancedPracticeEvidence() {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 844, height: 390), CGSize(width: 1024, height: 768)] {
            for y in [CGFloat(20), size.height / 2, size.height - 60] {
                let target = CGRect(x: size.width - 66, y: y, width: 48, height: 44)
                for collapsed in [false, true] {
                    let frame = TutorialGuideLayout(size: size, target: target, collapsed: collapsed).frame
                    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame))
                    XCTAssertFalse(frame.intersects(target))
                }
            }
        }
        var project = EditProject(name: "guide", clips: [
            EditClip(fileName: "one.mp4", sourceDuration: 3, end: 3),
            EditClip(fileName: "two.mp4", sourceDuration: 3, end: 3)
        ])
        var gestures = TutorialPracticeProgress(lesson: .gestures)
        XCTAssertFalse(gestures.observeSave(project))
        XCTAssertFalse(gestures.observeGesture(.zoom, changed: false))
        XCTAssertTrue(gestures.observeGesture(.zoom, changed: true))
        XCTAssertFalse(gestures.observeGesture(.zoom, changed: true))
        XCTAssertTrue(gestures.observeGesture(.reorder, changed: true))
        XCTAssertTrue(gestures.complete)
        var compound = TutorialPracticeProgress(lesson: .compound)
        XCTAssertFalse(compound.observeSave(project))
        let group = UUID()
        project.clips[0].compoundGroupID = group
        project.clips[1].compoundGroupID = group
        XCTAssertTrue(compound.observeSave(project))
        project.clips[0].compoundGroupID = nil
        project.clips[1].compoundGroupID = nil
        XCTAssertFalse(compound.observeSave(project))
        XCTAssertTrue(compound.observeGesture(.ungroup, changed: true))
        XCTAssertTrue(compound.complete)
        var mosaic = TutorialPracticeProgress(lesson: .mosaic)
        XCTAssertFalse(mosaic.observeSave(project))
        project.clips[0].subjectMosaic = SubjectMotionAnalysis(sourceFile: "one.mp4", samples: [],
                                                               strength: 1, padding: 0.2, blur: false)
        XCTAssertFalse(mosaic.observeSave(project))
        project.clips[0].subjectMosaic?.samples = [SubjectMotionSample(time: 0, boxes: [CGRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2)])]
        XCTAssertTrue(mosaic.observeSave(project))
        XCTAssertFalse(mosaic.observeSave(project))
        XCTAssertTrue(mosaic.observeGesture(.mosaicReview, changed: true))
        XCTAssertTrue(mosaic.complete)
        XCTAssertEqual(TutorialLesson.allCases.count, 12)
    }

    func testTutorialTipRouteAndVisibleTargetRegression() throws {
        let clip = UUID()
        func scope(_ route: TutorialRoute, clip overrideClip: UUID? = nil, track: TrackKind? = nil) -> TutorialTipScope {
            TutorialTipScope(route: route, clip: overrideClip ?? clip, track: track)
        }
        for route in [TutorialRoute.mainSpeed, .compoundSpeed, .pipSpeed] {
            let current = scope(route)
            let request = try XCTUnwrap(TutorialTipRequest(topic: .video, scope: current))
            XCTAssertEqual(request.topic(in: current), .video)
            XCTAssertNil(request.topic(in: scope(.mainActions)))
            XCTAssertNil(request.topic(in: scope(.covered)))
            XCTAssertNil(request.topic(in: scope(route, clip: UUID())))
            XCTAssertNil(request.topic(in: scope(route, track: .pip(UUID()))))
        }
        for route in [TutorialRoute.general, .mainActions, .other, .covered, .export, .curve] {
            XCTAssertNil(TutorialTipRequest(topic: .video, scope: scope(route)))
        }
        let destinations: [(TutorialTopic, TutorialRoute)] = [
            (.basic, .mainActions), (.text, .textCreation), (.text, .textEditor),
            (.audio, .audioHome), (.layers, .layers), (.stickers, .sticker),
            (.effects, .effects), (.effects, .color), (.canvas, .canvas),
            (.motion, .motion), (.smart, .caption), (.export, .export)
        ]
        for (topic, route) in destinations {
            let request = try XCTUnwrap(TutorialTipRequest(topic: topic, scope: scope(route)))
            XCTAssertNil(request.topic(in: scope(.covered)))
        }
        for route in [TutorialRoute.caption, .export, .curve, .p1Options] {
            XCTAssertTrue(route.isPresentedSeparately)
        }
        XCTAssertFalse(TutorialRoute.mainSpeed.isPresentedSeparately)
        let screen = CGRect(x: 0, y: 0, width: 320, height: 568)
        let viewport = CGRect(x: 20, y: 450, width: 280, height: 100)
        let control = CGRect(x: 32, y: 462, width: 220, height: 42)
        let visible = try XCTUnwrap(TutorialVisibleTarget.resolve(control, within: [screen, viewport]))
        XCTAssertTrue(viewport.contains(visible))
        XCTAssertNil(TutorialVisibleTarget.resolve(control.offsetBy(dx: 200, dy: 0), within: [screen, viewport]))
        XCTAssertNil(TutorialVisibleTarget.resolve(control.offsetBy(dx: 0, dy: -80), within: [screen, viewport]))
        XCTAssertNil(TutorialVisibleTarget.resolve(control.offsetBy(dx: 0, dy: 75), within: [screen, viewport]))
        XCTAssertNil(TutorialVisibleTarget.resolve(.zero, within: [screen]))
        let button = TutorialVisibleTarget(rect: CGRect(x: 30, y: 450, width: 44, height: 44), priority: 0)
        let slider = TutorialVisibleTarget(rect: visible, priority: 10)
        XCTAssertEqual(TutorialVisibleTarget.preferred([button, slider])?.rect, visible)
        XCTAssertTrue(TutorialGuideLayout(size: screen.size, target: screen, collapsed: false).frame.isNull)
        let neutral = TutorialGuideLayout(size: screen.size, target: nil, collapsed: false).frame
        XCTAssertTrue(screen.contains(neutral))
        XCTAssertEqual(neutral.midX, screen.midX, accuracy: 0.01)
        XCTAssertLessThan(neutral.minY, screen.midY)
        for size in [CGSize(width: 320, height: 568), CGSize(width: 844, height: 390), CGSize(width: 1024, height: 768)] {
            let bounds = CGRect(origin: .zero, size: size)
            for x in [CGFloat(8), size.width / 2, size.width - 60] {
                for y in [CGFloat(8), size.height / 2, size.height - 60] {
                    let target = CGRect(x: x, y: y, width: 44, height: 44)
                    for collapsed in [false, true] {
                        let frame = TutorialGuideLayout(size: size, target: target, collapsed: collapsed).frame
                        XCTAssertFalse(frame.isNull)
                        XCTAssertTrue(bounds.contains(frame))
                        XCTAssertFalse(frame.intersects(target))
                    }
                }
            }
        }
    }

    func testTutorialResetPreservesOtherSettingsAndSemanticToolIDs() throws {
        let suite = "test.frame.tutorial." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: TutorialPreferences.tips)
        defaults.set(false, forKey: TutorialPreferences.highlights)
        defaults.set(true, forKey: TutorialPreferences.introSeen)
        defaults.set("unrelated", forKey: EditorToolOrder.preferenceKey)
        TutorialPreferences.mark(TutorialLesson.basic.id, key: TutorialPreferences.completed, defaults: defaults)
        TutorialPreferences.mark(TutorialLesson.basic.id, key: TutorialPreferences.completed, defaults: defaults)
        TutorialPreferences.mark(TutorialTopic.motion.id, key: TutorialPreferences.seenTips, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: TutorialPreferences.completed), "basic")
        XCTAssertFalse(TutorialPreferences.enabled(TutorialPreferences.tips, defaults: defaults))
        XCTAssertTrue(TutorialStep.split.highlights(.video(.split)))
        XCTAssertFalse(TutorialStep.split.highlights(.video(.duplicate)))
        XCTAssertTrue(TutorialStep.curve.highlights(.video(.more)))
        TutorialPreferences.resetProgress(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: TutorialPreferences.introSeen))
        XCTAssertNil(defaults.object(forKey: TutorialPreferences.completed))
        XCTAssertNil(defaults.object(forKey: TutorialPreferences.seenTips))
        XCTAssertFalse(defaults.bool(forKey: TutorialPreferences.tips))
        XCTAssertFalse(defaults.bool(forKey: TutorialPreferences.highlights))
        XCTAssertEqual(defaults.string(forKey: EditorToolOrder.preferenceKey), "unrelated")
    }

    @MainActor
    func testTutorialLibraryUsesSeparateIndexMediaAndCursor() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let normal = ProjectLibrary(documentsDirectory: root.appendingPathComponent("normal"))
        let practice = ProjectLibrary(documentsDirectory: root.appendingPathComponent("practice"), tutorialPractice: true)
        let clip = EditClip(fileName: "source.mp4", sourceDuration: 3, end: 3)
        let real = EditProject(name: "real", clips: [clip])
        var temporary = real; temporary.name = "practice"
        XCTAssertTrue(normal.save(real))
        XCTAssertTrue(practice.save(temporary))
        XCTAssertEqual(normal.projects.first?.name, "real")
        XCTAssertEqual(practice.projects.first?.name, "practice")
        XCTAssertNotEqual(normal.mediaURL(for: clip, projectID: real.id), practice.mediaURL(for: clip, projectID: real.id))
        normal.saveEditorCursor(1, for: real)
        defer { UserDefaults.standard.removeObject(forKey: "frame.editor.cursor." + real.id.uuidString) }
        practice.saveEditorCursor(2, for: temporary)
        XCTAssertEqual(practice.editorCursor(for: temporary), 0)
        XCTAssertEqual(normal.editorCursor(for: real), 1)
    }

    func testToolOrderPreservesIndependentGroupsAndRestoresDefaults() throws {
        let defaults = EditorToolOrder()
        XCTAssertEqual(EditorToolOrderGroup.allCases.count, 9)
        for group in EditorToolOrderGroup.allCases {
            let expected = EditorToolOrderCatalog.items(group)
            XCTAssertFalse(expected.isEmpty)
            XCTAssertEqual(Set(expected.map(\.id)).count, expected.count)
            XCTAssertEqual(defaults.items(group), expected)
        }
        let global = Array(defaults.items(.global).reversed())
        let main = Array(defaults.items(.mainVideo).reversed())
        let first = EditorToolOrder(data: try XCTUnwrap(defaults.data(replacing: .global, with: global.map(\.id))))
        let second = EditorToolOrder(data: try XCTUnwrap(first.data(replacing: .mainVideo, with: main.map(\.id))))
        XCTAssertEqual(second.items(.global), global)
        XCTAssertEqual(second.items(.mainVideo), main)
        XCTAssertEqual(second.items(.pipVideo), defaults.items(.pipVideo))
        let reset = EditorToolOrder(data: try XCTUnwrap(second.data(replacing: .global, with: nil)))
        XCTAssertEqual(reset.items(.global), defaults.items(.global))
        XCTAssertEqual(reset.items(.mainVideo), main)
        XCTAssertEqual(EditorToolOrder(data: Data("broken".utf8)).items(.global), defaults.items(.global))
    }

    func testQA79StickerTrackingOrderMigration() throws {
        let defaults = EditorToolOrder()
        let ids = defaults.items(.sticker).map(\.id)
        XCTAssertEqual(ids, ["changeSticker", "splitSticker", "transformSticker", "animateSticker", "trackSticker", "duplicate", "delete", "more"])
        let legacy = ["delete", "more", "animateSticker", "changeSticker", "duplicate", "transformSticker"]
        let stored = try JSONEncoder().encode(["sticker": legacy])
        let upgraded = EditorToolOrder(data: stored)
        XCTAssertEqual(upgraded.items(.sticker).map(\.id), legacy + ["splitSticker", "trackSticker"])
        XCTAssertEqual(upgraded.items(.text), defaults.items(.text))
        let reordered = ["trackSticker", "splitSticker"] + legacy
        let saved = try XCTUnwrap(upgraded.data(replacing: .sticker, with: reordered))
        XCTAssertEqual(EditorToolOrder(data: saved).items(.sticker).map(\.id), reordered)
        let reset = try XCTUnwrap(EditorToolOrder(data: saved).data(replacing: .sticker, with: nil))
        XCTAssertEqual(EditorToolOrder(data: reset).items(.sticker), defaults.items(.sticker))
    }

    func testQA95MainVideoVolumeAndSRTToolMigration() throws {
        let defaults = EditorToolOrder()
        XCTAssertFalse(defaults.items(.mainVideo).contains { $0.command == .video(.volume) })
        XCTAssertTrue(defaults.items(.pipVideo).contains { $0.command == .video(.volume) })
        XCTAssertTrue(defaults.items(.audio).contains { $0.command == .extra(.volumeAudio) })
        let legacy = try JSONEncoder().encode(["textCreation": ["more", "translateCaptions", "addText", "autoCaptions"],
                                               "mainVideo": ["video.volume", "video.split"]])
        let migrated = EditorToolOrder(data: legacy)
        XCTAssertEqual(migrated.items(.textCreation).map(\.id),
                       ["translateCaptions", "addText", "autoCaptions", "importSrt", "exportSrt"])
        XCTAssertFalse(migrated.items(.mainVideo).contains { $0.command == .video(.volume) })
        XCTAssertEqual(migrated.items(.mainVideo).first?.id, "video.split")
    }

    func testToolOrderRemovesUnknownAndDuplicateIDsAndAppendsAddedTools() {
        let catalog = EditorToolOrderCatalog.items(.global)
        let last = catalog[catalog.count - 1]
        XCTAssertEqual(EditorToolOrder.normalized(["obsolete", last.id, last.id], catalog: catalog),
                       [last] + Array(catalog.dropLast()))
        let earlier = Array(catalog.dropLast().reversed()).map(\.id)
        XCTAssertEqual(EditorToolOrder.normalized(earlier, catalog: catalog).map(\.id), earlier + [last.id])
    }

    @MainActor
    func testFrameAdConfigurationNeverUsesLiveIDsInDevelopment() {
        XCTAssertEqual(FrameAdConfiguration.resolve(mode: "test", bundleID: "com.jongseowon.frameeditor.lite", appID: FrameAdConfiguration.testAppID), .test)
        XCTAssertNil(FrameAdConfiguration.resolve(mode: "test", bundleID: "com.wonjongseo.frame", appID: FrameAdConfiguration.liveAppID))
        XCTAssertNil(FrameAdConfiguration.resolve(mode: "live", bundleID: "com.jongseowon.frameeditor.lite", appID: FrameAdConfiguration.liveAppID))
        XCTAssertEqual(FrameAdConfiguration.resolve(mode: "live", bundleID: "com.wonjongseo.frame", appID: FrameAdConfiguration.liveAppID), .live)
        XCTAssertNil(FrameAdConfiguration.resolve(mode: "disabled", bundleID: "com.wonjongseo.frame", appID: FrameAdConfiguration.liveAppID))
        XCTAssertNil(FrameAdConfiguration.resolve(mode: "disabled", bundleID: "com.jongseowon.frameeditor.lite", appID: FrameAdConfiguration.testAppID))
        for type in [FrameAdConfiguration.Placement.banner, .adaptiveBanner, .native, .interstitial] {
            XCTAssertTrue(FrameAdConfiguration.unit(type, mode: .test).hasPrefix("ca-app-pub-3940256099942544/"))
            XCTAssertTrue(FrameAdConfiguration.unit(type, mode: .live).hasPrefix("ca-app-pub-9712392194582442/"))
        }
    }

    func testExportInterstitialConsumesOnlyDeliveredUniqueResults() {
        var gate = FrameExportAdGate()
        XCTAssertFalse(gate.consume())
        gate.rendered()
        let first = gate.resultID
        XCTAssertFalse(gate.consume())
        gate.recordDelivery(result: UUID())
        XCTAssertFalse(gate.consume())
        gate.recordDelivery(result: first)
        XCTAssertTrue(gate.consume())
        gate.recordDelivery(result: first)
        XCTAssertFalse(gate.consume())
        gate.reset()
        XCTAssertFalse(gate.consume())
        gate.rendered()
        XCTAssertNotEqual(gate.resultID, first)
        gate.recordDelivery(result: first)
        XCTAssertFalse(gate.consume())
        gate.recordDelivery(result: gate.resultID)
        XCTAssertTrue(gate.consume())
        XCTAssertFalse(gate.consume())
    }

    func testFrameAdLayoutOmitsEmptyHomeAndConstrainedEditor() {
        XCTAssertNil(FrameAdLayoutPolicy.homeInsertionIndex(count: 0))
        XCTAssertEqual(FrameAdLayoutPolicy.homeInsertionIndex(count: 1), 1)
        XCTAssertEqual(FrameAdLayoutPolicy.homeInsertionIndex(count: 12), 4)
        XCTAssertFalse(FrameAdLayoutPolicy.bannerAllowed(size: CGSize(width: 310, height: 800)))
        XCTAssertFalse(FrameAdLayoutPolicy.bannerAllowed(size: CGSize(width: 844, height: 299)))
        XCTAssertFalse(FrameAdLayoutPolicy.bannerAllowed(size: CGSize(width: 844, height: CGFloat.infinity)))
        for size in [CGSize(width: 320, height: 600), CGSize(width: 390, height: 750),
                     CGSize(width: 844, height: 390), CGSize(width: 667, height: 300),
                     CGSize(width: 820, height: 1080), CGSize(width: 1080, height: 720),
                     CGSize(width: 320, height: 300)] {
            XCTAssertTrue(FrameAdLayoutPolicy.bannerAllowed(size: size))
        }
        XCTAssertFalse(FrameAdLayoutPolicy.prefersAdaptive(size: CGSize(width: 844, height: 390)))
        XCTAssertTrue(FrameAdLayoutPolicy.prefersAdaptive(size: CGSize(width: 820, height: 1080)))
        XCTAssertTrue(FrameAdLayoutPolicy.prefersAdaptive(size: CGSize(width: 1080, height: 720)))
        XCTAssertTrue(FrameAdLayoutPolicy.bannerFits(CGSize(width: 1048, height: 90), in: CGSize(width: 1080, height: 720)))
        XCTAssertFalse(FrameAdLayoutPolicy.bannerFits(CGSize(width: 1100, height: 90), in: CGSize(width: 1080, height: 720)))
        XCTAssertFalse(FrameAdLayoutPolicy.bannerFits(CGSize(width: 800, height: 200), in: CGSize(width: 844, height: 390)))
    }

    @MainActor
    func testEditorCanvasViewportClipsOffCanvasArtworkWithoutMovingIt() throws {
        let context = CIContext(options: [.cacheIntermediates: false])
        // 100×60 실제 영상은 200×120 미리보기의 중앙에 놓입니다.
        for x in [CGFloat(5), 95, 130, -30] {
            let view = ZStack {
                Color.black
                ZStack {
                    Color.clear
                    Rectangle().fill(.red).frame(width: 40, height: 24).position(x: x, y: 30)
                }.modifier(EditorCanvasViewport(size: CGSize(width: 100, height: 60)))
            }.frame(width: 200, height: 120)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cg = try XCTUnwrap(renderer.uiImage?.cgImage)
            func red(_ px: CGFloat) -> UInt8 {
                var rgba = [UInt8](repeating: 0, count: 4)
                rgba.withUnsafeMutableBytes { buffer in
                    context.render(CIImage(cgImage: cg), toBitmap: buffer.baseAddress!, rowBytes: 4,
                        bounds: CGRect(x: px, y: 60, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                }
                return rgba[0]
            }
            XCTAssertLessThan(red(35), 20)
            XCTAssertLessThan(red(165), 20)
            if x == 5 { XCTAssertGreaterThan(red(55), 180) }
            if x == 95 { XCTAssertGreaterThan(red(145), 180) }
            if x == 130 || x == -30 { XCTAssertLessThan(red(100), 20) }
        }
    }

    func testLongStandardLayerSlicesKeepRealEdgesAndMarkerCoordinates() throws {
        for duration in [0.05, 900.0, 177 * 60.0] {
            for width in [CGFloat(320), 1200, 2400] {
                for pps in [CGFloat(15), 60, 1920] {
                    for grouped in [false, true] {
                        for center in [0, duration / 2, duration] {
                            let slice = try XCTUnwrap(TimelineMainClipSlice.standard(start: 0, end: duration,
                                center: center, pps: pps, viewport: width, grouped: grouped))
                            XCTAssertLessThanOrEqual(slice.width, width + 88)
                            XCTAssertEqual(slice.fullWidth, TimelineWorkspaceMath.standardClipWidth(duration: duration, pps: pps, grouped: grouped))
                            XCTAssertEqual(slice.x, width / 2 - CGFloat(center) * pps + slice.localOffset, accuracy: 0.001)
                            if slice.showsStart {
                                XCTAssertEqual(slice.localOffset, 0, accuracy: 0.001)
                            }
                            if slice.showsEnd {
                                XCTAssertEqual(slice.localOffset + slice.width, slice.fullWidth, accuracy: 0.001)
                            }
                            let visible = slice.visibleMarkerTime(start: 0, end: duration, pps: pps)
                            XCTAssertGreaterThanOrEqual(visible.lowerBound, 0)
                            XCTAssertLessThanOrEqual(visible.upperBound, duration)
                            if !slice.showsStart {
                                XCTAssertEqual(slice.x, width / 2 + CGFloat(visible.lowerBound - center) * pps, accuracy: 0.001)
                            }
                        }
                    }
                }
            }
        }
    }

    func testIndexedPlaybackOverlaysAndPIPMatchFullScanAndRevision() {
        let duration = 177 * 60.0
        var project = EditProject(name: "Index QA", clips: [EditClip(fileName: "source.mp4", sourceDuration: duration, end: duration)], canvas: "16:9")
        project.overlays = (0..<2400).map { index in
            var item = CanvasOverlay(text: String(index), x: 0.5, y: 0.5)
            item.visibleFrom = Double(index) * 4
            item.visibleUntil = min(duration, Double(index) * 4 + 8)
            item.hidden = index.isMultiple(of: 17)
            return item
        }
        var last = CanvasOverlay(text: "end", x: 0.5, y: 0.5)
        last.visibleFrom = duration - 10; last.visibleUntil = duration
        project.overlays?.append(last)
        project.videoLayers = (0..<50).map { index in
            VideoLayer(clip: EditClip(fileName: "layer.mp4", sourceDuration: 100, end: 100), start: Double(index) * 200)
        }
        let state = EditorProjectState(project: project)
        for time in Array(stride(from: 0.0, through: duration, by: 13.0)) + [duration] {
            XCTAssertEqual(state.overlays(at: time).map(\.id), project.canvasOverlays.filter {
                $0.hidden != true && $0.isVisible(at: time, duration: duration)
            }.map(\.id))
            let expected = (project.videoLayers ?? []).enumerated().filter {
                time >= $0.element.start && time < $0.element.start + $0.element.clip.duration
            }.map(\.offset)
            XCTAssertEqual(state.pipIndex.at(time), expected)
        }
        project.overlays?[0].hidden = true
        project.overlays?[1].visibleFrom = 1
        project.videoLayers?[0].start = 123
        let edited = EditorProjectState(project: project, previous: state)
        XCTAssertEqual(edited.overlays(at: 1).map(\.id), project.canvasOverlays.filter {
            $0.hidden != true && $0.isVisible(at: 1, duration: duration)
        }.map(\.id))
        XCTAssertFalse(edited.pipIndex.at(0).contains(0))
        XCTAssertTrue(edited.pipIndex.at(123).contains(0))
        XCTAssertEqual(edited.mediaMetadataKey, state.mediaMetadataKey)
    }

    func testDenseMarkerViewportMatchesReferenceFilter() {
        let keys = (0..<24_000).map { Double($0) / 60 }
        for lower in stride(from: -1.0, through: 400, by: 0.713) {
            let range = lower...(lower + 0.33)
            let expected = keys.filter { $0 >= range.lowerBound - 0.000001 && $0 <= range.upperBound + 0.000001 }
            XCTAssertEqual(Array(TimelineVisualKeyTimes.markers(in: keys, range: range)), expected)
        }
    }

    func testTimelineWaveformDiskCacheReopensEvictsAndRecovers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let waveform = AudioWaveform(start: 3.25, duration: 10620, peaks: [0, 0.125, 0.875, 1])
        let first = TimelineWaveformDiskCache(directory: folder, byteLimit: 1024 * 1024, countLimit: 1)
        await first.store(waveform, key: "source-a|1|all")
        let reopened = TimelineWaveformDiskCache(directory: folder, byteLimit: 1024 * 1024, countLimit: 1)
        let cached = await reopened.read("source-a|1|all")
        XCTAssertEqual(cached?.start, waveform.start)
        XCTAssertEqual(cached?.duration, waveform.duration)
        XCTAssertEqual(cached?.peaks, waveform.peaks)
        let changedSource = await reopened.read("source-a|2|all")
        XCTAssertNil(changedSource)
        await reopened.store(waveform, key: "source-b|1|all")
        let evicted = await reopened.read("source-a|1|all")
        XCTAssertNil(evicted)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data([0, 1, 2]).write(to: file)
        let corrupt = await reopened.read("source-b|1|all")
        XCTAssertNil(corrupt)
        await reopened.store(waveform, key: "source-b|1|all")
        let recovered = await reopened.read("source-b|1|all")
        XCTAssertEqual(recovered?.peaks, waveform.peaks)
        let invalid = AudioWaveform(start: 0, duration: 1, peaks: [.nan])
        await reopened.store(invalid, key: "invalid")
        let rejected = await reopened.read("invalid")
        XCTAssertNil(rejected)
    }

    func testCompositionPreparationProgressCoalescesWithoutLosingEnds() {
        var cadence = CompositionPreparationCadence()
        XCTAssertTrue(cadence.shouldPublish(index: 0, count: 100, at: 1))
        XCTAssertFalse(cadence.shouldPublish(index: 1, count: 100, at: 1.02))
        XCTAssertTrue(cadence.shouldPublish(index: 50, count: 100, at: 1.15))
        XCTAssertTrue(cadence.shouldPublish(index: 99, count: 100, at: 1.16))
    }

    @MainActor
    func testSerialPausedRendererRecoversAfterCancelledRequest() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Decoder QA", clips: [], canvas: "16:9")
        let url = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        }
        let duration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(image.cgImage), to: url, duration: 2)
        project.clips = [EditClip(fileName: "source.mp4", sourceDuration: duration, end: duration)]
        let composition = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        let renderer = EditorPausedFrameRenderer()
        let one = Task { try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.25) }
        let cancelled = Task { try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.5) }
        cancelled.cancel()
        let two = Task { try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.75) }
        let a = try await one.value
        do { _ = try await cancelled.value; XCTFail("Cancelled frame unexpectedly returned") }
        catch is CancellationError { }
        let b = try await two.value
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        await renderer.releaseCaches()
        let c = try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.25)
        XCTAssertEqual(c.width, a.width)
    }



    @MainActor
    func testAdaptivePhotoDetailPreservesInteractiveComposition() async throws {
        XCTAssertEqual(PreviewFrameQuality.scrub.sourceMaxDimension, 640)
        XCTAssertEqual(PreviewFrameQuality.precise.sourceMaxDimension, 1280)
        XCTAssertEqual(PreviewFrameQuality.photoDetail.sourceMaxDimension, 3840)
        XCTAssertEqual(PreviewFrameQuality.photoDetail.outputMaxDimension, 1920)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Photo detail QA", clips: [], canvas: "16:9")
        let url = library.projectFile("photo.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 1280), format: format).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 720, height: 1280))
            UIColor.white.setFill(); context.fill(CGRect(x: 300, y: 500, width: 120, height: 280))
        }
        let duration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(photo.cgImage), to: url, duration: 1)
        var clip = EditClip(fileName: "photo.mp4", sourceDuration: duration, end: duration)
        clip.stillImage = true
        clip.canvasFill = true
        project.clips = [clip]
        let composition = try await CompositionBuilder.make(project: project, library: library, quality: .p720, forceCustomVideoComposition: true)
        let renderer = EditorPausedFrameRenderer()
        let before = composition.videoComposition.renderSize
        let normal = try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.25)
        let detail = try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.25, quality: .photoDetail)
        let normalAgain = try await renderer.frame(asset: composition.composition, videoComposition: composition.videoComposition, time: 0.25)
        XCTAssertEqual(composition.videoComposition.renderSize, before)
        XCTAssertEqual(normal.width, 1280)
        XCTAssertEqual(normal.height, 720)
        XCTAssertEqual(detail.width, 1920)
        XCTAssertEqual(detail.height, 1080)
        XCTAssertEqual(normalAgain.width, normal.width)
        XCTAssertEqual(normalAgain.height, normal.height)
        await renderer.releaseCaches()
    }

    func testDrawingEnhancedBrushAndNeonRaster() throws {
        let size=CGSize(width:256,height:256)
        func render(_ tool: DrawingTool, opacity: Double = 1,
                    points: [DrawingPoint] = [.init(x:0.2,y:0.5),.init(x:0.4,y:0.5),.init(x:0.6,y:0.5),.init(x:0.8,y:0.5)],
                    progress: Double = 1) throws -> CGImage {
            var doc=DrawingDocument()
            doc.strokes=[.init(tool:tool,color:"FF0000",width:0.08,opacity:opacity,points:points,renderStyleVersion:2)]
            doc.changed()
            return try XCTUnwrap(DrawingArtworkRenderer.image(doc,size:size,progress:progress,cached:false))
        }
        func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
            let tile=try XCTUnwrap(image.cropping(to:CGRect(x:x,y:y,width:1,height:1)))
            var rgba=[UInt8](repeating:0,count:4)
            try rgba.withUnsafeMutableBytes { bytes in
                let ctx=try XCTUnwrap(CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(tile,in:CGRect(x:0,y:0,width:1,height:1))
            }
            return rgba
        }
        let pen=try render(.pen),brush=try render(.brush),neon=try render(.neon)
        XCTAssertEqual(try pixel(pen,128,142)[3],0)
        XCTAssertGreaterThan(try pixel(brush,128,142)[3],0)
        XCTAssertEqual(try pixel(pen,128,156)[3],0)
        XCTAssertGreaterThan(try pixel(neon,128,156)[3],0)
        XCTAssertGreaterThan(try pixel(neon,128,128)[1],150)
        XCTAssertLessThan(try pixel(brush,128,128)[1],10)
        XCTAssertLessThanOrEqual(try pixel(render(.neon,opacity:0.5),128,128)[3],129)
        XCTAssertGreaterThan(try pixel(render(.neon,points:[.init(x:0.5,y:0.5)]),128,128)[1],150)
        XCTAssertEqual(try pixel(render(.neon,progress:0.5),220,128)[3],0)
        let legacy=DrawingStroke(tool:.brush,color:"FF0000",width:0.08,opacity:1,points:[.init(x:0.2,y:0.5),.init(x:0.8,y:0.5)])
        let decoded=try JSONDecoder().decode(DrawingStroke.self,from:JSONEncoder().encode(legacy))
        XCTAssertNil(decoded.renderStyleVersion)
        XCTAssertFalse(decoded.usesEnhancedStyle)
        var updated=legacy; updated.renderStyleVersion=2
        XCTAssertTrue(try JSONDecoder().decode(DrawingStroke.self,from:JSONEncoder().encode(updated)).usesEnhancedStyle)
    }

    func testQA94DrawingVectorRoundTripAndRaster() throws {
        let size = CGSize(width: 128, height: 128)
        var document = DrawingDocument()
        let line = DrawingStroke(tool: .pen, color: "FF0000", width: 0.1, opacity: 1,
            points: [.init(x: 0.2, y: 0.5), .init(x: 0.8, y: 0.5)])
        document.strokes = [line]
        document.changed()
        let originalRevision = document.revision
        XCTAssertTrue(document.hasContent)
        XCTAssertEqual(document.strokeIndex(at: .init(x: 0.5, y: 0.5), size: size), 0)
        XCTAssertNil(document.strokeIndex(at: .init(x: 0.5, y: 0.1), size: size))
        XCTAssertEqual(try JSONDecoder().decode(DrawingDocument.self, from: JSONEncoder().encode(document)), document)
        func alpha(_ image: CGImage, x: Int, y: Int) throws -> UInt8 {
            let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return rgba[3]
        }
        let full = try XCTUnwrap(DrawingArtworkRenderer.image(document, size: size))
        XCTAssertGreaterThan(try alpha(full, x: 64, y: 64), 240)
        XCTAssertEqual(try alpha(full, x: 64, y: 12), 0)
        let empty = try XCTUnwrap(DrawingArtworkRenderer.image(document, size: size, progress: 0))
        XCTAssertEqual(try alpha(empty, x: 64, y: 64), 0)
        document.strokes.append(.init(tool: .eraser, color: "FFFFFF", width: 0.1, opacity: 1,
            points: [.init(x: 0.5, y: 0.3), .init(x: 0.5, y: 0.7)]))
        document.changed()
        XCTAssertNotEqual(document.revision, originalRevision)
        let erased = try XCTUnwrap(DrawingArtworkRenderer.image(document, size: size))
        XCTAssertEqual(try alpha(erased, x: 64, y: 64), 0)
        XCTAssertGreaterThan(try alpha(erased, x: 35, y: 64), 240)
        document.revealDuration = 2
        var overlay = CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 1, visibleUntil: 4, scale: 0.6)
        XCTAssertNil(try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(overlay)).drawing)
        XCTAssertEqual(overlay.artworkBaseScale, 0.6, accuracy: 0.000001)
        XCTAssertEqual(overlay.drawingProgress(at: 2), 1)
        var text = CanvasOverlay(text: "Test", x: 0.5, y: 0.5, scale: 1.5)
        XCTAssertEqual(text.artworkBaseScale, 1.5, accuracy: 0.000001)
        text.scale = nil
        XCTAssertEqual(text.artworkBaseScale, 1)
        overlay.drawing = document
        XCTAssertEqual(overlay.artworkBaseScale, 1)
        XCTAssertEqual(overlay.size(in: size), size)
        XCTAssertEqual(overlay.drawingProgress(at: 2), 0.5)
        XCTAssertEqual(try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(overlay)), overlay)
    }

    @MainActor
    func testQA94CaptureUsesActualCompositionAndResolution() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Capture QA", clips: [], canvas: "16:9")
        let url = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        }
        let duration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(image.cgImage), to: url, duration: 1)
        project.clips = [EditClip(fileName: "source.mp4", sourceDuration: duration, end: duration)]
        let before = try await FrameCaptureService.render(project: project, library: library, time: 0.5, quality: .p480, full: true)
        var document = DrawingDocument()
        document.strokes = [.init(tool: .line, color: "FF0000", width: 0.12, opacity: 1,
            points: [.init(x: 0.2, y: 0.5), .init(x: 0.8, y: 0.5)])]
        document.changed()
        var drawing = CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 0, visibleUntil: duration)
        drawing.drawing = document
        project.overlays = [drawing]
        let after = try await FrameCaptureService.render(project: project, library: library, time: 0.5, quality: .p480, full: true)
        XCTAssertEqual(before.width, after.width)
        XCTAssertEqual(before.height, after.height)
        XCTAssertGreaterThanOrEqual(after.width, 800)
        func center(_ image: CGImage) throws -> [UInt8] {
            let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: image.width/2, y: image.height/2, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return rgba
        }
        let original = try center(before), composite = try center(after)
        XCTAssertGreaterThan(original[2], original[0])
        XCTAssertGreaterThan(composite[0], composite[2])
    }

    func testPlaybackCadenceKeepsLatestSamplesWithoutCatchUp() {
        var cadence = EditorPlaybackCadence()
        XCTAssertTrue(cadence.shouldPublish(at: 1))
        XCTAssertTrue(cadence.shouldPublish(at: 1 + 1.0 / 30))
        cadence.reset()
        XCTAssertTrue(cadence.shouldPublish(at: 2, largeProject: true))
        XCTAssertFalse(cadence.shouldPublish(at: 2 + 1.0 / 30, largeProject: true))
        XCTAssertTrue(cadence.shouldPublish(at: 2 + 2.0 / 30, largeProject: true))
        // 메인 큐가 장시간 밀린 경우에도 이전 프레임은 재실행하지 않습니다.
        XCTAssertTrue(cadence.shouldPublish(at: 5, gap: 2.9))
        XCTAssertFalse(cadence.shouldPublish(at: 5 + 1.0 / 30))
        XCTAssertTrue(cadence.shouldPublish(at: 5 + 2.0 / 30))
        XCTAssertTrue(cadence.shouldPublish(at: 8))
        XCTAssertTrue(cadence.shouldPublish(at: 8 + 1.0 / 30))
        XCTAssertFalse(cadence.shouldPublish(at: .nan))
        cadence.reset()
        XCTAssertTrue(cadence.shouldPublish(at: 8 + 1.0 / 30))
    }

    func testLongMainClipPaintWidthAndSourceCoordinatesAreBounded() throws {
        for duration in [900.0, 177 * 60.0] {
            for scale in [CGFloat(15), 60, 240, 1920] {
                let viewWidth: CGFloat = 1200
                for center in [0.0, duration / 2, duration] {
                    let slice = try XCTUnwrap(TimelineMainClipSlice.make(start: 0, duration: duration,
                        center: center, pps: scale, viewport: viewWidth))
                    XCTAssertLessThanOrEqual(slice.width, viewWidth + 88)
                    XCTAssertEqual(slice.fullWidth, CGFloat(duration) * scale, accuracy: 0.001)
                    XCTAssertEqual(slice.x, viewWidth / 2 - CGFloat(center) * scale + slice.localOffset, accuracy: 0.001)
                    XCTAssertEqual(slice.showsStart, center == 0)
                    XCTAssertEqual(slice.showsEnd, center == duration)
                    let range = slice.visibleTime(start: 0, duration: duration)
                    XCTAssertEqual((center - range.lowerBound) * Double(scale) + Double(slice.x), Double(viewWidth / 2), accuracy: 0.001)
                }
            }
        }
        XCTAssertNil(TimelineMainClipSlice.make(start: 0, duration: 1, center: 60, pps: 60, viewport: 600))
        let short = try XCTUnwrap(TimelineMainClipSlice.make(start: 10, duration: 0.01, center: 10, pps: 60, viewport: 600))
        XCTAssertEqual(short.fullWidth, 1)
        XCTAssertTrue(short.showsStart && short.showsEnd)
    }

    func testSlicedThumbnailGridUsesStableOriginalSourceGrid() throws {
        let first = try XCTUnwrap(TimelineMainClipSlice.make(start: 10, duration: 900, center: 510, pps: 60, viewport: 1200))
        let next = try XCTUnwrap(TimelineMainClipSlice.make(start: 10, duration: 900, center: 511, pps: 60, viewport: 1200))
        func cells(_ slice: TimelineMainClipSlice) -> [TimelineThumbnailGrid.Cell] {
            TimelineThumbnailGrid.visible(start: 40, end: 940, width: Double(slice.fullWidth),
                viewportStart: Double(slice.localOffset), viewportWidth: Double(slice.width), densityViewportWidth: 1200)
        }
        let a = cells(first), b = cells(next)
        XCTAssertFalse(a.isEmpty)
        XCTAssertLessThanOrEqual(a.count, 52)
        XCTAssertGreaterThan(Set(a.map(\.id)).intersection(b.map(\.id)).count, 5)
        for cell in a {
            let worldX = first.x + CGFloat((cell.start - 40) * 60) - first.localOffset
            let expected = 600 + CGFloat((10 + cell.start - 40 - 510) * 60)
            XCTAssertEqual(worldX, expected, accuracy: 0.001)
        }
    }

    func testPauseMetricsMeasureStateObservationNotPhysicalInput() {
        let metrics = EditorInteractionMetrics()
        metrics.beginPause(at: 1, observesState: true)
        metrics.pauseCall.record(seconds: 0.01)
        metrics.observePlaybackState(playing: false, at: 1.04)
        XCTAssertEqual(metrics.pauseCall.count, 1)
        XCTAssertEqual(metrics.pauseState.count, 1)
        XCTAssertEqual(metrics.pauseState.maximum, 40, accuracy: 0.001)
        XCTAssertTrue(metrics.observePlaybackTick(at: 2, largeProject: false))
        XCTAssertTrue(metrics.observePlaybackTick(at: 3, largeProject: false))
        XCTAssertEqual(metrics.observerGap.maximum, 1000, accuracy: 0.001)
        metrics.reset()
        XCTAssertEqual(metrics.pauseCall.count, 0)
        XCTAssertEqual(metrics.pauseState.count, 0)
        XCTAssertEqual(metrics.observerGap.count, 0)
    }

    // 실제 앱 호스트에서 EditorView의 body와 생명주기/메타데이터 task를
    // 최초 진입 및 재진입 시 평가합니다. 사용자 프로젝트에는 접근하지 않습니다.
    @MainActor
    func testEditorRuntimeMountAndReopenWithMedia() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Editor runtime QA", clips: [], canvas: "16:9")
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0)
        guard duration.isFinite, duration > 0 else { return }
        let destination = library.projectFile("fixture.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        project.clips = [EditClip(fileName: "fixture.mp4", sourceDuration: duration, end: duration)]
        project.overlays = [CanvasOverlay(text: "오디오 추가", x: 0.5, y: 0.5)]
        XCTAssertTrue(library.save(project))
        // QA-58: 동일 원본으로 접힌 그룹과 일반 클립, 보조 트랙을 함께 구성합니다.
        // 원본을 수정하지 않고 복수의 편집 프로젝트 상태를 실제 창에서 평가합니다.
        var mixed = project
        mixed.id = UUID()
        mixed.name = "Mixed timeline runtime QA"
        let mixedMedia = library.projectFile("fixture.mp4", projectID: mixed.id)
        try FileManager.default.createDirectory(at: mixedMedia.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: mixedMedia)
        let additional = EditClip(fileName: "fixture.mp4", sourceDuration: duration, end: duration)
        mixed.clips.append(additional)
        XCTAssertNotNil(mixed.groupMainClips(Set(mixed.clips.map(\.id))))
        mixed.clips.append(EditClip(fileName: "fixture.mp4", sourceDuration: duration, end: duration))
        mixed.videoLayers = [VideoLayer(clip: EditClip(fileName: "fixture.mp4", sourceDuration: duration, end: duration), start: 0)]
        mixed.overlays = [
            CanvasOverlay(text: "타임라인 A", x: 0.4, y: 0.4, textTrackID: UUID()),
            CanvasOverlay(text: "타임라인 B", x: 0.6, y: 0.6, textTrackID: UUID())
        ]
        let audioURL = library.projectFile("fixture.caf", projectID: mixed.id)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(buffer.frameLength) { samples[index] = 0 }
        do {
            let audio = try AVAudioFile(forWriting: audioURL, settings: format.settings)
            try audio.write(from: buffer)
        }
        mixed.cues = [AudioCue(file: "fixture.caf", label: "QA audio", start: 0, length: min(1, duration), kind: "import")]
        XCTAssertTrue(library.save(mixed))
        let originalMedia = try Data(contentsOf: destination)
        let languageKey = FrameLocalization.preferenceKey
        let oldLanguage = UserDefaults.standard.object(forKey: languageKey)
        let scrollKey = "editor.tools.rememberScroll"
        let oldScroll = UserDefaults.standard.object(forKey: scrollKey)
        UserDefaults.standard.set(true, forKey: scrollKey)
        defer {
            if let oldScroll { UserDefaults.standard.set(oldScroll, forKey: scrollKey) }
            else { UserDefaults.standard.removeObject(forKey: scrollKey) }
            if let oldLanguage { UserDefaults.standard.set(oldLanguage, forKey: languageKey) }
            else { UserDefaults.standard.removeObject(forKey: languageKey) }
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
        let previousWindow = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(Color.clear))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKeyAndVisible()
            for id in [project.id, mixed.id] {
                UserDefaults.standard.removeObject(forKey: "frame.editor.cursor." + id.uuidString)
            }
        }
        func bridgeProbe(in view: UIView) -> TimelineTrackHeaderHoldBridge.Probe? {
            if let probe = view as? TimelineTrackHeaderHoldBridge.Probe, probe.window === window { return probe }
            for child in view.subviews {
                if let probe = bridgeProbe(in: child) { return probe }
            }
            return nil
        }
        func globalToolProbe(in view: UIView) -> EditorToolScrollMemoryBridge.Probe? {
            if let probe = view as? EditorToolScrollMemoryBridge.Probe, probe.window === window { return probe }
            for child in view.subviews {
                if let probe = globalToolProbe(in: child) { return probe }
            }
            return nil
        }
        for (index, language) in (FrameLocalization.supportedLanguages + ["ko"]).enumerated() {
            let expected = index.isMultiple(of: 2) ? project : mixed
            let expectedMedia = expected.id == project.id ? destination : mixedMedia
            UserDefaults.standard.set(language, forKey: languageKey)
            let reopened = try XCTUnwrap(ProjectLibrary(documentsDirectory: folder).projects.first(where: { $0.id == expected.id }))
            XCTAssertEqual(reopened.name, expected.name)
            XCTAssertEqual(reopened.clips, expected.clips)
            XCTAssertEqual(reopened.overlays, expected.overlays)
            XCTAssertEqual(try Data(contentsOf: expectedMedia), originalMedia)
            var appeared = false
            let route = EditorHomeRouteDriver()
            host.rootView = AnyView(EditorHomeRouteHost(driver: route, editingChanged: { appeared = $0 })
                .environmentObject(library)
                .environment(\.locale, Locale(identifier: language)))
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            route.project = reopened
            for _ in 0..<50 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                if appeared && bridgeProbe(in: host.view) != nil && globalToolProbe(in: host.view) != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(appeared, "편집기 실제 View 생성 및 진입에 성공해야 합니다.")
            // QA-38: 실제 창의 SwiftUI geometry 및 modifier 계층을 반복 평가합니다.
            // Development Lite 최적화 빌드에서도 최초 진입/후속 레이아웃이 살아 있어야 합니다.
            for _ in 0..<5 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(host.view.window === window)
            // 진입 콜백만으로 통과하지 않습니다. 실제 네이티브 타임라인 probe와
            // 정확한 ScrollView에 홀드/팬 인식기가 한 번씩 붙었음을 확인합니다.
            _ = try XCTUnwrap(globalToolProbe(in: host.view), "전체 도구의 실제 가로 스크롤 브리지가 마운트되어야 합니다.")
            let probe = try XCTUnwrap(bridgeProbe(in: host.view))
            var scrollAncestor = probe.superview
            while let ancestor = scrollAncestor, !(ancestor is UIScrollView) {
                scrollAncestor = ancestor.superview
            }
            let scroll = try XCTUnwrap(scrollAncestor as? UIScrollView)
            XCTAssertTrue(scroll.isDirectionalLockEnabled)
            let recognizers = (scroll.gestureRecognizers ?? []).filter { $0.delegate is TimelineTrackHeaderHoldBridge.Coordinator }
            XCTAssertEqual(recognizers.filter { $0 is UILongPressGestureRecognizer }.count, 1)
            XCTAssertEqual(recognizers.filter { $0 is UIPanGestureRecognizer }.count, 1)
            XCTAssertEqual(try Data(contentsOf: expectedMedia), originalMedia)
            route.project = nil
            for _ in 0..<30 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                if !appeared && bridgeProbe(in: host.view) == nil && globalToolProbe(in: host.view) == nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertFalse(appeared, "홈 복귀 시 편집 세션이 종료되어야 합니다.")
            XCTAssertNil(bridgeProbe(in: host.view))
            XCTAssertNil(globalToolProbe(in: host.view))
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    // 실제 최적화 SwiftUI 창에서 텍스트 애니메이션 -> 키 편집 전환을 평가합니다.
    @MainActor
    func testOverlayKeyframeRuntimeMount() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.1)
        var project = EditProject(name: "Keyframe runtime QA", clips: [EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)])
        let item = CanvasOverlay(text: "키프레임", x: 0.5, y: 0.5)
        project.overlays = [item]
        let destination = library.projectFile("qa.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        XCTAssertTrue(library.save(project))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(Color.clear))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        for _ in 0..<2 {
            var mounted = false
            host.rootView = AnyView(NavigationStack {
                EditorView(project: project, initialCursor: 0.1, initialKeyframeOverlayID: item.id,
                           motionRuntimeAppearance: { mounted = true })
                    .environmentObject(library)
            })
            for _ in 0..<50 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if mounted { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(mounted, "텍스트 키프레임 상세 화면의 onAppear에 도달해야 합니다.")
            for _ in 0..<5 { host.view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(library.projects.first(where: { $0.id == project.id })?.canvasOverlays, [item])
    }

    // 실제 홈의 생성 화면 마운트를 검증합니다. 물리 탭 전달은 별도 UI/기기 검증 대상입니다.
    @MainActor
    func testHomeCreationRouteMountWithThreeExistingProjects() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = UserDefaults.standard
        let keys = [ProjectTemplateChoice.defaultKey, TutorialPreferences.introSeen, ProjectBackupCoordinator.autoKey]
        let previousValues = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previousValues) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(ProjectTemplateChoice.askID, forKey: ProjectTemplateChoice.defaultKey)
        defaults.set(true, forKey: TutorialPreferences.introSeen)
        defaults.set(false, forKey: ProjectBackupCoordinator.autoKey)
        let library = ProjectLibrary(documentsDirectory: folder)
        let backup = ProjectBackupCoordinator()
        let sync = ProjectSyncCoordinator(directory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        for duration in [882.0, 19.0, 118.0] {
            let project = EditProject(name: "Home route QA", clips: [EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)])
            let destination = library.projectFile("qa.mp4", projectID: project.id)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sample, to: destination)
            XCTAssertTrue(library.save(project))
        }
        let ids = Set(library.projects.map(\.id))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        for _ in 0..<2 {
            let window = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: AnyView(Color.clear))
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
            var appeared: HomeCreationStep?
            host.rootView = AnyView(HomeView(runtimeStartCreation: true, runtimeCreationAppearance: { appeared = $0 })
                .environmentObject(library).environmentObject(backup).environmentObject(sync))
            for _ in 0..<80 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if appeared != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(appeared, .template)
            XCTAssertTrue(host.view.window === window)
            XCTAssertEqual(Set(library.projects.map(\.id)), ids)
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    // QA-23j: 내보내기 전용 실제 합성 및 취소/재준비 검증.
    @MainActor
    func testExportPlaybackSessionPreparationAndCancellation() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.1)
        let project = EditProject(name: "Export preview QA", clips: [
            EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)
        ])
        let destination = library.projectFile("qa.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        XCTAssertTrue(library.save(project))
        let source = try Data(contentsOf: destination)
        let session = ExportPlaybackSession()
        session.prepare(project: project, library: library)
        session.stop()
        await session.drain()
        XCTAssertNil(session.player.currentItem)
        XCTAssertFalse(session.ready)
        XCTAssertFalse(session.loading)
        session.prepare(project: project, library: library)
        for _ in 0..<300 {
            if session.ready || session.failure != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(session.ready, session.failure ?? "합성 미리보기 준비")
        XCTAssertNotNil(session.poster)
        XCTAssertNotNil(session.player.currentItem?.videoComposition)
        XCTAssertEqual(session.duration, duration, accuracy: 0.05)
        session.stop()
        await session.drain()
        XCTAssertNil(session.player.currentItem)
        XCTAssertNil(session.poster)
        XCTAssertEqual(try Data(contentsOf: destination), source)
        XCTAssertEqual(library.projects.first(where: { $0.id == project.id })?.clips, project.clips)
    }

    @MainActor
    func testUnifiedCatalogAdaptiveColumnsAndExpansionRuntime() async throws {
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 370, desktop: false).count, 2)
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 370, sticker: true, desktop: false).count, 4)
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 900, desktop: true).count, 2)
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 280, desktop: false).count, 2)
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 1200, desktop: true).count, 2)
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 150, desktop: true).count, 1)
        XCTAssertEqual(EditorCatalogMetrics.columns(width: 1200, sticker: true, desktop: true).count, 12)
        XCTAssertEqual(EditorCatalogMetrics.columnCount(width: .nan, minimum: 94, maximum: 10), 1)
        XCTAssertEqual(EditorCatalogMetrics.columnCount(width: 40, minimum: 94, maximum: 10), 1)
        XCTAssertEqual(EditorCatalogMetrics.defaultPanelFraction(landscape: false), 0.74)
        XCTAssertEqual(EditorCatalogMetrics.defaultPanelFraction(landscape: true), 0.66)
        XCTAssertEqual(StickerPanelLayout.fraction(0.88, available: 1500, landscape: true, catalogPriority: true), 0.88, accuracy: 0.001)
        XCTAssertEqual(StickerPanelLayout.fraction(0.88, available: 1500, landscape: false, catalogPriority: true), 0.88, accuracy: 0.001)
        XCTAssertEqual(StickerPanelLayout.fraction(0.88, available: 1500, landscape: true), 0.75, accuracy: 0.001)
        XCTAssertLessThanOrEqual(StickerPanelLayout.fraction(0.88, available: 500, landscape: false, catalogPriority: true), 0.75)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.1)
        let clip = EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)
        let project = EditProject(name: "Catalog runtime QA", clips: [clip])
        let destination = library.projectFile("qa.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        XCTAssertTrue(library.save(project))
        let bytes = try Data(contentsOf: destination)
        let history = library.loadHistory(projectID: project.id)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        for route in EditorCatalogRuntimeRoute.allCases {
            if route == .music && AudioCatalog.libraryMusic.isEmpty { continue }
            let window = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: AnyView(Color.clear))
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
            var states: [Bool] = []
            var action: (() -> Void)?
            host.rootView = AnyView(NavigationStack {
                EditorView(project: project, initialCursor: duration * 0.2,
                    initialCatalogRoute: route, catalogRuntimeAppearance: { expanded, toggle in
                        states.append(expanded); action = toggle
                    }).environmentObject(library)
            })
            for _ in 0..<60 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if states.last == false { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(states.last, false, route.rawValue)
            for expected in [true, false] {
                let before = states.count
                try XCTUnwrap(action)()
                for _ in 0..<40 {
                    host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                    if states.dropFirst(before).contains(expected) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                XCTAssertTrue(states.dropFirst(before).contains(expected), route.rawValue)
                XCTAssertTrue(host.view.window === window)
            }
            action = nil
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(100))
            window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible()
            XCTAssertEqual(library.projects.first { $0.id == project.id }?.clips, project.clips)
            XCTAssertEqual(library.projects.first { $0.id == project.id }?.canvasOverlays, project.canvasOverlays)
            XCTAssertEqual(library.loadHistory(projectID: project.id).undo.count, history.undo.count)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
        }
    }

    // 필터에서 기본/고급 조정과 내 필터를 반복 진입하고 실제 적용/취소 및 원본 보존을 확인합니다.
    @MainActor
    func testColorAdjustmentAllTabsRuntimeMountAndCommit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.1)
        let clip = EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)
        let project = EditProject(name: "Color adjustment runtime QA", clips: [clip])
        let destination = library.projectFile("qa.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        XCTAssertTrue(library.save(project))
        let original = try Data(contentsOf: destination)
        let history = library.loadHistory(projectID: project.id)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })

        for keep in [false, true] {
            let window = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: AnyView(Color.clear))
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
            var mounted: [(EditorPanelTab, Bool)] = []
            var controls: ColorRuntimeControls?
            host.rootView = AnyView(NavigationStack {
                EditorView(project: project, initialCursor: duration * 0.2,
                    initialColorEditor: true, colorRuntimeAppearance: { tab, advanced, actions in
                        mounted.append((tab, advanced)); controls = actions
                    }).environmentObject(library)
            })
            for _ in 0..<60 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if mounted.contains(where: { $0.0 == .filters }) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(mounted.contains(where: { $0.0 == .filters }))
            let actions = try XCTUnwrap(controls)
            let sequence: [(EditorPanelTab, Bool)] = [
                (.colorAdjust, false), (.colorAdjust, true), (.colorAdjust, false),
                (.myFilters, false), (.filters, false), (.colorAdjust, false),
                (.colorAdjust, true), (.colorAdjust, false)
            ]
            for (tab, advanced) in sequence {
                let count = mounted.count
                actions.advanced.wrappedValue = advanced
                actions.tab.wrappedValue = tab
                for _ in 0..<50 {
                    host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                    if mounted.dropFirst(count).contains(where: { $0.0 == tab && $0.1 == advanced }) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                XCTAssertTrue(mounted.dropFirst(count).contains(where: { $0.0 == tab && $0.1 == advanced }),
                    "Actual color tab: \(tab.rawValue), advanced=\(advanced)")
                for _ in 0..<3 { host.view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
            }
            let latest = try XCTUnwrap(controls)
            latest.changeBrightness(0.25)
            try await Task.sleep(for: .milliseconds(250))
            latest.finish(keep)
            for _ in 0..<20 {
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
            let saved = try XCTUnwrap(library.projects.first(where: { $0.id == project.id }))
            XCTAssertEqual(saved.clips.first?.brightness ?? 0, keep ? 0.25 : 0, accuracy: 0.000001)
            XCTAssertEqual(saved.clips.first?.fileName, clip.fileName)
            XCTAssertEqual(saved.clips.first?.duration ?? 0, duration, accuracy: 0.001)
            let after = library.loadHistory(projectID: project.id)
            XCTAssertEqual(after.undo.count, history.undo.count + (keep ? 1 : 0))
            XCTAssertEqual(after.redo.count, history.redo.count)
            XCTAssertEqual(try Data(contentsOf: destination), original)
            controls = nil
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(200))
            window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
    }

    func testColorAdjustmentSafetyRejectsNonfiniteAndBoundsValues() {
        XCTAssertEqual(ColorAdjustmentSafety.value(.nan, range: -0.5...0.5, fallback: 0), 0)
        XCTAssertEqual(ColorAdjustmentSafety.value(.infinity, range: 0...2, fallback: 1), 1)
        XCTAssertEqual(ColorAdjustmentSafety.value(-.infinity, range: 0...1, fallback: 1), 1)
        XCTAssertEqual(ColorAdjustmentSafety.value(10, range: 0...2, fallback: 1), 2)
        XCTAssertEqual(ColorAdjustmentSafety.value(-10, range: -0.5...0.5, fallback: 0), -0.5)
        XCTAssertEqual(ColorAdjustmentSafety.value(0.25, range: -0.5...0.5, fallback: 0), 0.25)
    }

    // QA-70 후속: 실제 음성/일반 오디오 트랙 선택에서 키프레임 화면을 반복 마운트합니다.
    @MainActor
    func testAudioKeyframeWorkspaceRuntimeMount() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.1)
        let length = min(1, duration)
        var project = EditProject(name: "Audio keyframe runtime QA", clips: [EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)])
        let destination = library.projectFile("qa.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        let audioURL = library.projectFile("voice.caf", projectID: project.id)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(buffer.frameLength) { samples[index] = Float(sin(Double(index) * 0.06) * 0.2) }
        do {
            let audio = try AVAudioFile(forWriting: audioURL, settings: format.settings)
            try audio.write(from: buffer)
        }
        let emptyVoice = AudioCue(file: "voice.caf", label: "Voice", start: 0, length: length, kind: "voice")
        var keyedVoice = AudioCue(file: "voice.caf", label: "Narration", start: 0, length: length, kind: "voice")
        keyedVoice.setVolumePoint(at: length * 0.2, value: 0.6)
        keyedVoice.setBalancePoint(at: length * 0.5, value: -0.2)
        let music = AudioCue(file: "voice.caf", label: "Music", start: 0, length: length, kind: "music")
        let effect = AudioCue(file: "voice.caf", label: "Effect", start: 0, length: length, kind: "effect")
        project.cues = [emptyVoice, keyedVoice, music, effect]
        XCTAssertTrue(library.save(project))
        let originalAudio = try Data(contentsOf: audioURL)
        let originalVideo = try Data(contentsOf: destination)
        let history = library.loadHistory(projectID: project.id)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        for cue in [emptyVoice, keyedVoice, music, effect, emptyVoice, keyedVoice] {
            let window = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: AnyView(Color.clear))
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
            var mounted = false
            host.rootView = AnyView(NavigationStack {
                EditorView(project: project, initialCursor: length * 0.3, initialAudioKeyframeID: cue.id,
                           audioKeyframeRuntimeAppearance: { mounted = true }).environmentObject(library)
            })
            for _ in 0..<60 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if mounted { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(mounted, "오디오 키프레임 실제 컨트롤 표시: \(cue.kind)")
            XCTAssertTrue(host.view.window === window)
            for _ in 0..<5 { host.view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(200))
            window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        let saved = try XCTUnwrap(library.projects.first(where: { $0.id == project.id }))
        XCTAssertEqual(saved.cues, project.cues)
        XCTAssertEqual(library.loadHistory(projectID: project.id).undo.count, history.undo.count)
        XCTAssertEqual(library.loadHistory(projectID: project.id).redo.count, history.redo.count)
        XCTAssertEqual(try Data(contentsOf: audioURL), originalAudio)
        XCTAssertEqual(try Data(contentsOf: destination), originalVideo)
    }

    // QA-70: 최적화된 실제 호스트에서 메인 영상 및 텍스트의 3개 탭을 반복 평가합니다.
    @MainActor
    func testKeyframeWorkspaceAllTabsRuntimeMount() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: sample).load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.1)
        let cursor = duration * 0.2
        var clip = EditClip(fileName: "qa.mp4", sourceDuration: duration, end: duration)
        clip.mainMotion = VisualMotionTracks(position: [
            MotionPoint(time: cursor, x: 0.5, y: 0.5, easing: "linear"),
            MotionPoint(time: duration * 0.75, x: 0.65, y: 0.55)
        ])
        var project = EditProject(name: "Keyframe tabs runtime QA", clips: [clip])
        let item = CanvasOverlay(text: "Keyframe QA", x: 0.5, y: 0.5)
        project.overlays = [item]
        let destination = library.projectFile("qa.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: destination)
        XCTAssertTrue(library.save(project))
        let originals = try Data(contentsOf: destination)
        let history = library.loadHistory(projectID: project.id)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })

        for overlay in [false, true, false, true] {
            let window = UIWindow(windowScene: scene)
            let host = UIHostingController(rootView: AnyView(Color.clear))
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
            var mountedTabs: [EditorPanelTab] = []
            var tabBinding: Binding<EditorPanelTab>?
            var appeared = false
            host.rootView = AnyView(NavigationStack {
                EditorView(project: project, initialCursor: cursor, initialKeyframeOverlayID: overlay ? item.id : nil,
                           motionRuntimeAppearance: { appeared = true }, initialKeyframeMain: !overlay,
                           motionRuntimeTabAppearance: { tab, binding in
                               mountedTabs.append(tab); tabBinding = binding
                           }).environmentObject(library)
            })
            for _ in 0..<60 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if appeared && mountedTabs.contains(.properties) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(appeared)
            XCTAssertTrue(mountedTabs.contains(.properties))
            XCTAssertTrue(host.view.window === window)
            let binding = try XCTUnwrap(tabBinding)
            let sequence: [EditorPanelTab] = [.keyframes, .curve, .properties, .curve, .keyframes, .properties]
            for tab in sequence {
                let previousCount = mountedTabs.count
                binding.wrappedValue = tab
                for _ in 0..<40 {
                    host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                    if mountedTabs.dropFirst(previousCount).contains(tab) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                XCTAssertTrue(mountedTabs.dropFirst(previousCount).contains(tab), "실제 탭 화면이 표시되어야 합니다: \(tab.rawValue)")
                for _ in 0..<3 { host.view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
            }
            host.rootView = AnyView(Color.clear)
            try await Task.sleep(for: .milliseconds(200))
            window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        let saved = try XCTUnwrap(library.projects.first(where: { $0.id == project.id }))
        XCTAssertEqual(saved.clips.first?.mainMotion, clip.mainMotion)
        XCTAssertEqual(saved.canvasOverlays, [item])
        XCTAssertEqual(library.loadHistory(projectID: project.id).undo.count, history.undo.count)
        XCTAssertEqual(library.loadHistory(projectID: project.id).redo.count, history.redo.count)
        XCTAssertEqual(try Data(contentsOf: destination), originals)
    }

    // 자막 전처리도 공통 CAF 설정으로 모노·스테레오 파일을 안전하게 다시 읽을 수 있어야 합니다.
    func testCaptionAudioConditionerPCMFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for rate in [44_100.0, 48_000.0] {
            for channelCount in [AVAudioChannelCount(1), AVAudioChannelCount(2)] {
                let source = folder.appendingPathComponent("input-\(Int(rate))-\(channelCount).caf")
                let destination = folder.appendingPathComponent("conditioned-\(Int(rate))-\(channelCount).caf")
                let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channelCount))
                let frames = AVAudioFrameCount(rate / 10)
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
                buffer.frameLength = frames
                let data = try XCTUnwrap(buffer.floatChannelData)
                for channel in 0..<Int(channelCount) {
                    for frame in 0..<Int(frames) {
                        data[channel][frame] = 0.08 * Float(sin(2 * Double.pi * Double(220 + channel * 110) * Double(frame) / rate))
                    }
                }
                let diskFormat = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
                    sampleRate: rate, channels: channelCount, interleaved: true))
                do {
                    let file = try AVAudioFile(forWriting: source, settings: diskFormat.settings,
                                               commonFormat: .pcmFormatFloat32, interleaved: false)
                    try file.write(from: buffer)
                }
                let original = try Data(contentsOf: source)
                XCTAssertTrue(try CaptionAudioConditioner.render(source: source, destination: destination))
                let output = try AVAudioFile(forReading: destination, commonFormat: .pcmFormatFloat32, interleaved: false)
                XCTAssertEqual(output.processingFormat.sampleRate, rate)
                XCTAssertEqual(output.processingFormat.channelCount, channelCount)
                XCTAssertEqual(output.length, AVAudioFramePosition(frames))
                let decoded = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: frames))
                try output.read(into: decoded)
                let samples = try XCTUnwrap(decoded.floatChannelData)
                XCTAssertEqual(decoded.frameLength, frames)
                for channel in 0..<Int(channelCount) {
                    let values = UnsafeBufferPointer(start: samples[channel], count: Int(decoded.frameLength))
                    XCTAssertTrue(values.allSatisfy { $0.isFinite })
                    XCTAssertTrue(values.contains { abs($0) > 0.001 })
                }
                XCTAssertEqual(try Data(contentsOf: source), original)
            }
        }
    }

    @MainActor
    func testNeuralSpeechPCMAndVideoContainer() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audioURL = folder.appendingPathComponent("source.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for c in 0..<2 { for i in 0..<44_100 { channels[c][i] = 0.15 * Float(sin(Double(i) * 0.03)) } }
        let diskFormat = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
            sampleRate: 44_100, channels: 2, interleaved: true))
        do {
            let file = try AVAudioFile(forWriting: audioURL, settings: diskFormat.settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        let sourceData = try Data(contentsOf: audioURL)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let video = AVURLAsset(url: sample), audio = AVURLAsset(url: audioURL)
        let videoTracks = try await video.loadTracks(withMediaType: .video)
        let audioTracks = try await audio.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let composition = AVMutableComposition()
        let videoOut = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let audioOut = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        let second = CMTime(seconds: 1, preferredTimescale: 600)
        try videoOut.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: videoTrack, at: .zero)
        try audioOut.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: audioTrack, at: .zero)
        let movie = folder.appendingPathComponent("source.mov")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        exporter.outputURL = movie; exporter.outputFileType = .mov
        await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
        XCTAssertEqual(exporter.status, .completed, exporter.error?.localizedDescription ?? "")
        let movieData = try Data(contentsOf: movie)
        for (i, source) in [audioURL, movie].enumerated() {
            for residual in [false, true] {
                let output = folder.appendingPathComponent("out-\(i)-\(residual).caf")
                do {
                    try await NeuralSpeechRenderer.shared.render(source: source, destination: output, residual: residual, progress: { _ in })
                } catch {
                    XCTFail("RNNoise source=\(source.lastPathComponent), residual=\(residual): \(error)")
                    throw error
                }
                let rendered = try AVAudioFile(forReading: output)
                XCTAssertEqual(rendered.processingFormat.sampleRate, 48_000)
                XCTAssertEqual(rendered.processingFormat.channelCount, 2)
                XCTAssertEqual(Double(rendered.length) / 48_000, 1, accuracy: 0.02)
                let remaining = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                XCTAssertFalse(remaining.contains(where: { $0.hasPrefix("rnnoise_") }))
            }
        }
        XCTAssertEqual(try Data(contentsOf: audioURL), sourceData)
        XCTAssertEqual(try Data(contentsOf: movie), movieData)

        // 480 프레임 경계 뒤 1샘플 및 비정수 리샘플 길이까지 실제 출력으로 검사합니다.
        for rate in [44_100.0, 48_000.0] {
            let partial = folder.appendingPathComponent("partial-\(Int(rate)).caf")
            let result = folder.appendingPathComponent("partial-result-\(Int(rate)).caf")
            let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            let data = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 481))
            data.frameLength = 481
            let samples = try XCTUnwrap(data.floatChannelData)
            for i in 0..<481 { samples[0][i] = 0.15 * Float(sin(Double(i) * 0.03)) }
            do {
                let disk = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
                    sampleRate:rate,channels:1,interleaved:true))
                let file = try AVAudioFile(forWriting:partial,settings:disk.settings,
                    commonFormat:.pcmFormatFloat32,interleaved:false)
                try file.write(from:data)
            }
            let originalBytes = try Data(contentsOf: partial)
            try await NeuralSpeechRenderer.shared.render(source:partial,destination:result,residual:false,progress:{_ in})
            let rendered = try AVAudioFile(forReading:result)
            let expected = AVAudioFramePosition((481.0*48_000/rate).rounded())
            XCTAssertEqual(rendered.length,expected)
            XCTAssertEqual(rendered.processingFormat.channelCount,1)
            let reread = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:rendered.processingFormat,frameCapacity:AVAudioFrameCount(expected)))
            try rendered.read(into:reread)
            XCTAssertEqual(Int64(reread.frameLength),expected)
            let outputSamples = try XCTUnwrap(reread.floatChannelData)
            XCTAssertTrue((0..<Int(reread.frameLength)).allSatisfy{outputSamples[0][$0].isFinite})
            let resultBytes = try Data(contentsOf: result)
            do {
                try await NeuralSpeechRenderer.shared.render(source:partial,destination:result,residual:true,progress:{_ in})
                XCTFail("Existing output must not be overwritten")
            } catch {}
            XCTAssertEqual(try Data(contentsOf: result),resultBytes)
            XCTAssertEqual(try Data(contentsOf: partial),originalBytes)
        }
        let canceled = folder.appendingPathComponent("canceled.caf")
        let cancellation = Task {
            try await NeuralSpeechRenderer.shared.render(source:movie,destination:canceled,residual:false,progress:{_ in})
        }
        cancellation.cancel()
        do { try await cancellation.value; XCTFail("Canceled render must fail") }
        catch is CancellationError {}
        catch { XCTFail("Unexpected cancellation error: \(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath:canceled.path))
        let remaining = try FileManager.default.contentsOfDirectory(atPath:folder.path)
        XCTAssertFalse(remaining.contains(where: { $0.hasPrefix("rnnoise_") }))
    }

    func testBoundedLatencyHistogramForLongExports() {
        var histogram = PerformanceLatencyHistogram()
        for _ in 0..<950 { histogram.record(seconds: 0.012) }
        for _ in 0..<49 { histogram.record(seconds: 0.050) }
        histogram.record(seconds: 6)
        histogram.record(seconds: .nan)
        XCTAssertEqual(histogram.count, 1000)
        XCTAssertEqual(histogram.percentile(0.5), 12, accuracy: 0.001)
        XCTAssertEqual(histogram.percentile(0.95), 12, accuracy: 0.001)
        XCTAssertEqual(histogram.percentile(0.99), 50, accuracy: 0.001)
        XCTAssertEqual(histogram.maximum, 6000, accuracy: 0.001)
    }

    func testAnalysisWindowsCover177MinutesWithoutGaps() {
        let duration = 177.0*60
        let windows = AudioWaveform.smartEditWindows(duration: duration)
        XCTAssertEqual(windows.first?.lowerBound, 0)
        XCTAssertEqual(windows.last?.upperBound, duration)
        XCTAssertTrue(windows.allSatisfy { $0.upperBound-$0.lowerBound <= 240 })
        for (a,b) in zip(windows,windows.dropFirst()) { XCTAssertEqual(a.upperBound,b.lowerBound) }
        XCTAssertTrue(AudioWaveform.smartEditWindows(duration: .infinity).isEmpty)
    }

    func testWideInspectorNeedsRoomForPreviewAndDetails() {
        XCTAssertTrue(EditorAdaptiveLayout.usesWideInspector(CGSize(width: 1200,height: 700)))
        XCTAssertFalse(EditorAdaptiveLayout.usesWideInspector(CGSize(width: 800,height: 900)))
        XCTAssertFalse(EditorAdaptiveLayout.usesWideInspector(CGSize(width: 1200,height: 400)))
    }

    func testPlainMainFastPathMatchesFullRenderingWithRotationAndLetterbox() throws {
        let clip = EditClip(fileName:"video.mp4",sourceDuration:1,end:1)
        let sourceSize = CGSize(width:12,height:8)
        let bounds = CGRect(x:0,y:0,width:20,height:20)
        let source = CIImage(color:.red).cropped(to:CGRect(x:0,y:0,width:5,height:8))
            .composited(over:CIImage(color:.blue).cropped(to:CGRect(origin:.zero,size:sourceSize)))
        let range = CMTimeRange(start:.zero,duration:CMTime(seconds:1,preferredTimescale:600))
        let context = CIContext()
        func pixels(_ image: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating:0,count:20*20*4)
            bytes.withUnsafeMutableBytes { raw in
                context.render(image,toBitmap:raw.baseAddress!,rowBytes:20*4,bounds:bounds,format:.RGBA8,
                               colorSpace:CGColorSpace(name:CGColorSpace.sRGB))
            }
            return bytes
        }
        for transform in [CGAffineTransform(translationX:4,y:6),
                          CGAffineTransform(a:0,b:1,c:-1,d:0,tx:14,ty:4)] {
            let plane = FramePlane(track:1,transform:transform,clip:clip,start:0,
                sourceURL:URL(fileURLWithPath:"/video.mp4"),sourceRange:range,sourceSize:sourceSize)
            let scene = FrameInstruction(range:range,planes:[plane],artwork:FrameIntervalIndex<FrameArtwork>([]) { _ in (0,0) },duration:1)
            XCTAssertNotNil(scene.plainMain)
            let fast = try FrameRenderPipeline.render(scene:scene,time:0.5,bounds:bounds) { _ in source }
            let full = try FrameRenderPipeline.render(scene:scene,time:0.5,bounds:bounds,canvasOverrides:[clip.id:clip]) { _ in source }
            XCTAssertEqual(pixels(fast),pixels(full))
        }
    }

    func testSequentialBalanceSamplerMatchesReferenceIncludingBackwardSeek() {
        let points = (0..<100).map { AudioBalancePoint(sourceTime:Double($0)*0.37,value:Double($0%19)/9-1) }
        var sampler = AudioBalanceSampler(points:points)
        for time in Array(stride(from:-1.0,through:40,by:0.007)) + [2.0,0.8,12.0,0.0,36.5] {
            XCTAssertEqual(sampler.value(at:time),AudioBalancePoint.value(points,at:time),accuracy:1e-10)
        }
    }

    func testPositionDisplayPreservesLegacyStorageAndReverseSettings() {
        XCTAssertEqual(EditorPositionCoordinates.offset(0.5),0)
        XCTAssertEqual(EditorPositionCoordinates.stored(-1.5),-1)
        XCTAssertEqual(EditorPositionCoordinates.stored(1.5),2)
        for original in [0.0,0.25,0.5,1.0] {
            XCTAssertEqual(EditorPositionCoordinates.stored(EditorPositionCoordinates.offset(original)),original)
        }
        let settings = ReverseVideoSettings(quality:.p4K,frameRate:60)
        XCTAssertEqual(settings.outputSize(for:CGSize(width:2160,height:3840)),CGSize(width:2160,height:3840))
        XCTAssertEqual(settings.outputSize(for:CGSize(width:1280,height:720)),CGSize(width:3840,height:2160))
        XCTAssertEqual(settings.outputFPS(sourceFPS:30),60)
        XCTAssertEqual(ReverseVideoSettings().outputFPS(sourceFPS:59.94),59.94)
        XCTAssertNil(ReverseVideoSettings().outputFPS(sourceFPS:0))
        XCTAssertEqual(settings.retrySuggestion(source:CGSize(width:1280,height:720),sourceFPS:30),ReverseVideoSettings(quality:.p2K,frameRate:50))
        XCTAssertEqual(ReverseVideoSettings().outputSize(for:CGSize(width:1280,height:720)),CGSize(width:1280,height:720))
    }

    func testMainReorderPreviewAndLinkedAudioStayAligned() throws {
        let a = EditClip(fileName:"a.mp4",sourceDuration:2,end:2)
        let b = EditClip(fileName:"b.mp4",sourceDuration:6,end:6)
        var c = EditClip(fileName:"c.mp4",sourceDuration:3,end:3)
        c.originalAudioDetached = true
        let independent = AudioCue(id:c.id,file:"c.m4a",label:"독립",start:8,length:3,kind:"originalDetached")
        var project = EditProject(name:"Drag",clips:[a,b,c],cues:[independent])
        let segments = [TimelineMainSegment(clip:a,start:0),TimelineMainSegment(clip:b,start:2),TimelineMainSegment(clip:c,start:8)]
        let left = try XCTUnwrap(TimelineMainReorderPlan.make(segments:segments,source:1,delta:-5))
        XCTAssertEqual(left.target,0); XCTAssertEqual(left.offset(index:0),6); XCTAssertEqual(left.offset(index:1),-5)
        let right = try XCTUnwrap(TimelineMainReorderPlan.make(segments:segments,source:0,delta:10))
        XCTAssertEqual(right.target,2); XCTAssertEqual(right.offset(index:1),-2); XCTAssertEqual(right.offset(index:2),-2)
        let moved = project.clips.remove(at:0)
        project.clips.insert(moved,at:right.target)
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.id),[b.id,a.id])
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.start),[0,9])
        XCTAssertEqual(project.cues,[independent])
        XCTAssertEqual(project.duration,11)
    }

    func testEdgeScrollUsesViewportSpeedAcrossZoomLevels() {
        let near = TimelineWorkspaceMath.edgeScrollSeconds(direction:0.25,pps:60,elapsed:0.016)
        let far = TimelineWorkspaceMath.edgeScrollSeconds(direction:1,pps:60,elapsed:0.016)
        XCTAssertGreaterThan(far,near)
        XCTAssertEqual(far*60,TimelineWorkspaceMath.edgeScrollSeconds(direction:1,pps:240,elapsed:0.016)*240,accuracy:0.00001)
        XCTAssertEqual(-far,TimelineWorkspaceMath.edgeScrollSeconds(direction:-1,pps:60,elapsed:0.016),accuracy:0.00001)
        XCTAssertEqual(TimelineWorkspaceMath.edgeScrollSeconds(direction:0,pps:60,elapsed:0.016),0)
    }

    func testExportBenchmarkRecordsSampledPeakAndThermalState() {
        var measurement = ExportBenchmark()
        measurement.observe(memory:1024,thermalState:0)
        measurement.observe(memory:2048,thermalState:2)
        measurement.observe(memory:nil,thermalState:1)
        measurement.observe(memory:512,thermalState:0)
        XCTAssertEqual(measurement.peakSampledMemory,2048)
        XCTAssertEqual(measurement.highestThermalState,2)
    }

    func testExportResultSeparatesUserInformationFromDiagnostics() {
        var measurement = ExportBenchmark()
        measurement.width = 1920
        measurement.height = 1080
        measurement.actualFPS = 60
        measurement.duration = 120
        measurement.bytes = 10_000_000
        measurement.videoFormat = "H.264 · SDR"
        measurement.videoBitrateMbps = 2.5
        measurement.targetVideoBitrateMbps = 3
        measurement.encodingSeconds = 10
        measurement.observe(memory: 1_000_000, thermalState: 1)
        let result = measurement.resultSummary
        XCTAssertTrue(result.contains("1920"))
        XCTAssertTrue(result.contains("1080"))
        XCTAssertTrue(result.contains(measurement.videoFormat))
        XCTAssertFalse(result.contains(measurement.diagnosticsSummary))
        XCTAssertTrue(measurement.diagnosticsSummary.contains(measurement.memoryLabel))
        XCTAssertEqual(measurement.summary, result + "\n" + measurement.diagnosticsSummary)
        let priorResult = measurement.resultSummary
        measurement.observe(memory: 50_000_000, thermalState: 3)
        measurement.encodingSeconds = 40
        XCTAssertEqual(measurement.resultSummary, priorResult)
    }

    private struct Span: Equatable {
        let id: Int
        let start: Double
        let end: Double
    }

    func testTenThousandIntervalsMatchReferenceAndPreserveLayerOrder() {
        // Deliberately unsorted and densely overlapping, including a long-lived layer.
        let spans = [Span(id:-1,start:0,end:7200)] + (0..<10_000).map { i in
            let start = Double((i*719)%7200)
            return Span(id:i,start:start,end:start+Double(1+i%50))
        }
        let index = FrameIntervalIndex(spans) { ($0.start,$0.end) }
        for time in stride(from:0.0,to:7205,by:17.0) {
            XCTAssertEqual(index.at(time),spans.filter { $0.start <= time && time < $0.end })
            XCTAssertEqual(index.overlapping(from:time,to:time+19),spans.filter { $0.start < time+19 && $0.end > time })
        }
        XCTAssertEqual(index.at(.nan),[])
        XCTAssertEqual(index.overlapping(from:2,to:2),[])
    }

    func testHalfOpenBoundaryAndInvalidRanges() {
        let spans = [Span(id:0,start:1,end:2),Span(id:1,start:2,end:3),Span(id:2,start:2,end:2),Span(id:3,start:.nan,end:3),
                     Span(id:4,start:0,end:3)]
        let index = FrameIntervalIndex(spans) { ($0.start,$0.end) }
        XCTAssertEqual(index.at(2).map(\.id),[1,4])
        XCTAssertEqual(index.at(3),[])
    }

    func testSequentialTenThousandClipsReuseSinglePhysicalTrack() {
        var slots = CompositionTrackSlots()
        for i in 0..<10_000 {
            XCTAssertEqual(slots.reserve(start:CMTime(value:Int64(i),timescale:1),end:CMTime(value:Int64(i+1),timescale:1)),0)
        }
        XCTAssertEqual(slots.ends.count,1)
    }

    func testFiftySimultaneousTracksNeverShareAndThenReuse() {
        var slots = CompositionTrackSlots()
        for time in stride(from:0,to:100,by:10) {
            let group = (0..<50).map { _ in
                slots.reserve(start:CMTime(value:Int64(time),timescale:1),end:CMTime(value:Int64(time+10),timescale:1))
            }
            XCTAssertEqual(Set(group).count,50)
        }
        XCTAssertEqual(slots.ends.count,50)
    }

    func testLongAnimationTimingLoopAndBoundaries() {
        let delays = Array(repeating:0.125,count:4000)
        let timing = FrameAnimationTiming(delays:delays)
        XCTAssertEqual(timing.index(at:0),0)
        XCTAssertEqual(timing.index(at:0.125),1)
        XCTAssertEqual(timing.index(at:499.875),3999)
        XCTAssertEqual(timing.index(at:500),0)
        XCTAssertEqual(timing.index(at:3600.125),801)
        XCTAssertNil(FrameAnimationTiming(delays:[]).index(at:0))
    }

    func testWaveformBlockPeaksMatchEveryReferenceRange() {
        let peaks = (0..<32_768).map { Float(($0*319)%1000)/1000 }
        let waveform = AudioWaveform(start:3600,duration:32768,peaks:peaks)
        for start in stride(from:0,to:32_768,by:97) {
            for length in [1,13,128,129,255,4096] {
                let end = min(peaks.count,start+length)
                XCTAssertEqual(waveform.peak(from:3600+Double(start),to:3600+Double(end)),peaks[start..<end].max() ?? 0)
            }
        }
        XCTAssertEqual(waveform.peak(from:0,to:12),0)
    }

    func testViewportWindowsCoverRequestedRangesWithoutLeavingClip() {
        let cells = TimelineThumbnailGrid.visible(start:3499,end:3515,width:1600,viewportStart:200,viewportWidth:900)
        XCTAssertGreaterThanOrEqual(cells.first!.start,3499)
        XCTAssertLessThanOrEqual(cells.last!.end,3515)
        XCTAssertLessThanOrEqual(cells.first!.start,3501)
        XCTAssertGreaterThanOrEqual(cells.last!.end,3510)
        let wave = TimelineWaveformWindow.visible(start:7199,length:30)
        XCTAssertNotNil(wave)
        XCTAssertLessThanOrEqual(wave!.start,7199)
        XCTAssertGreaterThanOrEqual(wave!.end,7229)
        XCTAssertNil(TimelineWaveformWindow.visible(start:0,length:7200))
    }

    func testThumbnailDensityAndStableScrollIdentity() {
        for pps in [5.0, 30, 120, 600] {
            let width = pps * 7200
            let a = TimelineThumbnailGrid.visible(start: 10, end: 7210, width: width,
                viewportStart: width / 2, viewportWidth: 400)
            let b = TimelineThumbnailGrid.visible(start: 10, end: 7210, width: width,
                viewportStart: width / 2 + 30, viewportWidth: 400)
            XCTAssertGreaterThan(a.count, 3)
            XCTAssertLessThan(a.count, 16)
            XCTAssertFalse(Set(a).intersection(Set(b)).isEmpty)
            for (first, second) in zip(a, a.dropFirst()) {
                XCTAssertEqual(first.end, second.start)
                XCTAssertTrue((70...142).contains((first.end-first.start)*pps))
            }
        }
        XCTAssertTrue(TimelineThumbnailGrid.visible(start:0,end:10,width:600,viewportStart:-500,viewportWidth:300).isEmpty)
        XCTAssertEqual(TimelineThumbnailGrid.visible(start:0,end:0.01,width:4,viewportStart:-2,viewportWidth:100).count,1)
    }

    func testThumbnailDensityAdaptsToResolutionFrameRateDurationBytesAndPressure() {
        let base = TimelineThumbnailPolicy.source(width: 1920, height: 1080, fps: 30, duration: 120, bytes: 100_000_000)
        let fourK = TimelineThumbnailPolicy.source(width: 2160, height: 3840, fps: 30, duration: 120, bytes: 100_000_000)
        let fourK60 = TimelineThumbnailPolicy.source(width: 3840, height: 2160, fps: 60, duration: 120, bytes: 100_000_000)
        let large = TimelineThumbnailPolicy.source(width: 1280, height: 720, fps: 30, duration: 120, bytes: 4 * 1024 * 1024 * 1024)
        let long = TimelineThumbnailPolicy.source(width: 1920, height: 1080, fps: 30, duration: 3600, bytes: 100_000_000)
        let highFPS = TimelineThumbnailPolicy.source(width: 1920, height: 1080, fps: 60, duration: 120, bytes: 100_000_000)
        XCTAssertEqual(base.spacing, 100); XCTAssertEqual(fourK.spacing, 125)
        XCTAssertEqual(fourK60.spacing, 150); XCTAssertEqual(large.spacing, 150)
        XCTAssertEqual(long.spacing, 150); XCTAssertEqual(highFPS.spacing, 125)
        XCTAssertEqual(base.adjusted(limited: true).spacing, 150)
        XCTAssertEqual(fourK60.adjusted(limited: true).spacing, 180)
        XCTAssertEqual(TimelineThumbnailPolicy.source(width: 0, height: 0, fps: 0, duration: 0, bytes: 0), .unknown)
        for pps in [5.0, 30, 120, 600] {
            let width = pps * 900
            let normal = TimelineThumbnailGrid.visible(start: 0, end: 900, width: width,
                viewportStart: width / 2, viewportWidth: 1200, policy: base)
            let heavy = TimelineThumbnailGrid.visible(start: 0, end: 900, width: width,
                viewportStart: width / 2, viewportWidth: 1200, policy: fourK60)
            XCTAssertLessThan(heavy.count, normal.count)
            XCTAssertGreaterThanOrEqual(heavy.first!.start, 0)
            XCTAssertLessThanOrEqual(heavy.last!.end, 900)
            XCTAssertGreaterThan(heavy.first!.end - heavy.first!.start, normal.first!.end - normal.first!.start)
        }
    }

    func testThumbnailDiskCacheReopensEvictsAndRecoversCorruption() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let first = TimelineThumbnailDiskCache(directory: folder, byteLimit: 1024 * 1024, countLimit: 1)
        await first.store(image, key: "source-a|1|0")
        let reopened = TimelineThumbnailDiskCache(directory: folder, byteLimit: 1024 * 1024, countLimit: 1)
        let cached = await reopened.read("source-a|1|0")
        XCTAssertEqual(cached?.width, 16)
        let changedSource = await reopened.read("source-a|2|0")
        XCTAssertNil(changedSource)
        await reopened.store(image, key: "source-b|1|0")
        let evicted = await reopened.read("source-a|1|0")
        XCTAssertNil(evicted)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data([0, 1, 2]).write(to: file)
        let corrupt = await reopened.read("source-b|1|0")
        XCTAssertNil(corrupt)
        await reopened.store(image, key: "source-b|1|0")
        let recovered = await reopened.read("source-b|1|0")
        XCTAssertEqual(recovered?.width, 16)
    }

    func testThumbnailWorkPolicyPacesWithoutBlockingAndPreservesTimeRange() {
        let idle = TimelineThumbnailWorkPolicy(busy: false, limited: false)
        let busy = TimelineThumbnailWorkPolicy(busy: true, limited: false)
        let limited = TimelineThumbnailWorkPolicy(busy: true, limited: true)
        XCTAssertEqual(idle.headerDelay, 0)
        XCTAssertGreaterThan(busy.minimumRest, idle.minimumRest)
        XCTAssertGreaterThan(limited.minimumRest, busy.minimumRest)
        XCTAssertLessThan(limited.frameDelay, 180)
        XCTAssertEqual(TimelineThumbnailWorkPolicy.retryDelays, [250, 750, 1500])
        let cached = TimelineThumbnailGrid.Cell(index: 0, start: 2, end: 4)
        // 허용 오차 0.5초까지 포함한 [2.5, 3.5]가 새 셀에 포함되어야 합니다.
        XCTAssertTrue(TimelineThumbnailGrid.Cell(index: 1, start: 2.5, end: 3.5).containsRepresentative(of: cached))
        XCTAssertFalse(TimelineThumbnailGrid.Cell(index: 2, start: 3, end: 4).containsRepresentative(of: cached))
        XCTAssertFalse(TimelineThumbnailGrid.Cell(index: 3, start: 4, end: 6).containsRepresentative(of: cached))
    }

    @MainActor
    func testBusyTimelineThumbnailCacheFillsAndReusesValidRepresentative() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); TimelineThumbnailCache.clearMemory() }
        let fixture = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 18)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
        }
        let file = folder.appendingPathComponent("thumbnail-fixture.mp4")
        _ = try await StillImageMovieWriter.write(frame: try XCTUnwrap(fixture.cgImage), to: file, duration: 1)
        TimelineThumbnailCache.clearMemory()
        XCTAssertNil(TimelineThumbnailCache.cachedSource(file))
        let work = TimelineThumbnailWorkPolicy(busy: true, limited: true)
        let cells = (0..<4).map { TimelineThumbnailGrid.Cell(index: $0, start: Double($0) * 0.25, end: Double($0 + 1) * 0.25) }
        for cell in cells {
            let generated = await TimelineThumbnailCache.thumbnail(url: file, cell: cell, still: false, work: work)
            XCTAssertNotNil(generated)
            XCTAssertNotNil(TimelineThumbnailCache.cached(url: file, cell: cell, still: false))
        }
        let wider = TimelineThumbnailGrid.Cell(index: 0, start: 0, end: 0.5)
        XCTAssertNil(TimelineThumbnailCache.cached(url: file, cell: wider, still: false))
        XCTAssertNotNil(TimelineThumbnailCache.cachedRepresentative(url: file, cell: wider))
        let unrelated = TimelineThumbnailGrid.Cell(index: 9, start: 1.5, end: 2)
        XCTAssertNil(TimelineThumbnailCache.cachedRepresentative(url: file, cell: unrelated))
        let overlap = TimelineThumbnailCache.cachedOverlapping(url: file, start: 0, end: 1,
            visibleStart: 0.1, visibleEnd: 0.9, excluding: [cells[1].id])
        XCTAssertEqual(Set(overlap.map(\.id)), Set([cells[0].id, cells[2].id, cells[3].id]))
        XCTAssertTrue(TimelineThumbnailCache.cachedOverlapping(url: file, start: 2, end: 3,
            visibleStart: 2, visibleEnd: 3, excluding: []).isEmpty)
        XCTAssertNil(TimelineThumbnailCache.cachedSource(file), "실제 프레임 생성은 메타데이터 캐시에 의존하지 않습니다.")
    }

    // 캐시 생성 성공만으로는 실제 SwiftUI 표시 회귀를 잡을 수 없으므로
    // 실제 영상의 픽셀이 여러 셀에 나타나는지 앱 호스트에서 검사합니다.
    @MainActor
    func testClipThumbnailStripRendersRealVideoPixels() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { TimelineThumbnailCache.clearMemory(); try? FileManager.default.removeItem(at: folder) }
        let fixture = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        let file = folder.appendingPathComponent("thumbnail-display.mp4")
        let duration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(fixture.cgImage), to: file, duration: 3)
        TimelineThumbnailCache.clearMemory()
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
        let previousWindow = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(ZStack {
            Color.black
            ClipThumbnailStrip(url: file, start: 0, end: duration, viewportStart: 0,
                               fullClipWidth: 240, densityViewportWidth: 240)
                .frame(width: 240, height: 48)
                .environment(\.timelineThumbnailBusy, true)
        }.ignoresSafeArea()))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.rootView = AnyView(Color.clear)
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKeyAndVisible()
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var allBlue = false
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            host.view.layoutIfNeeded()
            let bounds = host.view.bounds
            guard bounds.width >= 240, bounds.height >= 48 else { continue }
            let screenshot = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
                _ = host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            guard let cgImage = screenshot.cgImage else { continue }
            allBlue = stride(from: -116.0, through: 116.0, by: 1.0).allSatisfy { offset in
                let rect = CGRect(x: floor(bounds.midX + offset), y: floor(bounds.midY), width: 1, height: 1)
                guard let sample = cgImage.cropping(to: rect) else { return false }
                var rgba = [UInt8](repeating: 0, count: 4)
                return rgba.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
                    guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                      CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                    context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    return bytes[2] > 140 && bytes[0] < 90 && bytes[1] < 90
                }
            }
            if allBlue { break }
        }
        XCTAssertTrue(allBlue, "타임라인의 왼쪽·중앙·오른쪽에 실제 영상 픽셀이 표시되어야 합니다.")
    }

    func testTimelineMediaContinuityGeometryAndWaveformCoverage() throws {
        // 177분 원본을 확대/축소해도 동일 경계의 물리 픽셀은 같은 값입니다.
        for scale in [1.0, 2.0, 3.0] {
            for width in [320.0, 4000.0, 1_000_000.0] {
                let viewportStart = width * 0.25
                let cells = TimelineThumbnailGrid.visible(start: 5, end: 10625, width: width,
                    viewportStart: viewportStart, viewportWidth: 320, prefetchCells: 2)
                let spans = cells.map { TimelineThumbnailGrid.pixelSpan(cell: $0, start: 5, duration: 10620,
                    width: width, viewportStart: viewportStart, scale: scale) }
                for (a,b) in zip(spans, spans.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound, accuracy: 0.000001) }
                XCTAssertFalse(cells.isEmpty)
                XCTAssertLessThanOrEqual(cells.count, 40)
            }
        }
        let before = TimelineWaveformWindow.tiles(start: 12, length: 10)
        let after = TimelineWaveformWindow.tiles(start: 18, length: 10)
        XCTAssertEqual(before.count, 2)
        XCTAssertEqual(after, [before[1]])
        let long = TimelineWaveformWindow.tiles(start: 8200, length: 2000)
        XCTAssertLessThanOrEqual(long.count, 4)
        XCTAssertTrue(long.first!.start <= 8200 && long.last!.end >= 10200)

        var coverage = TimelineWaveformCoverage()
        coverage.insert(AudioWaveform(start: 0, duration: 30, peaks: [0.8, 0.6, 0.4]), visible: 0..<30)
        coverage.insert(AudioWaveform(start: 10, duration: 5, peaks: [0.1, 0, 0.3, 0.2, 0.1]), visible: 8..<20)
        XCTAssertEqual(coverage.peak(from: 11, to: 12), 0) // 실제 무음
        XCTAssertEqual(coverage.peak(from: 10, to: 11), 0.1)
        XCTAssertEqual(coverage.peak(from: 14, to: 16), 0.6) // 정밀 부분 + 넓은 범위
        XCTAssertEqual(coverage.peak(from: 18, to: 19), 0.6)
        XCTAssertNil(coverage.peak(from: 30, to: 32)) // 미분석
        coverage.insert(AudioWaveform(start: 10, duration: 2, peaks: [1, 1]), visible: 8..<20)
        XCTAssertEqual(coverage.peak(from: 10, to: 11), 0.1) // 재시도 prefix로 기존 데이터 손실 금지
        for i in 0..<20 {
            coverage.insert(AudioWaveform(start: Double(i)*15, duration: 15, peaks: [0.2]), visible: 150..<180)
            XCTAssertLessThanOrEqual(coverage.waves.count, TimelineWaveformCoverage.limit)
        }
        let wide = TimelineWaveformBars(start: 10, length: 120, width: 1800, spacing: 2)
        XCTAssertGreaterThan(wide.count, 640)
        let a = TimelineWaveformBars(start: 10, length: 10, width: 500, spacing: 2)
        let b = TimelineWaveformBars(start: 10.013, length: 10, width: 500, spacing: 2)
        XCTAssertEqual(a.step, b.step, accuracy: 0.0000001)
        XCTAssertEqual(a.first, b.first, accuracy: 0.0000001)
    }

    func testTimelinePCMFullPeakMatchesScalarReference() {
        for channels in [1, 2, 4] {
            let frames = 127
            var pcm = (0..<frames*channels).map { Int16(truncatingIfNeeded: $0*709+13) }
            pcm[channels+channels-1] = Int16.min // 기존 4프레임 간격에서 누락되던 피크
            for first in [-2.5, -0.01, 0.0, 0.3, 3.0] {
                for step in [0.0005, 0.1, 0.5, 1.0, 2.7] {
                    var expected = [Float](repeating: 0, count: 32)
                    for frame in 0..<frames {
                        let position = first+Double(frame)*step
                        guard position >= 0, position < Double(expected.count) else { continue }
                        for channel in 0..<channels {
                            expected[Int(position)] = max(expected[Int(position)], Float(abs(Int(pcm[frame*channels+channel])))/32768)
                        }
                    }
                    var accelerated = [Float](repeating: 0, count: expected.count)
                    pcm.withUnsafeBufferPointer { raw in
                        AudioWaveform.accumulateTimelinePCM(UnsafeRawPointer(raw.baseAddress!), frames: frames, channels: channels,
                            firstBin: first, binStep: step, peaks: &accelerated)
                    }
                    XCTAssertEqual(accelerated, expected)
                    let raw = UnsafeMutableRawPointer.allocate(byteCount: pcm.count*2+1, alignment: 16)
                    defer { raw.deallocate() }
                    pcm.withUnsafeBufferPointer {
                        raw.advanced(by: 1).copyMemory(from: UnsafeRawPointer($0.baseAddress!), byteCount: $0.count*2)
                    }
                    var unaligned = [Float](repeating: 0, count: expected.count)
                    AudioWaveform.accumulateTimelinePCM(UnsafeRawPointer(raw.advanced(by: 1)), frames: frames,
                        channels: channels, firstBin: first, binStep: step, peaks: &unaligned)
                    XCTAssertEqual(unaligned, expected)
                }
            }
        }
    }

    @MainActor
    func testTimelineWaveformTileCacheRetainsAdjacentCoverage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("wave.wav")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 8000, channels: 1, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000))
        buffer.frameLength = 8000
        let samples = try XCTUnwrap(buffer.int16ChannelData?[0])
        for n in 0..<8000 { samples[n] = n % 8 == 1 ? 16384 : 0 }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            for _ in 0..<30 { try file.write(from: buffer) }
        }
        let tiles = TimelineWaveformWindow.tiles(start: 10, length: 10)
        XCTAssertEqual(tiles.count, 2)
        for window in tiles {
            let value = await TimelineWaveformCache.waveform(for: url, window: window)
            let wave = try XCTUnwrap(value)
            XCTAssertTrue(wave.peaks.allSatisfy { $0 == 0.5 })
            XCTAssertNotNil(TimelineWaveformCache.cached(for: url, window: window))
        }
        let source = TimelineWaveformCache.sourceKey(url)
        var coverage = TimelineWaveformCoverage()
        for wave in TimelineWaveformCache.cachedCoverage(source: source, start: 14, end: 20) {
            coverage.insert(wave, visible: 14..<20)
        }
        XCTAssertEqual(coverage.peak(from: 14.9, to: 15.1), 0.5)
        XCTAssertNil(coverage.peak(from: 31, to: 32))
        // OFF는 표시용 캐시만 해제하며 같은 원본의 타일은 ON에서 다시 사용됩니다.
        TimelineWaveformCache.cancelDisplayWork()
        XCTAssertTrue(TimelineWaveformCache.cachedCoverage(source: source, start: 14, end: 20).isEmpty)
        for window in tiles { XCTAssertNil(TimelineWaveformCache.cached(for: url, window: window)) }
        XCTAssertFalse(TimelineWaveformDisplay.defaultEnabled)

        let key = TimelineWaveformDisplay.preferenceKey
        let previousValue = UserDefaults.standard.object(forKey: key)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true; window.rootViewController = nil
            previousWindow?.makeKeyAndVisible()
            UserDefaults.standard.set(previousValue, forKey: key)
            TimelineWaveformCache.cancelDisplayWork()
        }
        UserDefaults.standard.set(false, forKey: key)
        let host = UIHostingController(rootView: AudioWaveformView(url: url, sourceStart: 10, sourceLength: 10)
            .frame(width: 300, height: 50))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        XCTAssertTrue(host.view.window === window)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(TimelineWaveformCache.cachedCoverage(source: source, start: 14, end: 20).isEmpty)

        UserDefaults.standard.set(true, forKey: key)
        for _ in 0..<60 {
            host.view.layoutIfNeeded()
            if tiles.allSatisfy({ TimelineWaveformCache.cached(for: url, window: $0) != nil }) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(tiles.allSatisfy { TimelineWaveformCache.cached(for: url, window: $0) != nil })
        UserDefaults.standard.set(false, forKey: key)
        TimelineWaveformCache.cancelDisplayWork()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(TimelineWaveformCache.cachedCoverage(source: source, start: 14, end: 20).isEmpty)
        // 표시 OFF와 무관하게 실제 PCM 분석을 호출할 수 있습니다.
        let analysis = try await AudioWaveform.read(url: url, sourceRange: 10..<11)
        XCTAssertFalse(analysis.peaks.isEmpty)
    }

    func testKeyframeSnapHysteresisAndToggle() {
        var snap = TimelineKeyframeSnap(keys: [3, 1, 3, .nan])
        XCTAssertEqual(snap.resolve(1.07,pixelsPerSecond:100,enabled:true),1)
        XCTAssertEqual(snap.resolve(1.14,pixelsPerSecond:100,enabled:true),1)
        XCTAssertEqual(snap.resolve(1.17,pixelsPerSecond:100,enabled:true),1.17)
        XCTAssertEqual(snap.resolve(2.95,pixelsPerSecond:100,enabled:true),3)
        XCTAssertEqual(snap.resolve(2.95,pixelsPerSecond:100,enabled:false),2.95)
        XCTAssertNil(snap.latched)
        XCTAssertEqual(snap.resolve(1.02,pixelsPerSecond:600,enabled:true),1.02)
    }

    func testKeyframeSnapFastDragDoesNotLatchEvenOnRelease() {
        var snap = TimelineKeyframeSnap(keys: [1, 2])
        XCTAssertEqual(snap.resolve(0.95,pixelsPerSecond:100,enabled:true,velocity:100),1)
        XCTAssertEqual(snap.resolve(1.01,pixelsPerSecond:100,enabled:true,velocity:700),1.01)
        XCTAssertNil(snap.latched)
        XCTAssertEqual(snap.resolve(1.98,pixelsPerSecond:100,enabled:true,velocity:450),1.98)
        XCTAssertEqual(snap.resolve(1.99,pixelsPerSecond:100,enabled:true,velocity:0,isEnding:true),1.99)
        // A genuine slow movement can re-enable snapping before release.
        XCTAssertEqual(snap.resolve(1.98,pixelsPerSecond:100,enabled:true,velocity:300),2)
        XCTAssertEqual(snap.resolve(1.98,pixelsPerSecond:100,enabled:true,velocity:0,isEnding:true),2)
    }

    func testKeyframeSnapSampledVelocityAndTap() {
        var snap = TimelineKeyframeSnap(keys: [1, 2])
        XCTAssertEqual(snap.resolve(0.95,pixelsPerSecond:100,enabled:true,sampleTime:1),0.95)
        XCTAssertEqual(snap.resolve(1.95,pixelsPerSecond:100,enabled:true,sampleTime:1.1),1.95)
        XCTAssertEqual(snap.resolve(1.95,pixelsPerSecond:100,enabled:true,sampleTime:1.2,isEnding:true),1.95)
        var tap = TimelineKeyframeSnap(keys: [2])
        XCTAssertEqual(tap.resolve(1.95,pixelsPerSecond:100,enabled:true,sampleTime:2,isEnding:true),2)
        var slow = TimelineKeyframeSnap(keys: [1])
        _ = slow.resolve(0.9,pixelsPerSecond:100,enabled:true,sampleTime:2)
        XCTAssertEqual(slow.resolve(0.95,pixelsPerSecond:100,enabled:true,sampleTime:2.1),1)
    }

    func testKeyframeSnapPreferenceFallbackAndDenseKeys() {
        var snap = TimelineKeyframeSnap(keys: [1, 2, 3, 3.09], preferredKeys: [1.03])
        XCTAssertEqual(snap.resolve(1.01,pixelsPerSecond:100,enabled:true),1.03)
        XCTAssertEqual(snap.resolve(1.05,pixelsPerSecond:100,enabled:true),1.03)
        XCTAssertEqual(snap.resolve(1.98,pixelsPerSecond:100,enabled:true),2)
        XCTAssertEqual(snap.resolve(3.01,pixelsPerSecond:100,enabled:true),3)
        XCTAssertEqual(snap.resolve(3.08,pixelsPerSecond:100,enabled:true),3.09)
        XCTAssertEqual(snap.resolve(3.01,pixelsPerSecond:100,enabled:true),3)
        XCTAssertEqual(snap.resolve(3.2,pixelsPerSecond:100,enabled:false),3.2)
    }

    func testKeyframeSnapRetainsLegacyPhoneStrengthAndWeakerOtherTracks() {
        // 기존 선택 키 8/16pt는 유지하고, 이전 버전에 없던 다른 행의 자석만 약화합니다.
        var snap = TimelineKeyframeSnap(keys: [2, 3], preferredKeys: [1])
        XCTAssertEqual(snap.resolve(0.925,pixelsPerSecond:100,enabled:true),1)
        XCTAssertEqual(snap.resolve(1.155,pixelsPerSecond:100,enabled:true),1)
        XCTAssertEqual(snap.resolve(1.165,pixelsPerSecond:100,enabled:true),1.165)
        XCTAssertEqual(snap.resolve(1.945,pixelsPerSecond:100,enabled:true),1.945)
        XCTAssertEqual(snap.resolve(1.965,pixelsPerSecond:100,enabled:true),2)
        XCTAssertEqual(snap.resolve(2.055,pixelsPerSecond:100,enabled:true),2)
        XCTAssertEqual(snap.resolve(2.065,pixelsPerSecond:100,enabled:true),2.065)
        // 비선택 키가 더 가까워도 선택 키의 기존 8pt 범위는 그대로입니다.
        var preference = TimelineKeyframeSnap(keys: [1.06], preferredKeys: [1])
        XCTAssertEqual(preference.resolve(1.07,pixelsPerSecond:100,enabled:true),1)
    }

    func testWideTimelineSnapUsesMeasuredMotionRatherThanTransientNativeVelocity() {
        var snap = TimelineKeyframeSnap(keys: [2], preferredKeys: [], wideViewport: true)
        XCTAssertEqual(snap.resolve(1.88,pixelsPerSecond:100,enabled:true,velocity:900,
                                    sampleTime:1,samplePosition:0),1.88)
        // 넓은 iPad 타임라인에서 실제 느린 5pt 이동은 네이티브 추정치가 튀어도 붙습니다.
        XCTAssertEqual(snap.resolve(1.93,pixelsPerSecond:100,enabled:true,velocity:900,
                                    sampleTime:1.1,samplePosition:5),2)
        XCTAssertEqual(snap.resolve(2.09,pixelsPerSecond:100,enabled:true,velocity:0,
                                    sampleTime:1.2,samplePosition:21),2)
        XCTAssertEqual(snap.resolve(2.105,pixelsPerSecond:100,enabled:true,velocity:0,
                                    sampleTime:1.3,samplePosition:22.5),2.105)
    }

    func testMeasuredFastDragNeverReattachesOnRelease() {
        var snap = TimelineKeyframeSnap(keys: [1], correctSparseSamples: true)
        _ = snap.resolve(0.8,pixelsPerSecond:100,enabled:true,velocity:0,sampleTime:1,samplePosition:0)
        XCTAssertEqual(snap.resolve(0.97,pixelsPerSecond:100,enabled:true,velocity:0,
                                    sampleTime:1.01,samplePosition:17),0.97)
        XCTAssertNil(snap.latched)
        XCTAssertEqual(snap.resolve(0.98,pixelsPerSecond:100,enabled:true,velocity:0,
                                    sampleTime:1.1,samplePosition:18,isEnding:true),0.98)
        XCTAssertNil(snap.latched)
    }

    func testSparseSlowSamplesRecoverMissedKeyOnlyOnLargeDevice() {
        // 선택 키를 한 번 건너뛰어 두 표본 모두 8pt 바깥에 있을 때의 재현.
        for calibrated in [false, true] {
            var snap = TimelineKeyframeSnap(keys: [1], correctSparseSamples: calibrated)
            _ = snap.resolve(0.8,pixelsPerSecond:100,enabled:true,sampleTime:1,samplePosition:0)
            _ = snap.resolve(0.9,pixelsPerSecond:100,enabled:true,sampleTime:1.05,samplePosition:10)
            XCTAssertEqual(snap.resolve(1.1,pixelsPerSecond:100,enabled:true,sampleTime:1.15,
                                        samplePosition:30),calibrated ? 1 : 1.1)
        }
        var fast = TimelineKeyframeSnap(keys: [1], correctSparseSamples: true)
        _ = fast.resolve(0.8,pixelsPerSecond:100,enabled:true,sampleTime:1,samplePosition:0)
        _ = fast.resolve(0.9,pixelsPerSecond:100,enabled:true,sampleTime:1.05,samplePosition:10)
        XCTAssertEqual(fast.resolve(1.1,pixelsPerSecond:100,enabled:true,sampleTime:1.06,
                                    samplePosition:30),1.1)
        XCTAssertEqual(fast.resolve(1.1,pixelsPerSecond:100,enabled:true,sampleTime:1.2,
                                    samplePosition:30,isEnding:true),1.1)
    }

    func testSnapSpeedIndependentOfZoomOrEventDensity() {
        for pps in [60.0, 240.0, 960.0] {
            for interval in [1.0/60, 1.0/120] {
                var snap = TimelineKeyframeSnap(keys: [2])
                let step = 150 * interval
                let from = 2 - (6 + step) / pps
                _ = snap.resolve(from,pixelsPerSecond:pps,enabled:true,sampleTime:1,samplePosition:0)
                XCTAssertEqual(snap.resolve(2-6/pps,pixelsPerSecond:pps,enabled:true,
                    sampleTime:1+interval,samplePosition:step),2)
            }
        }
    }

    func testEditorSnapDefaultEnabledAndMobileViewportParity() {
        XCTAssertTrue(TimelineKeyframeSnap.defaultEnabled)
        XCTAssertEqual(TimelineKeyframeSnap.preferenceKey,"editor.timeline.keyframeSnap")
        for width in [320.0,680.0,1200.0] {
            var snap = TimelineKeyframeSnap.editor(keys:[2],preferredKeys:[1],
                viewportWidth:width,desktopInput:false)
            XCTAssertEqual(snap.resolve(0.91,pixelsPerSecond:100,enabled:true),0.91)
            XCTAssertEqual(snap.resolve(0.925,pixelsPerSecond:100,enabled:true),1)
            XCTAssertEqual(snap.resolve(1.155,pixelsPerSecond:100,enabled:true),1)
            XCTAssertEqual(snap.resolve(1.165,pixelsPerSecond:100,enabled:true),1.165)
            XCTAssertEqual(snap.resolve(1.945,pixelsPerSecond:100,enabled:true),1.945)
            XCTAssertEqual(snap.resolve(1.965,pixelsPerSecond:100,enabled:true),2)
            XCTAssertEqual(snap.resolve(2.055,pixelsPerSecond:100,enabled:true),2)
            XCTAssertEqual(snap.resolve(2.065,pixelsPerSecond:100,enabled:true),2.065)
            XCTAssertEqual(snap.resolve(0.98,pixelsPerSecond:100,enabled:false),0.98)
            XCTAssertNil(snap.latched)
        }
    }

    func testEditorSnapMobileAndDesktopSparseSamplesStayDistinct() {
        for desktop in [false,true] {
            var snap = TimelineKeyframeSnap.editor(keys:[1],viewportWidth:1200,desktopInput:desktop)
            _ = snap.resolve(0.8,pixelsPerSecond:100,enabled:true,sampleTime:1,samplePosition:0)
            _ = snap.resolve(0.9,pixelsPerSecond:100,enabled:true,sampleTime:1.05,samplePosition:10)
            XCTAssertEqual(snap.resolve(1.1,pixelsPerSecond:100,enabled:true,
                sampleTime:1.15,samplePosition:30),desktop ? 1 : 1.1)
            var detail = TimelineKeyframeSnap.editor(keys:[1],desktopInput:desktop)
            XCTAssertEqual(detail.resolve(0.925,pixelsPerSecond:100,enabled:true,velocity:100),1)
            XCTAssertEqual(detail.resolve(0.98,pixelsPerSecond:100,enabled:true,velocity:700),0.98)
            XCTAssertEqual(detail.resolve(0.98,pixelsPerSecond:100,enabled:true,velocity:0,isEnding:true),0.98)
            XCTAssertNil(detail.latched)
        }
        var desktop = TimelineKeyframeSnap.editor(keys:[2],preferredKeys:[],
            viewportWidth:1200,desktopInput:true)
        XCTAssertEqual(desktop.resolve(1.93,pixelsPerSecond:100,enabled:true),2)
        XCTAssertEqual(desktop.resolve(2.095,pixelsPerSecond:100,enabled:true),2)
        XCTAssertEqual(desktop.resolve(2.11,pixelsPerSecond:100,enabled:true),2.11)
    }

    func testSelectableSnapStrengthChangesDistancesWithoutChangingVelocity() {
        XCTAssertEqual(TimelineKeyframeSnapStrength.defaultValue,.normal)
        XCTAssertEqual(TimelineKeyframeSnapStrength.allCases.map(\.factor),[0.5,1,1.5])
        for strength in TimelineKeyframeSnapStrength.allCases {
            for width in [320.0,1200.0] {
                let factor = strength.factor
                var snap = TimelineKeyframeSnap.editor(keys:[2],preferredKeys:[1],viewportWidth:width,
                    desktopInput:false,strength:strength)
                XCTAssertEqual(snap.resolve(1-(8*factor-0.25)/100,pixelsPerSecond:100,enabled:true),1)
                XCTAssertEqual(snap.resolve(1+(16*factor-0.25)/100,pixelsPerSecond:100,enabled:true),1)
                let released = 1+(16*factor+0.25)/100
                XCTAssertEqual(snap.resolve(released,pixelsPerSecond:100,enabled:true),released)
                XCTAssertEqual(snap.resolve(2-(4*factor-0.25)/100,pixelsPerSecond:100,enabled:true),2)
                let otherReleased = 2+(6*factor+0.25)/100
                XCTAssertEqual(snap.resolve(otherReleased,pixelsPerSecond:100,enabled:true),otherReleased)
                XCTAssertEqual(snap.resolve(0.99,pixelsPerSecond:100,enabled:true,velocity:800),0.99)
                XCTAssertEqual(snap.resolve(0.99,pixelsPerSecond:100,enabled:true,velocity:0,isEnding:true),0.99)
                XCTAssertNil(snap.latched)
                XCTAssertEqual(snap.resolve(1,pixelsPerSecond:100,enabled:false),1)
                XCTAssertNil(snap.latched)
            }
            var detail = TimelineKeyframeSnap.editor(keys:[1],desktopInput:false,strength:strength)
            let outside = 1 - (8*strength.factor+0.25)/100
            XCTAssertEqual(detail.resolve(outside,pixelsPerSecond:100,enabled:true),outside)
            XCTAssertEqual(detail.resolve(0.99,pixelsPerSecond:100,enabled:true),1)
        }
    }

    func testKeyframeMarkerAndSnapShareExactTrimmedSpeedEndpoints() {
        var clip = EditClip(fileName:"test.mov",sourceDuration:5,start:0.1,end:3.1,speed:0.7)
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time:0.1,x:0.5,y:0.5), MotionPoint(time:3.1,x:0.8,y:0.5)]
        clip.mainMotion = tracks
        let start = 5.0
        let draft = VisualMotionDraft(target:.main(clip.id),label:"video",timelineStart:start,duration:clip.duration,
            origin:clip.start,rate:clip.speed,fallback:VisualMotionValue(),tracks:tracks,storageEnd:clip.end)
        let times = TimelineVisualKeyTimes.main(clip,start:start)
        XCTAssertEqual(times,[start,start + clip.duration])
        XCTAssertEqual(draft.times,[clip.start,clip.end])
        XCTAssertEqual(draft.times.map { draft.globalTime($0) },times)
        XCTAssertEqual(draft.storageTime(start + clip.duration),clip.end)
        XCTAssertEqual(TimelineVisualKeyTimes.x(time:start,start:start,pointsPerSecond:60),0)
        for pps in [CGFloat(10), 60, 600] {
            XCTAssertEqual(TimelineVisualKeyTimes.x(time:times[1],start:start,pointsPerSecond:pps),
                CGFloat(clip.duration)*pps,accuracy:0.000001)
            var snap = TimelineKeyframeSnap(keys:times)
            XCTAssertEqual(snap.resolve(times[1]-4/Double(pps),pixelsPerSecond:Double(pps),enabled:true),times[1])
        }
        XCTAssertFalse(draft.hasChanges)
    }

    func testAudioSpanClampsNativeSampleRangeAndPreservesDelay() throws {
        let start = CMTime(value: 1024, timescale: 44100)
        let available = CMTimeRange(start:start,duration:CMTime(value:44100,timescale:44100))
        let span = try XCTUnwrap(AudioCompositionSpan.make(available:available,requestedStart:.zero,
            requestedEnd:nil,destination:.zero,speed:1,limit:CMTime(value:22050,timescale:44100)))
        XCTAssertEqual(span.source.start,start)
        XCTAssertEqual(span.destination,start)
        XCTAssertEqual(span.source.end,CMTime(value:22050,timescale:44100))
        XCTAssertEqual(span.destination + span.outputDuration,CMTime(value:22050,timescale:44100))
        let fast = try XCTUnwrap(AudioCompositionSpan.make(available:available,requestedStart:start,
            requestedEnd:nil,destination:.zero,speed:2,limit:CMTime(value:1,timescale:4)))
        XCTAssertEqual(fast.outputDuration.seconds,0.25,accuracy:0.0001)
        XCTAssertLessThanOrEqual(fast.source.end,available.end)
        XCTAssertNil(AudioCompositionSpan.make(available:available,requestedStart:available.end,
            requestedEnd:nil,destination:.zero,speed:1,limit:CMTime(value:2,timescale:1)))
        XCTAssertNil(AudioCompositionSpan.make(available:available,requestedStart:.zero,
            requestedEnd:nil,destination:.zero,speed:0,limit:CMTime(value:2,timescale:1)))
    }

    func testAudioTrackSlotsRequireCompatibleFormat() {
        var slots = CompositionTrackSlots()
        let one = CMTime(value:1,timescale:1)
        let two = CMTime(value:2,timescale:1)
        XCTAssertEqual(slots.reserve(start:.zero,end:one),0)
        XCTAssertEqual(slots.reserve(start:one,end:two,compatible:{ _ in false }),1)
        XCTAssertEqual(slots.reserve(start:two,end:two+one,compatible:{ $0 == 0 }),0)
    }

    func testAudioTimelineTogglePreservesOtherKeysAtSlowSpeed() {
        let range = AudioEditorRange(start:0,duration:4,sourceStart:0,sourceLength:1)
        var cue = AudioCue(file:"audio.m4a",label:"Audio",start:0)
        cue.setVolumePoint(at:0.5,value:0.6)
        cue.setBalancePoint(at:0.5,value:-0.2)
        cue.toggleTimelineKey(at:2.04,range:range,frameDuration:1.0/30)
        XCTAssertEqual(cue.volumePoints?.count,2)
        cue.toggleTimelineKey(at:2,range:range,frameDuration:1.0/30)
        XCTAssertEqual(cue.volumePoints?.count,1)
        XCTAssertNil(cue.balancePoints)
        XCTAssertEqual(cue.volumePoints!.first!.sourceTime,0.51,accuracy:0.00001)
    }

    @MainActor
    func testAudioCompositionMixedAACPCMAndFadesCanDecode() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"Audio regression",clips:[])
        func writeAudio(_ name: String, rate: Double, compressed: Bool) throws {
            let url = library.projectFile(name,projectID:project.id)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let settings: [String: Any]
            if compressed {
                settings = [AVFormatIDKey:kAudioFormatMPEG4AAC, AVSampleRateKey:rate, AVNumberOfChannelsKey:1]
            } else {
                settings = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)).settings
            }
            let file = try AVAudioFile(forWriting:url,settings:settings)
            let count = AVAudioFrameCount(rate)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:count))
            buffer.frameLength = count
            let samples = try XCTUnwrap(buffer.floatChannelData?[0])
            for frame in 0..<Int(count) { samples[frame] = Float(sin(Double(frame)*0.06)*0.2) }
            try file.write(from:buffer)
        }
        try writeAudio("voice.m4a",rate:44100,compressed:true)
        try writeAudio("music.caf",rate:48000,compressed:false)
        var voice = AudioCue(file:"voice.m4a",label:"내레이션",start:0.25,length:0.6,kind:"voice")
        voice.fadeInDuration = 0.1
        voice.fadeOutDuration = 0.15
        project.cues = [voice]
        var original = AudioCue(file:"music.caf",label:"원본 소리",start:0,length:0.8,kind:"original")
        original.fadeOutDuration = 0.25
        original.setVolumePoint(at:0.3,value:0.6)
        let composition = AVMutableComposition()
        let limit = CMTime(value:1,timescale:1)
        let mix = try await AudioCompositionBuilder.make(project:project,library:library,composition:composition,cursor:limit,
            videoAudio:[AudioCompositionInput(cue:original,destination:.zero,limit:limit)])
        let tracks = composition.tracks(withMediaType:.audio)
        XCTAssertEqual(tracks.count,2)
        XCTAssertEqual(mix.inputParameters.count,2)
        XCTAssertTrue(tracks.allSatisfy { !$0.segments.isEmpty })
        let reader = try AVAssetReader(asset:composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks:tracks,audioSettings:[AVFormatIDKey:kAudioFormatLinearPCM])
        output.audioMix = mix
        XCTAssertTrue(reader.canAdd(output))
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples = 0
        while let buffer = output.copyNextSampleBuffer() { samples += CMSampleBufferGetNumSamples(buffer) }
        XCTAssertGreaterThan(samples,0)
        XCTAssertEqual(reader.status,.completed)
    }

    @MainActor
    func testSilentCompositionDoesNotCreateEmptyAudioTrack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        let composition = AVMutableComposition()
        let project = EditProject(name:"Silent video",clips:[])
        let mix = try await AudioCompositionBuilder.make(project:project,library:library,composition:composition,
            cursor:CMTime(value:1,timescale:1),videoAudio:[])
        XCTAssertTrue(composition.tracks(withMediaType:.audio).isEmpty)
        XCTAssertTrue(mix.inputParameters.isEmpty)
    }

    @MainActor
    func testRasterStoreRoundTrip4KAndReloadAfterMemoryPressure() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false
        let image = UIGraphicsImageRenderer(size:CGSize(width:3840,height:2160),format:format).image { context in
            UIColor.red.withAlphaComponent(0.5).setFill()
            context.fill(CGRect(x:0,y:0,width:1920,height:2160))
        }
        let original = try XCTUnwrap(image.cgImage)
        let store = try FrameRasterStore()
        let raster = try await store.write(original)
        let first = try raster.image()
        XCTAssertEqual(first.width,3840)
        XCTAssertEqual(first.height,2160)
        FrameRasterStore.clearMemory()
        let second = try raster.image()
        XCTAssertEqual(first.width,second.width)
        XCTAssertEqual(first.height,second.height)
        XCTAssertNotEqual(second.alphaInfo,.none)
    }

    func testPanZoomKeepsKeysOutsideAppliedInterval() throws {
        var tracks = VisualMotionTracks()
        let before = MotionPoint(time:1,x:0.2,y:0.3,easing:"linear")
        let after = MotionPoint(time:9,x:0.7,y:0.8,easing:"linear")
        tracks[.position] = [before,MotionPoint(time:5,x:0.5,y:0.5),after]
        tracks.replacePan(start:3,end:7,first:VisualMotionValue(),last:VisualMotionValue(position:CGPoint(x:0.6,y:0.5),scale:2),in:0...10,preservingOutsideKeys:true)
        let result = try XCTUnwrap(tracks[.position])
        XCTAssertTrue(result.contains(before))
        XCTAssertTrue(result.contains(after))
        XCTAssertFalse(result.contains(where: { $0.time == 5 }))
        XCTAssertTrue(result.contains(where: { $0.time == 3 }))
        XCTAssertTrue(result.contains(where: { $0.time == 7 }))
    }

    @MainActor
    func testRasterStoreUsesMemoryBeforeDiskAndSpillsWhenBudgetExceeded() async throws {
        let image = UIGraphicsImageRenderer(size:CGSize(width:32,height:32)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x:0,y:0,width:32,height:32))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let store = try FrameRasterStore(memoryBudget:cg.bytesPerRow*cg.height)
        let first = try await store.write(cg)
        let second = try await store.write(cg)
        XCTAssertFalse(first.isDiskBacked)
        XCTAssertTrue(second.isDiskBacked)
        XCTAssertEqual(try first.image().width,try second.image().width)
    }

    func testLayoutSplitRatioUsesEntireCanvasWithoutOverlap() throws {
        for preset in [VideoLayoutPreset.sideBySide,.stacked] {
            let cells = preset.cells(splitRatio:0.35)
            XCTAssertEqual(cells.count,2)
            if preset == .sideBySide {
                XCTAssertEqual(cells[0].width,0.35,accuracy:0.0001)
                XCTAssertEqual(cells[0].x+cells[0].width/2,cells[1].x-cells[1].width/2,accuracy:0.0001)
                XCTAssertEqual(cells.map(\.width).reduce(0,+),1,accuracy:0.0001)
            } else {
                XCTAssertEqual(cells[0].height,0.35,accuracy:0.0001)
                XCTAssertEqual(cells[0].y+cells[0].height/2,cells[1].y-cells[1].height/2,accuracy:0.0001)
                XCTAssertEqual(cells.map(\.height).reduce(0,+),1,accuracy:0.0001)
            }
        }
    }

    func testStoragePreflightRejectsImpossibleCapacity() throws {
        let directory = FileManager.default.temporaryDirectory
        guard (try? directory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage != nil else {
            throw XCTSkip("Volume capacity not available on this environment")
        }
        XCTAssertThrowsError(try VideoExporter.checkAvailableSpace(directory,minimum:Int64.max))
    }
    @MainActor
    func testAssetExportOperationCompletesNormally() async throws {
        var starts = 0
        var cancellations = 0
        let operation = MainActorAssetExportOperation(begin: { completion in
            starts += 1
            completion()
        }, cancel: { cancellations += 1 })
        try await operation.run()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(cancellations, 0)
    }

    @MainActor
    func testAssetExportOperationAlreadyCancelledDoesNotStart() async {
        var starts = 0
        var cancellations = 0
        let operation = MainActorAssetExportOperation(begin: { completion in
            starts += 1
            completion()
        }, cancel: { cancellations += 1 })
        let task = Task { @MainActor in try await operation.run() }
        // MainActor를 양보하기 전에 취소합니다.
        task.cancel()
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(cancellations, 0)
    }

    @MainActor
    func testAssetExportOperationCancellationReachesRunningExport() async {
        let started = expectation(description: "export started")
        let cancelled = expectation(description: "export cancelled")
        var completion: (@Sendable () -> Void)?
        var cancellations = 0
        let operation = MainActorAssetExportOperation(begin: { callback in
            completion = callback
            started.fulfill()
        }, cancel: {
            cancellations += 1
            let callback = completion
            completion = nil
            callback?()
            cancelled.fulfill()
        })
        let task = Task { @MainActor in try await operation.run() }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        // 회귀로 취소가 전달되지 않아도 테스트가 영구 대기하지 않도록 종료합니다.
        let leftover = completion
        completion = nil
        leftover?()
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(cancellations, 1)
    }

    func testExportActivityTracksSubPercentFileGrowthAndCompositorHeartbeat() {
        var state = ExportActivity(now: 0)
        XCTAssertEqual(state.percent, "0.0%")
        state.observe(progress: 0.00003, bytes: 0, now: 4)
        XCTAssertEqual(state.percent, "0.1% 미만")
        XCTAssertFalse(state.isWaiting(now: 93))
        XCTAssertTrue(state.isWaiting(now: 94))
        state.observe(progress: .nan, bytes: 2048, now: 96)
        XCTAssertFalse(state.isWaiting(now: 100))
        state.observe(progress: 0, bytes: 0, renderedRequests: 10, now: 130)
        XCTAssertFalse(state.isWaiting(now: 219))
        XCTAssertTrue(state.isWaiting(now: 220))
        state.observe(progress: 0.105, bytes: 1024, now: 221)
        XCTAssertEqual(state.percent, "10.5%")
        XCTAssertEqual(state.bytes, 2048)
        state.observe(progress: 1, bytes: 2048, now: 230)
        XCTAssertEqual(state.percent, "100%")
    }

    func testExportStorageBudgetFor177MinutesOf4K60IsFiniteAndScales() throws {
        let size = CGSize(width: 3840, height: 2160), duration = 177.0 * 60
        let sample = ExportSourceSample(size: size, fps: 60, videoBitrate: 40_000_000,
            audioBitrate: 128_000, codec: .h264, color: .sdr, duration: duration, still: false, pip: false)
        let source = ExportSourceAnalysis(projectID: UUID(), firstSize: size, firstRotation: 0,
            sourceFPS: 60, sourceCodec: .h264, sourceColor: .sdr, samples: [sample],
            hasAudio: true, audioReference: 128_000, sourceBytes: nil, sourceCount: 1,
            duration: duration, originalURL: nil, originalTransfer: .none, originalDuration: nil,
            originalFileBytes: nil, incompleteBitrate: false)
        let high = try ExportPlan.make(analysis: source, canvas: nil, quality: .p4K, frameRate: 60, settings: .init())
        let low = try ExportPlan.make(analysis: source, canvas: nil, quality: .p1080, frameRate: 30, settings: .init())
        XCTAssertGreaterThan(high.estimatedBytes, low.estimatedBytes)
        XCTAssertGreaterThan(high.estimatedBytes, 1_000_000_000)
        XCTAssertGreaterThan(high.estimatedBytes, Int64(Int32.max))
        XCTAssertNil(ExportPlan.bytes(duration: .nan, videoBitrate: high.videoBitrate, audioBitrate: high.audioBitrate))
        XCTAssertNil(ExportPlan.bytes(duration: 0, videoBitrate: high.videoBitrate, audioBitrate: high.audioBitrate))
        XCTAssertThrowsError(try ExportPlan.make(analysis: source, canvas: nil, quality: .p4K, frameRate: -1, settings: .init()))
    }

    func testExportTelemetryRetainsLatestTimeAcrossOutOfOrderRequests() {
        let telemetry = ExportRenderTelemetry()
        telemetry.record(time: 10)
        telemetry.record(time: 2)
        telemetry.record(time: .nan)
        let snapshot = telemetry.snapshot()
        XCTAssertEqual(snapshot.count, 3)
        XCTAssertEqual(snapshot.time, 10)
    }

    func testCursorSelectionResolvesRightBoundaryEndAndCompound() {
        let first = EditClip(fileName: "first.mp4", sourceDuration: 18, end: 18)
        var middle = EditClip(fileName: "middle.mp4", sourceDuration: 320, end: 320)
        var child = EditClip(fileName: "child.mp4", sourceDuration: 4, end: 4)
        let last = EditClip(fileName: "last.mp4", sourceDuration: 10, end: 10)
        let group = UUID()
        middle.compoundGroupID = group; child.compoundGroupID = group
        let index = MainClipTimeIndex(clips: [first, middle, child, last])
        XCTAssertEqual(index.cursorSelectionID(at: 0, preserving: nil), first.id)
        XCTAssertEqual(index.cursorSelectionID(at: 17.999, preserving: last.id), first.id)
        XCTAssertEqual(index.cursorSelectionID(at: 18, preserving: first.id), middle.id)
        XCTAssertEqual(index.cursorSelectionID(at: 22, preserving: first.id), middle.id)
        XCTAssertEqual(index.cursorSelectionID(at: 338, preserving: middle.id), middle.id)
        XCTAssertEqual(index.cursorSelectionID(at: 340, preserving: first.id), middle.id)
        XCTAssertEqual(index.cursorSelectionID(at: 20, preserving: child.id), child.id)
        XCTAssertEqual(index.cursorSelectionID(at: 342, preserving: middle.id), last.id)
        XCTAssertEqual(index.cursorSelectionID(at: index.duration, preserving: first.id), last.id)
        XCTAssertNil(index.cursorSelectionID(at: .nan, preserving: first.id))
        XCTAssertNil(index.cursorSelectionID(at: -1, preserving: first.id))
        XCTAssertNil(index.cursorSelectionID(at: 353, preserving: first.id))
        XCTAssertNil(MainClipTimeIndex(clips: []).cursorSelectionID(at: 0, preserving: nil))
        XCTAssertTrue(CursorClipSelectionPreference.defaultEnabled)
    }

    // 실제 SwiftUI 설정 루트와 편집기 진입 화면을 최적화 iPad 앱 호스트에서 평가합니다.
    @MainActor
    func testSettingsRoutesRuntimeMount() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(Color.clear))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = ProjectLibrary(documentsDirectory: directory)
        window.rootViewController = host; window.makeKeyAndVisible()
        defer {
            window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible()
            try? FileManager.default.removeItem(at: directory)
        }
        for root in [AnyView(FrameSettingsView()), AnyView(FrameEditingPreferencesView()),
                     AnyView(FrameEditingPreferencesView(fromEditor: true)), AnyView(TutorialSettingsView(includeLessonCenter: true))] {
            var mounted = false
            host.rootView = AnyView(NavigationStack { root.onAppear { mounted = true } }
                .environmentObject(library).id(UUID()))
            for _ in 0..<30 {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                if mounted { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(mounted)
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNotNil(host.view.window)
    }

    @MainActor
    func testMulticamCreationWorkspaceRuntimeMount() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertGreaterThan(duration, 0.3)
        let clips = ["camera-a.mp4", "camera-b.mp4"].map {
            EditClip(fileName: $0, sourceDuration: duration, end: duration)
        }
        let project = EditProject(name: "Multicam QA", clips: clips, canvas: "16:9")
        let draft = MulticamCreationDraft(revision: EditorProjectState(project: project), clips: clips, urls: [url, url])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(Color.clear))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        var mounted = false, applied = false
        host.rootView = AnyView(MulticamCreationWorkspace(draft: draft, onCancel: {}, onApply: { _, _ in
            applied = true; return true
        }).onAppear { mounted = true })
        for _ in 0..<20 {
            host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(mounted)
        XCTAssertFalse(applied)
        host.rootView = AnyView(Color.clear)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(applied)
    }

    @MainActor
    func testMosaicLayoutAndCompoundSelectionBarRuntime() async throws {
        for size in [CGSize(width:320,height:460),CGSize(width:390,height:740),
                     CGSize(width:844,height:300),CGSize(width:1024,height:650),CGSize(width:600,height:240)] {
            let layout=MosaicWorkspaceLayout(size:size)
            XCTAssertGreaterThan(layout.previewHeight,0)
            XCTAssertLessThanOrEqual(layout.previewHeight,size.height-16)
            XCTAssertLessThanOrEqual(layout.previewWidth,size.width-16)
            if layout.wide {
                XCTAssertGreaterThan(size.width-16-12-layout.previewWidth,250)
            } else {
                XCTAssertGreaterThanOrEqual(size.height-16-12-layout.previewHeight,0)
            }
        }
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let previous=scene.windows.first(where:{$0.isKeyWindow})
        let window=UIWindow(windowScene:scene)
        defer{window.isHidden=true;window.rootViewController=nil;previous?.makeKeyAndVisible()}
        var mounted=Set<Int>(), actions=0
        for (count,height) in [(1,100.0),(2,180.0),(4,120.0)] {
            // Swapping AnyView on one hosting controller can reuse its outer appearance lifecycle.
            // Mount a fresh controller for each scenario and verify it is attached to the visible window.
            let host=UIHostingController(rootView:AnyView(CompoundSelectionBar(count:count,duration:Double(count)*3,
                canMerge:count>=2,canMulticam:count>=2,multicamIssue:count<2 ? .multicamSelectTwoFour:nil,
                highlightMerge:false,highlightMulticam:false,cancel:{actions+=1},clear:{actions+=1},
                merge:{actions+=1},multicam:{actions+=1})
                .frame(width:320,height:CGFloat(height)).onAppear{ _ = mounted.insert(count) }))
            window.rootViewController=host
            window.makeKeyAndVisible()
            for _ in 0..<30 {
                host.view.setNeedsLayout();host.view.layoutIfNeeded()
                if mounted.contains(count),host.view.window === window { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            XCTAssertTrue(host.view.window === window)
            XCTAssertTrue(mounted.contains(count), "Selection scenario did not mount: \(count)")
            XCTAssertEqual(actions,0)
            window.isHidden=true
            window.rootViewController=nil
            for _ in 0..<20 {
                if host.view.window == nil { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            XCTAssertNil(host.view.window)
        }
        XCTAssertEqual(mounted,Set([1,2,4]))
        XCTAssertEqual(actions,0)
    }

    @MainActor
    func testMosaicReviewAndCorrectionToolsRuntime() async throws {
        // 상태 요약은 표시 전용이며 미확인/수정 대상을 완료로 표현하지 않습니다.
        for hasTargets in [false,true] {
            for dirty in [false,true] {
                for hasGaps in [false,true] {
                    for needsAnalysis in [false,true] {
                        let status=MosaicAnalysisSummaryState.resolve(hasTargets:hasTargets,dirty:dirty,hasGaps:hasGaps,needsAnalysis:needsAnalysis)
                        let expected:MosaicAnalysisSummaryState=dirty ? .pending : hasGaps ? .needsReview : !hasTargets ? .idle : needsAnalysis ? .pending : .complete
                        XCTAssertEqual(status,expected)
                    }
                }
            }
        }
        XCTAssertEqual(MosaicReviewTimeLabel.timestamp(0), "00:00.000")
        XCTAssertEqual(MosaicReviewTimeLabel.timestamp(0.125), "00:00.125")
        XCTAssertEqual(MosaicReviewTimeLabel.timestamp(61.5), "01:01.500")
        XCTAssertNotEqual(MosaicReviewTimeLabel.timestamp(0.125), MosaicReviewTimeLabel.timestamp(0.25))
        XCTAssertEqual(Set([MosaicTimeSpan(start:0.125,end:0.25),MosaicTimeSpan(start:0.25,end:0.5)]).count,2)

        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let previous=scene.windows.first(where:{$0.isKeyWindow})
        let window=UIWindow(windowScene:scene)
        defer{window.isHidden=true;window.rootViewController=nil;previous?.makeKeyAndVisible()}
        var actions=0
        let languageKey=FrameLocalization.preferenceKey
        let previousLanguage=UserDefaults.standard.object(forKey:languageKey)
        defer{UserDefaults.standard.set(previousLanguage,forKey:languageKey)}
        // 모든 표시 언어와 좁은/일반/넓은 화면을 실제 호스팅합니다.
        for (index,language) in ["ko","en","ja","zh-Hans","es","fr","de"].enumerated() {
            let width=[CGFloat(240),320,560][index%3]
            UserDefaults.standard.set(language,forKey:languageKey)
            var mounted=false
            let host=UIHostingController(rootView:AnyView(VStack(spacing:8){
                MosaicReviewCard(title:"00:00.125 – 00:00.250"){
                    MosaicWorkspaceTool(title:.mosaicRetryShort,fullTitle:.mosaicRetryGap,icon:"arrow.clockwise"){actions+=1}
                    MosaicWorkspaceTool(title:.mosaicNavigateShort,fullTitle:.mosaicNavigateGap,icon:"location"){actions+=1}
                    MosaicWorkspaceTool(title:.mosaicFrameCorrectionShort,fullTitle:.mosaicFrameCorrection,icon:"square.and.pencil"){actions+=1}
                }
                MosaicReviewCard(title:"00:00.250 – 00:00.500",selected:true){
                    MosaicWorkspaceTool(title:.mosaicRetryShort,fullTitle:.mosaicRetryGap,icon:"arrow.clockwise"){actions+=1}
                    MosaicWorkspaceTool(title:.mosaicApproveShort,fullTitle:.mosaicApproveReview,icon:"checkmark.shield",emphasized:true){actions+=1}
                    MosaicWorkspaceTool(title:.mosaicFrameCorrectionShort,fullTitle:.mosaicFrameCorrection,icon:"square.and.pencil"){actions+=1}
                }
                MosaicCorrectionToolBar {
                    MosaicWorkspaceTool(title:.mosaicFrameSaveShort,fullTitle:.mosaicFrameSave,icon:"checkmark.circle",toolbar:true,emphasized:true){actions+=1}
                } secondary:{
                    MosaicWorkspaceTool(title:.mosaicFrameCopyShort,fullTitle:.mosaicFrameCopyPrevious,icon:"doc.on.doc",toolbar:true){actions+=1}
                        .disabled(true)
                    MosaicWorkspaceTool(title:.mosaicFrameInterpolateShort,fullTitle:.mosaicFrameInterpolate,icon:"point.topleft.down.to.point.bottomright.curvepath",toolbar:true){actions+=1}
                    MosaicWorkspaceTool(title:.mosaicFrameAbsentShort,fullTitle:.mosaicFrameAbsent,icon:"person.crop.rectangle.badge.minus",toolbar:true){actions+=1}
                    MosaicWorkspaceTool(title:.cancel,fullTitle:.cancelChanges,icon:"arrow.uturn.backward",toolbar:true){actions+=1}
                    MosaicWorkspaceTool(title:.mosaicFrameRemoveShort,fullTitle:.mosaicFrameRemove,icon:"trash",toolbar:true,destructive:true){actions+=1}
                }
            }.frame(width:width).environment(\.locale,Locale(identifier:language)).onAppear{mounted=true}))
            window.rootViewController=host
            window.makeKeyAndVisible()
            for _ in 0..<30 {
                host.view.setNeedsLayout();host.view.layoutIfNeeded()
                if mounted,host.view.window === window{break}
                try await Task.sleep(for:.milliseconds(100))
            }
            XCTAssertTrue(mounted)
            XCTAssertTrue(host.view.window === window)
            let size=host.sizeThatFits(in:CGSize(width:width,height:600))
            XCTAssertEqual(size.width,width,accuracy:1)
            XCTAssertGreaterThanOrEqual(size.height,EditorToolbarMetrics.rowHeight+2*EditorActionLayout.tileHeight)
            XCTAssertLessThan(size.height,300)
            XCTAssertEqual(actions,0)
            window.isHidden=true;window.rootViewController=nil
        }
    }

    @MainActor
    func testMosaicPreviewScrubThenExactFrame() async throws {
        let url=try XCTUnwrap(Bundle.main.url(forResource:"EffectSample",withExtension:"mp4"))
        let duration=try await AVURLAsset(url:url).load(.duration).seconds
        let preview=MosaicFramePreview(url:url)
        let t=min(0.5,duration/2)
        let box=CGRect(x:0.25,y:0.25,width:0.5,height:0.5)
        var set=MosaicTrackSet(tracks:[MosaicTrack(start:0,end:duration,samples:[.init(time:t,box:box)])],appearance:.manualDefaults)
        let quick=try await preview.frame(time:t,set:set,pendingAnchors:[],original:false,sourceURL:url,sourceDomain:0...duration,exact:false)
        XCTAssertFalse(quick.exact)
        let settled=try await preview.frame(time:t,set:set,pendingAnchors:[],original:true,sourceURL:url,sourceDomain:0...duration)
        XCTAssertTrue(settled.exact)
        XCTAssertEqual(settled.requested,t)
        XCTAssertTrue(settled.original)
        set.appearance.strength=0.3
        let style=try await preview.frame(time:t,set:set,pendingAnchors:[],original:false,sourceURL:url,sourceDomain:0...duration)
        XCTAssertTrue(style.exact)
        XCTAssertEqual(style.actual,settled.actual)
        XCTAssertEqual(style.image.width,settled.image.width)
        XCTAssertEqual(style.image.height,settled.image.height)
    }

    @MainActor
    func testMosaicWorkspaceRuntimeMount() async throws {
        let url=try XCTUnwrap(Bundle.main.url(forResource:"EffectSample",withExtension:"mp4"))
        let duration=try await AVURLAsset(url:url).load(.duration).seconds
        let clip=EditClip(fileName:"sample.mp4",sourceDuration:duration,end:duration)
        let project=EditProject(name:"Mosaic QA",clips:[clip])
        let draft=MosaicWorkspaceDraft(revision:EditorProjectState(project:project),clip:clip,url:url,time:0)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let previous=scene.windows.first(where:{$0.isKeyWindow})
        let window=UIWindow(windowScene:scene)
        let host=UIHostingController(rootView:AnyView(Color.clear))
        window.rootViewController=host;window.makeKeyAndVisible()
        defer{window.isHidden=true;window.rootViewController=nil;previous?.makeKeyAndVisible()}
        var appeared=false,applied=false
        host.rootView=AnyView(MosaicWorkspace(draft:draft,onCancel:{},onApply:{_ in applied=true;return true},onReview:{})
            .onAppear{appeared=true})
        for _ in 0..<20{host.view.setNeedsLayout();host.view.layoutIfNeeded();try await Task.sleep(for:.milliseconds(100))}
        XCTAssertTrue(appeared);XCTAssertFalse(applied)
        host.rootView=AnyView(Color.clear);host.view.layoutIfNeeded()
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertFalse(applied)
    }

    func testMainClipTimeIndexMatchesLongTimelineAndRepeatedSourceCorrection() {
        let clips = (0..<10_000).map { index in
            EditClip(fileName: "file-\(index / 2).mp4", sourceDuration: 2, end: 2)
        }
        let index = MainClipTimeIndex(clips: clips)
        XCTAssertEqual(index.duration, 20_000)
        for offset in stride(from: 0, to: clips.count, by: 53) {
            let time = Double(offset) * 2
            XCTAssertEqual(index.start(of: clips[offset].id), time)
            XCTAssertEqual(index.clip(at: time)?.id, clips[offset].id)
            XCTAssertEqual(index.clip(id: clips[offset].id)?.id, clips[offset].id)
            XCTAssertEqual(index.decodeBoundary(time, frameDuration: 1.0 / 60),
                           PreviewFrameTime.repeatedSourceBoundary(time, clips: clips, frameDuration: 1.0 / 60), accuracy: 0.0000001)
        }
        XCTAssertNil(index.clip(at: index.duration))
        XCTAssertNil(index.clip(at: .nan))
    }

    func testPartialWaveformPublishesOnlyCompletedBinsAtOriginalTime() throws {
        let waveform = try XCTUnwrap(AudioWaveform.completedPrefix(start: 100, duration: 12, peaks: [0.1, 0.5, 0.2, 0.9, 0, 0], bins: 4))
        XCTAssertEqual(waveform.start, 100)
        XCTAssertEqual(waveform.duration, 8)
        XCTAssertEqual(waveform.peaks, [0.1, 0.5, 0.2, 0.9])
        XCTAssertEqual(waveform.peak(from: 106, to: 108), 0.9)
        XCTAssertNil(AudioWaveform.completedPrefix(start: 0, duration: 1, peaks: [1], bins: 0))
        XCTAssertNil(AudioWaveform.completedPrefix(start: 0, duration: 1, peaks: [1], bins: 2))
    }

    func testProxyPreparationKeepsClosestDuplicateFirst() {
        let a = URL(fileURLWithPath: "/a.mp4"), b = URL(fileURLWithPath: "/b.mp4"), c = URL(fileURLWithPath: "/c.mp4")
        XCTAssertEqual(ProxyPreparationOrder.prioritized([(a, 200), (b, 5), (a, 0), (c, 30), (b, 300)]), [a, b, c])
    }

    @MainActor
    func testLazyGIFFramesMatchSharedStylingAndLoopAfterMemoryClear() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 40, height: 40)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 2, nil))
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.25]] as CFDictionary
        for color in [UIColor.red, UIColor.blue] {
            let frame = renderer.image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
            }
            CGImageDestinationAddImage(destination, try XCTUnwrap(frame.cgImage), properties)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let lazy = try LazyGIFArtwork(url: url, size: size, style: .init(flipX: true, flipY: false, shadow: true))
        let first = try lazy.frame(at: 0)
        let second = try lazy.frame(at: 0.3)
        let firstData = try XCTUnwrap(UIImage(cgImage: first).pngData())
        XCTAssertNotEqual(firstData, UIImage(cgImage: second).pngData())
        LazyGIFArtwork.clearMemory()
        XCTAssertEqual(firstData, UIImage(cgImage: try lazy.frame(at: 0.5)).pngData())
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let raw = try XCTUnwrap(GIFFrames.thumbnail(source, index: 0, maximumPixelSize: GIFFrames.maximumPixelSize(frameCount: 2)))
        var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, gifFile: url.lastPathComponent)
        item.stickerFlipX = true; item.stickerShadow = true
        XCTAssertEqual(firstData, OverlayArtwork.image(for: item, size: size, importedFrame: raw).pngData())
    }

    @MainActor
    func testExtendedPhotoCompositionAndCustomBitrateExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Photo QA", clips: [], canvas: "16:9")
        let file = library.projectFile("fixture.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        }
        let physicalDuration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(image.cgImage), to: file, duration: 3)
        var photo = EditClip.photo(fileName: "fixture.mp4", duration: physicalDuration)
        photo.setTrimEnd(8)
        project.clips = [photo]
        var pip = EditClip.photo(fileName: "fixture.mp4", duration: physicalDuration)
        pip.setTrimEnd(6)
        project.videoLayers = [VideoLayer(clip: pip, start: 1)]
        let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480, includeOverlays: true)
        XCTAssertEqual(result.composition.duration.seconds, 8, accuracy: 0.04)
        let exporter = VideoExporter()
        let output = try await exporter.export(project: project, library: library, quality: .p480, frameRate: 24,
                                               settings: ExportVideoSettings(megabitsPerSecond: 2))
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let formats = try await track.load(.formatDescriptions)
        let format = try XCTUnwrap(formats.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_H264)
        let videoRange = try await track.load(.timeRange)
        XCTAssertEqual(videoRange.duration.seconds, 8, accuracy: 2.0 / 24)
        let generator = AVAssetImageGenerator(asset: asset)
        let (frame, _) = try await generator.image(at: CMTime(seconds: 7, preferredTimescale: 600))
        XCTAssertGreaterThan(frame.width, 0)
        let originalDuration = try await AVURLAsset(url: file).load(.duration).seconds
        XCTAssertEqual(originalDuration, physicalDuration, accuracy: 0.05)
    }

    @MainActor
    func testSourceAwareExporterOriginalAndReencodedOutput() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Source QA", clips: [])
        let source = library.projectFile("fixture.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        }
        let duration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(image.cgImage), to: source, duration: 2)
        project.clips = [EditClip(fileName: "fixture.mp4", sourceDuration: duration, end: duration)]
        let analysis = try await ExportSourceAnalyzer.analyze(project: project, library: library)
        XCTAssertNotNil(analysis.sourceFPS)
        XCTAssertNotNil(analysis.sourceBytes)
        let settings = ExportVideoSettings()
        let plan = try ExportPlan.make(analysis: analysis, canvas: project.canvas, quality: nil, frameRate: 0, settings: settings)
        let exporter = VideoExporter()
        let output = try await exporter.export(project: project, library: library, quality: nil, frameRate: 0,
                                               settings: settings, sourceAnalysis: analysis)
        defer { try? FileManager.default.removeItem(at: output) }
        XCTAssertEqual(exporter.benchmark.sourceTransfer, plan.transfer)
        if plan.transfer == .copyMP4 {
            XCTAssertEqual(try Data(contentsOf: output), try Data(contentsOf: source))
            XCTAssertEqual(exporter.benchmark.bytes, try XCTUnwrap(analysis.sourceBytes))
        }
        // 연속된 압축 샘플의 바이트와 시각 및 독립 음원 트랙을 실제 MP4에서 대조한다.
        var mixed = project
        let audioURL = library.projectFile("silence.caf", projectID: mixed.id)
        let pcm = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 48000))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        samples.update(repeating: 0, count: Int(buffer.frameLength))
        do {
            let file = try AVAudioFile(forWriting: audioURL, settings: pcm.settings)
            try file.write(from: buffer)
        }
        mixed.cues = [AudioCue(file: "silence.caf", label: "QA", start: 0, length: 1, kind: "import")]
        let mixedURL = try await exporter.export(project: mixed, library: library, quality: nil,
                                                  frameRate: 0, settings: settings, sourceAnalysis: analysis)
        defer { try? FileManager.default.removeItem(at: mixedURL) }
        XCTAssertTrue(exporter.benchmark.reusedVideoSamples)
        func compressedSamples(_ url: URL) async throws -> ([Data], [CMTime]) {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: nil)
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var bytes: [Data] = []
            var timestamps: [CMTime] = []
            while let sample = output.copyNextSampleBuffer() {
                // 압축 데이터가 없는 세그먼트 경계 표식은 영상 패킷에 포함되지 않는다.
                if CMSampleBufferGetNumSamples(sample) == 0 && CMSampleBufferGetTotalSampleSize(sample) == 0 { continue }
                let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
                bytes.append(try block.dataBytes())
                timestamps.append(CMSampleBufferGetPresentationTimeStamp(sample))
            }
            XCTAssertEqual(reader.status, .completed)
            return (bytes, timestamps)
        }
        let before = try await compressedSamples(source)
        let after = try await compressedSamples(mixedURL)
        XCTAssertFalse(before.0.isEmpty)
        XCTAssertEqual(before.0, after.0)
        XCTAssertEqual(before.1, after.1)
        let mixedAudio = try await AVURLAsset(url: mixedURL).loadTracks(withMediaType: .audio)
        XCTAssertEqual(mixedAudio.count, 1)
        mixed.clips[0].brightness = 0.3
        XCTAssertFalse(ExportSourceAnalyzer.hasUneditedVideo(mixed))
        let reencoded = try await exporter.export(project: project, library: library, quality: .p480, frameRate: 24,
                                                  settings: .init(megabitsPerSecond: 0.5, mode: .manual),
                                                  sourceAnalysis: analysis)
        defer { try? FileManager.default.removeItem(at: reencoded) }
        XCTAssertEqual(exporter.benchmark.sourceTransfer, .none)
        XCTAssertEqual(exporter.benchmark.targetVideoBitrateMbps, 0.5, accuracy: 0.00001)
        XCTAssertEqual(exporter.benchmark.actualFPS, 24, accuracy: 0.5)
        XCTAssertEqual(exporter.benchmark.width, 854)
        XCTAssertEqual(exporter.benchmark.duration, duration, accuracy: 2.0 / 24)
        // 같은 실제 인코더 경로에서 자동 정책도 UI 계획과 동일한 목표율을 전달한다.
        let autoSettings = ExportVideoSettings(codec: .h264, mode: .balanced)
        let autoPlan = try ExportPlan.make(analysis: analysis, canvas: project.canvas, quality: .p720, frameRate: 30, settings: autoSettings)
        let automatic = try await exporter.export(project: project, library: library, quality: .p720, frameRate: 30,
                                                   settings: autoSettings, sourceAnalysis: analysis)
        defer { try? FileManager.default.removeItem(at: automatic) }
        XCTAssertEqual(exporter.benchmark.sourceTransfer, .none)
        XCTAssertEqual(exporter.benchmark.targetVideoBitrateMbps, Double(autoPlan.videoBitrate) / 1_000_000, accuracy: 0.000001)
        XCTAssertEqual(exporter.benchmark.width, 1280)
        XCTAssertEqual(exporter.benchmark.actualFPS, 30, accuracy: 0.5)

    }

    @MainActor
    func testExporterRejectsInvalidFPSAndCanRetryWithValidatedMP4() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Export QA", clips: [], canvas: "16:9")
        let file = library.projectFile("fixture.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        }
        let duration = try await StillImageMovieWriter.write(frame: try XCTUnwrap(image.cgImage), to: file, duration: 1)
        project.clips = [EditClip(fileName: "fixture.mp4", sourceDuration: duration, end: duration)]
        let exporter = VideoExporter()
        do {
            _ = try await exporter.export(project: project, library: library, quality: .p720, frameRate: -1)
            XCTFail("지원하지 않는 FPS는 성공할 수 없습니다.")
        } catch { XCTAssertFalse(exporter.isExporting) }
        let output = try await exporter.export(project: project, library: library, quality: .p720, frameRate: 30)
        defer { try? FileManager.default.removeItem(at: output) }
        XCTAssertEqual(exporter.stage, .finished)
        XCTAssertEqual(exporter.progress, 1)
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let fps = try await track.load(.nominalFrameRate)
        let renderedDuration = try await track.load(.timeRange).duration.seconds
        XCTAssertEqual(Double(fps), 30, accuracy: 0.5)
        XCTAssertEqual(renderedDuration, duration, accuracy: 2.0 / 30)
    }

}
