import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class ProjectModelTests: XCTestCase {
    func testCompactLandscapePrioritizesActualTrackArea() {
        for height: CGFloat in [0, 100, 180, 220, 260, 400, 768] {
            for lane: CGFloat in [42, 56, 82] {
                for transitions in [false, true] {
                    for fraction in [0.0, 0.25, 0.36, 1.0] {
                        let base = EditorWorkspaceHeights.landscape(available: height, workFraction: fraction,
                            mainLaneHeight: lane, hasTransitions: transitions)
                        for delta: CGFloat in [-10000, 0, 10000] {
                            let layout = base.movingLower(by: delta)
                            XCTAssertEqual(layout.timeline + layout.work, layout.total, accuracy: 0.001)
                            XCTAssertGreaterThanOrEqual(layout.timeline + 0.001, layout.minTimeline)
                            XCTAssertGreaterThanOrEqual(layout.work + 0.001, layout.minWork)
                            let required = EditorAdaptiveLayout.compactTimelineHeaderHeight +
                                EditorAdaptiveLayout.compactTimelineRulerHeight + EditorAdaptiveLayout.compactTimelineTopPadding + lane
                            if layout.total >= required {
                                XCTAssertGreaterThanOrEqual(layout.timeline + 0.001, required)
                            }
                            if layout.total >= required + 58 {
                                XCTAssertGreaterThanOrEqual(layout.work + 0.001, 58)
                            }
                        }
                    }
                }
            }
        }
    }

    func testContextualDiamondTogglesOnlySelectedFrameAndNeverClampsOutside() {
        var draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:5,duration:4,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertFalse(draft.contains(4))
        XCTAssertNil(draft.key(at:4))
        XCTAssertNil(draft.toggleKey(at:4))
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.toggleKey(at:6),4)
        XCTAssertEqual(draft.times,[4])
        XCTAssertEqual(draft.key(at:6.01),4)
        XCTAssertNil(draft.key(at:6.1))
        XCTAssertEqual(draft.toggleKey(at:8),8)
        XCTAssertEqual(draft.times,[4,8])
        XCTAssertNil(draft.toggleKey(at:6.01))
        XCTAssertEqual(draft.times,[8])
        XCTAssertNil(draft.toggleKey(at:10))
        XCTAssertEqual(draft.times,[8])
    }

    func testOrdinaryTransformsPreserveKeyTimesAndEasingWithoutAddingKeys() {
        var overlay = CanvasOverlay(text:"키프레임",x:0.5,y:0.5)
        overlay.motion = [MotionPoint(time:0,x:0.2,y:0.3,easing:"easeInOut"),
                          MotionPoint(time:4,x:0.6,y:0.7,easing:"hold")]
        overlay.scaleMotion = [MotionPoint(time:0,x:0.8,y:0,easing:"easeInOut"),
                               MotionPoint(time:4,x:1.2,y:0,easing:"hold")]
        overlay.setStaticPosition(CGPoint(x:0.5,y:0.6),at:2)
        overlay.setScale(1.2,at:2)
        XCTAssertEqual(overlay.motion?.map(\.time),[0,4])
        XCTAssertEqual(overlay.scaleMotion?.map(\.time),[0,4])
        XCTAssertEqual(overlay.motion?.first?.easing,"easeInOut")
        XCTAssertEqual(overlay.scaleMotion?.last?.easing,"hold")
        let position = MotionPoint.position(overlay.motion,at:2,fallback:.zero)
        XCTAssertEqual(position.x,0.5,accuracy:0.000001)
        XCTAssertEqual(position.y,0.6,accuracy:0.000001)
        XCTAssertEqual(overlay.scale(at:2),1.2,accuracy:0.000001)
        var pip = VideoLayer(clip:EditClip(fileName:"pip",sourceDuration:4,end:4),start:3)
        pip.rotationMotion = [MotionPoint(time:0,x:0,y:0),MotionPoint(time:4,x:40,y:0)]
        pip.setRotation(30,at:5)
        XCTAssertEqual(pip.rotationMotion?.map(\.time),[0,4])
        XCTAssertEqual(pip.rotation(at:5),30,accuracy:0.000001)
        pip.setOpacity(0.5,at:5)
        XCTAssertNil(pip.opacityMotion)
        XCTAssertEqual(pip.opacity(at:5),0.5,accuracy:0.000001)
    }

    func testInlineKeyAddAndTransformUseCurrentPlayhead() {
        let target = VisualMotionTarget.main(UUID())
        var draft = VisualMotionDraft(target:target,label:"영상",timelineStart:5,duration:4,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        // 중간에서 수동으로 추가하면 현재 프레임에만 키가 기록됩니다.
        let start = draft.storageTime(6)
        let pose = draft.value(at:6)
        draft.tracks.add(at:start,value:pose,anchor:start,fallback:pose)
        XCTAssertEqual(draft.times,[4])
        let end = draft.storageTime(8)
        draft.tracks.set(.scale,time:end,point:CGPoint(x:2,y:0),anchor:draft.storageRange.lowerBound,initial:CGPoint(x:1,y:0))
        draft.tracks.set(.position,time:end,point:CGPoint(x:0.25,y:0.5),anchor:draft.storageRange.lowerBound,initial:pose.position)
        XCTAssertEqual(draft.times,[4,8])
        XCTAssertEqual(draft.times.map { draft.globalTime($0) },[6,8])
        XCTAssertEqual(draft.value(at:7).scale,1.5,accuracy:0.0001)
        XCTAssertEqual(draft.value(at:7).position.x,0.375,accuracy:0.0001)
        XCTAssertEqual(draft.value(at:8).scale,2,accuracy:0.0001)
        XCTAssertTrue(draft.hasChanges)
    }

    @MainActor
    func testProjectRenamePersistsNameWithoutChangingMediaAndKeepsUndoSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let clip = EditClip(fileName: "source.mov", sourceDuration: 6, end: 6)
        var project = EditProject(name: "새 프로젝트", clips: [clip])
        XCTAssertTrue(library.save(project))
        let snapshot = EditorSnapshot(clips: project.clips, name: project.name)
        project.name = "여행 브이로그"
        XCTAssertTrue(library.save(project, history: EditorHistory(undo: [snapshot])))
        let reopened = ProjectLibrary(documentsDirectory: directory)
        let saved = try XCTUnwrap(reopened.projects.first)
        XCTAssertEqual(saved.id, project.id)
        XCTAssertEqual(saved.name, "여행 브이로그")
        XCTAssertEqual(saved.clips, [clip])
        let undo = reopened.loadHistory(projectID: project.id).undo
        XCTAssertEqual(undo.last?.name, "새 프로젝트")
        XCTAssertEqual(undo.last?.clips, [clip])
    }

    @MainActor
    func testHistoryIsLoadedOnlyForMatchingSavedProjectRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let project = EditProject(name: "편집", clips: [])
        let history = EditorHistory(undo: [EditorSnapshot(clips: [], name: "이전")])
        XCTAssertTrue(library.save(project, history: history))
        XCTAssertEqual(library.loadHistory(projectID: project.id).undo.count, 1)

        var newerProject = try XCTUnwrap(library.projects.first)
        newerProject.historyRevision = UUID()
        XCTAssertTrue(library.save(newerProject))
        let reopened = ProjectLibrary(documentsDirectory: directory)
        XCTAssertTrue(reopened.loadHistory(projectID: project.id).undo.isEmpty)
    }

    @MainActor
    func testUnreadableIndexIsNotOverwrittenBySaveOrDelete() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = directory.appendingPathComponent("projects.json")
        let invalidData = Data("{incomplete".utf8)
        try invalidData.write(to: index)
        let library = ProjectLibrary(documentsDirectory: directory)
        XCTAssertTrue(library.indexLoadFailed)
        let project = EditProject(name: "보호", clips: [])
        let mediaFolder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
        XCTAssertFalse(library.save(project))
        library.delete(project)
        XCTAssertTrue(library.indexSaveFailed)
        XCTAssertEqual(try Data(contentsOf: index), invalidData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mediaFolder.path))
    }

    @MainActor
    func testFreshProjectDirectoryIsNotAnIndexLoadFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        XCTAssertFalse(library.indexLoadFailed)
        XCTAssertTrue(library.save(EditProject(name: "새 프로젝트", clips: [])))
        XCTAssertFalse(library.indexSaveFailed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("projects.json").path))
    }

    func testUndoAndRedoHistoryRoundTripsThroughProjectJSONCodec() throws {
        let original = EditorHistory(
            undo: [EditorSnapshot(clips: [EditClip(fileName: "a.mov", sourceDuration: 4, end: 3)], name: "이전")],
            redo: [EditorSnapshot(clips: [EditClip(fileName: "b.mov", sourceDuration: 8, end: 6, speed: 2)], name: "다음")]
        )

        let data = try JSONEncoder.projectEncoder.encode(original)
        let decoded = try JSONDecoder.projectDecoder.decode(EditorHistory.self, from: data)

        XCTAssertEqual(decoded.undo, original.undo)
        XCTAssertEqual(decoded.redo, original.redo)
    }

    func testProjectTemplateSelectionAndSafeBasicReset() throws {
        var first = EditClip(fileName: "original.mov", sourceDuration: 8, end: 8)
        first.tintFilter = "warm"; first.visualEffect = "invert"; first.volume = 0.4
        let second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        let text = CanvasOverlay(text: "Keep me", x: 0.5, y: 0.5)
        let cue = AudioCue(file: "music.m4a", label: "music", start: 0)
        let originals = EditProject(name: "FRAME", clips: [first, second], cues: [cue], overlays: [text])
        XCTAssertNil(ProjectTemplateChoice.resolve(ProjectTemplateChoice.askID, users: []))
        XCTAssertNil(ProjectTemplateChoice.resolve("deleted-user", users: []))
        let basic = try XCTUnwrap(ProjectTemplateChoice.resolve(ProjectTemplateChoice.basicID, users: []))
        let fresh = basic.applying(to: originals, addTitle: false, isNew: true)
        XCTAssertEqual(fresh.clips, originals.clips)
        let template = try XCTUnwrap(ProjectTemplateChoice.resolve("travel", users: []))
        let applied = template.applying(to: originals, addTitle: false)
        XCTAssertEqual(applied.recentTemplateID, "travel")
        XCTAssertEqual(applied.clips.map(\.id), originals.clips.map(\.id))
        XCTAssertEqual(applied.clips.map(\.fileName), originals.clips.map(\.fileName))
        XCTAssertEqual(applied.canvasOverlays, [text])
        XCTAssertEqual(applied.cues, originals.cues)
        XCTAssertEqual(applied.clips[0].visualEffect, "invert")
        XCTAssertEqual(applied.clips[0].volume, 0.4)
        let reset = basic.applying(to: applied, addTitle: false)
        XCTAssertNil(reset.canvas); XCTAssertNil(reset.clips[0].tintFilter)
        XCTAssertNil(reset.clips[0].transitionOut); XCTAssertNil(reset.clips[0].mainMotion)
        XCTAssertEqual(reset.canvasOverlays, [text]); XCTAssertEqual(reset.cues, originals.cues)
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(applied))
        XCTAssertEqual(decoded.recentTemplateID, applied.recentTemplateID)
    }

    func testUserTemplateIsPortableAndKeepsMediaAndTiming() throws {
        var clip = EditClip(fileName: "not-copied.mov", sourceDuration: 10, start: 2, end: 8)
        clip.tintFilter = "cool"; clip.lutFile = "private.cube"; clip.lutIntensity = 0.8
        clip.backdrop = "image"; clip.backgroundFile = "not-copied.jpg"
        clip.canvasScale = 0.8
        clip.mainMotion = ClipAnimationPreset.zoomIn.tracks(start: 2, end: 8, length: 2)
        let source = EditProject(name: "source", clips: [clip], canvas: "9:16")
        let saved = UserEditTemplate(name: "my style", project: source, clipID: clip.id)
        XCTAssertNil(saved.grade.lutFile); XCTAssertNil(saved.grade.lutIntensity)
        XCTAssertFalse(saved.includesBackdrop); XCTAssertNil(saved.backdrop)
        let data = try XCTUnwrap(ProjectTemplateChoice.encodeUsers([saved]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("not-copied")); XCTAssertFalse(json.contains("private.cube"))
        let decoded = try XCTUnwrap(ProjectTemplateChoice.decodeUsers(data).first)
        XCTAssertEqual(decoded, saved)
        var target = EditClip(fileName: "target.mov", sourceDuration: 12, start: 4, end: 10, speed: 2)
        target.backdrop = "solid_123456"; target.volume = 0.6
        let project = EditProject(name: "target", clips: [target])
        let applied = ProjectTemplateChoice.user(decoded).applying(to: project, addTitle: false)
        XCTAssertEqual(applied.clips[0].fileName, target.fileName)
        XCTAssertEqual(applied.clips[0].id, target.id)
        XCTAssertEqual(applied.clips[0].duration, target.duration)
        XCTAssertEqual(applied.clips[0].volume, target.volume)
        XCTAssertEqual(applied.clips[0].backdrop, target.backdrop)
        XCTAssertEqual(applied.clips[0].canvasScale, 0.8)
        XCTAssertEqual(applied.canvas, "9:16")
        let motion = try XCTUnwrap(applied.clips[0].mainMotion)
        XCTAssertTrue(motion.times(in: 4...10).contains(4))
        XCTAssertTrue(motion.times(in: 4...10).contains(10))
    }

    func testMainMediaInsertionKeepsOrderAndMovesFollowingLayers() throws {
        var first = EditClip(fileName: "a.mp4", sourceDuration: 3, end: 3)
        let second = EditClip(fileName: "b.mp4", sourceDuration: 4, end: 4)
        let inserted = EditClip(fileName: "new.mp4", sourceDuration: 2, end: 2)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionBefore = 0.2; first.transitionAfter = 0.3
        var project = EditProject(name: "insert", clips: [first, second])
        project.cues = [AudioCue(file: "music.m4a", label: "music", start: 3)]
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 0), 0)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 1), 1)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 3), 1)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 7), 2)
        XCTAssertNil(project.insertMainMedia([inserted], before: UUID()))
        XCTAssertEqual(project.clips.count, 2)
        let boundary = try XCTUnwrap(project.insertMainMedia([inserted], before: second.id))
        XCTAssertEqual(boundary, 3, accuracy: 0.001)
        XCTAssertEqual(project.clips.map(\.id), [first.id, inserted.id, second.id])
        XCTAssertNil(project.clips[0].transitionOut)
        XCTAssertEqual(project.clips[1].transitionTarget, second.id)
        XCTAssertEqual(project.cues?.first?.start, 5)
        XCTAssertEqual(project.duration, 9, accuracy: 0.001)
    }

    func testQuickKeyAdditionDoesNotDeleteExistingKey() {
        let target = VisualMotionTarget.main(UUID())
        var draft = VisualMotionDraft(target: target, label: "video", timelineStart: 0, duration: 4,
            origin: 0, rate: 1, fallback: VisualMotionValue(), tracks: VisualMotionTracks())
        XCTAssertTrue(draft.addKeyIfMissing(at: 1))
        let saved = draft.tracks
        XCTAssertFalse(draft.addKeyIfMissing(at: 1))
        XCTAssertEqual(draft.tracks, saved)
        XCTAssertFalse(draft.addKeyIfMissing(at: 5))
        XCTAssertTrue(draft.addKeyIfMissing(at: 2))
        XCTAssertEqual(draft.times.count, 2)
    }


}
