import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class ClipEditingTests: XCTestCase {
    func testAllClipsScopeAnimationRegeneratesForTargetSourceTime() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 6, start: 2, end: 6, speed: 2)
        second.advancedMask = AdvancedMask(shape: "ellipse")
        second.tintFilter = "cool"
        let project = EditProject(name: "scope", clips: [first, second])
        var draft = AdvancedVisualDraft(clip: first)
        XCTAssertFalse(draft.allClips)
        draft.animate(.fadeOut, seconds: 1.2)
        XCTAssertEqual(draft.applying(to: project).clips[1], second)
        draft.allClips = true
        let applied = draft.applying(to: project)
        XCTAssertEqual(applied.clips[1].mainMotion,
                       ClipAnimationPreset.fadeOut.tracks(start: second.start, end: second.end, length: 2.4))
        XCTAssertEqual(applied.clips[1].advancedMask, second.advancedMask)
        XCTAssertEqual(applied.clips[1].tintFilter, second.tintFilter)
        XCTAssertEqual(project.clips[1], second)
    }

    @MainActor
    func testDissolveUsesBothClipsWithoutChangingProjectDuration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"전환 검증",clips:[])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for (name,color) in [("a.mp4",UIColor.red),("b.mp4",UIColor.blue)] {
            let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { ctx in
                color.setFill(); ctx.fill(CGRect(x:0,y:0,width:64,height:36))
            }
            _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:folder.appendingPathComponent(name))
        }
        let a = EditClip(fileName:"a.mp4",sourceDuration:3,end:3)
        let b = EditClip(fileName:"b.mp4",sourceDuration:3,end:3)
        var draft = TransitionEditDraft(left:a,right:b,existing:nil)
        draft.kind = "dissolve"; draft.before = 0.4; draft.after = 0.4
        project.clips = draft.applying(to:[a,b])
        let result = try await CompositionBuilder.make(project:project,library:library,quality:.p720)
        let duration = try await result.composition.load(.duration)
        XCTAssertEqual(duration.seconds,6,accuracy:0.05)
        let tracks = try await result.composition.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1, "전환만을 위한 늘린 단일 프레임 트랙은 만들지 않습니다.")
        let scenes = result.videoComposition.instructions.compactMap { $0 as? FrameInstruction }
        let transitionScenes = scenes.filter { $0.transition != nil }
        XCTAssertEqual(transitionScenes.count, 2)
        for scene in transitionScenes {
            XCTAssertNotNil(scene.transition?.heldFrame)
            XCTAssertEqual(scene.requiredSourceTrackIDs?.count, scene.planes.count)
        }
        func center(_ image: CGImage) throws -> [UInt8] {
            let sample = try XCTUnwrap(image.cropping(to:CGRect(x:CGFloat(image.width/2),y:CGFloat(image.height/2),width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1)); return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        for seconds in [2.9,3.0,3.1] {
            let image = try await EditorPausedFrameRenderer.shared.frame(asset:result.composition,videoComposition:result.videoComposition,time:seconds)
            let rgba = try center(image)
            XCTAssertGreaterThan(rgba[0],65)
            XCTAssertGreaterThan(rgba[2],65)
        }
        let generator = AVAssetImageGenerator(asset:result.composition)
        generator.videoComposition = result.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (rendered,_) = try await generator.image(at:CMTime(seconds:3,preferredTimescale:600))
        let rgba = try center(rendered)
        XCTAssertGreaterThan(rgba[0],65)
        XCTAssertGreaterThan(rgba[2],65)
    }

    func testHorizontalClipMovePreservesLengthAndStaysInAvailableGap() {
        XCTAssertEqual(TimelineMath.movedRange(start: 2, end: 6, delta: 4, within: 0...10), 6...10)
        XCTAssertEqual(TimelineMath.movedRange(start: 2, end: 6, delta: -20, within: 0...10), 0...4)
        XCTAssertEqual(TimelineMath.movedRange(start: 3, end: 5, delta: 20, within: 2...8), 6...8)
        XCTAssertEqual(TimelineMath.movedRange(start: 3, end: 5, delta: -20, within: 2...8), 2...4)
        XCTAssertEqual(TimelineMath.movedRange(start: 0, end: 10, delta: 1, within: 0...10), 0...10)
        XCTAssertEqual(TimelineMath.movedRange(start: 3, end: 5, delta: .nan, within: 2...8), 3...5)
    }

    func testRemovingRangeKeepsLegacyMusicSourceAndVolume() throws {
        var project = EditProject(name: "기존 음악", clips: [], musicStart: 0, musicFile: "music.m4a")
        project.shiftLayers(afterRemoving: 4..<7, audioSourceEnds: ["music.m4a": 13], audioSourceStarts: ["music.m4a": 1])
        XCTAssertNil(project.musicFile)
        let cues = try XCTUnwrap(project.cues)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].sourceStart, 1)
        XCTAssertEqual(cues[0].length, 4)
        XCTAssertEqual(cues[1].start, 4)
        XCTAssertEqual(cues[1].sourceStart, 8)
        XCTAssertEqual(cues[1].length, 5)
        XCTAssertEqual(cues[1].volume, 0.25)
        XCTAssertNotEqual(cues[0].id, cues[1].id)
        XCTAssertEqual(cues[0].laneID, cues[1].laneID)
    }
    func testRemovingClipShiftsFollowingLayersWithoutDeletingOverlaps() throws {
        let pipClip = EditClip(fileName: "pip.mov", sourceDuration: 8, end: 3)
        let overlay = CanvasOverlay(text: "자막", x: 0.5, y: 0.5,
                                    motion: [MotionPoint(time: 9, x: 0.2, y: 0.3)], visibleFrom: 8, visibleUntil: 10)
        let overlapping = CanvasOverlay(text: "유지", x: 0.5, y: 0.5, visibleFrom: 3, visibleUntil: 9)
        var project = EditProject(name: "동기화", clips: [], musicStart: 9,
                                  overlays: [overlay, overlapping], videoLayers: [VideoLayer(clip: pipClip, start: 8)])
        project.cues = [AudioCue(file: "a.m4a", label: "음악", start: 7), AudioCue(file: "b.m4a", label: "효과", start: 3)]
        project.shiftLayers(afterRemoving: 4..<7)
        XCTAssertEqual(project.musicStart, 6)
        XCTAssertEqual(project.cues?[0].start, 4)
        XCTAssertEqual(project.cues?[1].start, 3)
        XCTAssertEqual(project.videoLayers?[0].start, 5)
        XCTAssertEqual(project.overlays?[0].visibleFrom, 5)
        XCTAssertEqual(project.overlays?[0].visibleUntil, 7)
        XCTAssertEqual(try XCTUnwrap(project.overlays?[0].motion?.first).time, 6)
        XCTAssertEqual(project.overlays?[1].visibleFrom, 3)
        XCTAssertEqual(project.overlays?[1].visibleUntil, 6)
    }

    func testMovingFollowingLayersKeepsRelativeTimes() throws {
        let overlay = CanvasOverlay(text: "자막", x: 0.5, y: 0.5, motion: [MotionPoint(time: 9, x: 0, y: 0)], visibleFrom: 8, visibleUntil: 10)
        var project = EditProject(name: "길이 변경", clips: [], musicStart: 8, overlays: [overlay])
        project.cues = [AudioCue(file: "a.m4a", label: "음성", start: 8)]
        project.shiftLayers(startingAt: 8, by: 2)
        XCTAssertEqual(project.musicStart, 10)
        XCTAssertEqual(project.cues?.first?.start, 10)
        XCTAssertEqual(project.overlays?.first?.visibleUntil, 12)
        XCTAssertEqual(try XCTUnwrap(project.overlays?.first?.motion?.first).time, 11)
    }

    func testLayerTimingMovesWithoutChangingLength() {
        XCTAssertEqual(TimelineMath.moved(start: 3, length: 4, delta: 20, duration: 10), 6)
        XCTAssertEqual(TimelineMath.moved(start: 3, length: 4, delta: -20, duration: 10), 0)
        XCTAssertEqual(TimelineMath.moved(start: 3, length: 4, delta: 1.5, duration: 10), 4.5)
    }

    func testLayerTrimCannotCrossOppositeEdge() {
        let left = TimelineMath.trimmed(start: 2, end: 5, delta: 10, leading: true, duration: 8)
        XCTAssertEqual(left.lowerBound, 4.9, accuracy: 0.001)
        XCTAssertEqual(left.upperBound, 5, accuracy: 0.001)
        let right = TimelineMath.trimmed(start: 2, end: 5, delta: 10, leading: false, duration: 8)
        XCTAssertEqual(right.upperBound, 8, accuracy: 0.001)
    }

    func testMainClipSpeedDraftOnlyAppliesOnConfirmationAndRestoresSourceRange() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 4, end: 4)
        var edited = EditClip(fileName: "edited.mov", sourceDuration: 20, start: 2, end: 16.76)
        edited.visualEffect = "shake"
        edited.effectStart = 2
        edited.effectEnd = 6
        edited.additionalEffects = [ClipEffect(kind: "zoom", start: 4, end: 8)]
        let last = EditClip(fileName: "last.mov", sourceDuration: 10, end: 10)
        let boundary = first.duration + edited.duration
        let music = AudioCue(file: "music.m4a", label: "Music", start: boundary + 1, kind: "music")
        let detached = AudioCue(file: "detached.m4a", label: "Detached", start: boundary + 2, kind: "originalDetached")
        var project = EditProject(name: "Speed", clips: [first, edited, last], cues: [music, detached])
        var draft = MainClipSpeedDraft(clip: edited)

        draft.selectRate(2)
        XCTAssertEqual(draft.proposedDuration, 7.38, accuracy: 0.001)
        XCTAssertEqual(project.clips, [first, edited, last])
        XCTAssertEqual(project.cues, [music, detached])
        draft.selectRate(1)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.proposedDuration, 14.76, accuracy: 0.001)
        XCTAssertFalse(project.applyMainClipSpeed(draft))

        draft.selectRate(2)
        XCTAssertTrue(project.applyMainClipSpeed(draft))
        XCTAssertEqual(project.clips[1].duration, 7.38, accuracy: 0.001)
        XCTAssertEqual(project.clips[1].start, edited.start)
        XCTAssertEqual(project.clips[1].end, edited.end)
        XCTAssertEqual(project.clips[1].sourceDuration, edited.sourceDuration)
        XCTAssertEqual(project.clips[1].effectStart, 1)
        XCTAssertEqual(project.clips[1].effectEnd, 3)
        XCTAssertEqual(project.clips[1].additionalEffects?.first?.start, 2)
        XCTAssertEqual(project.clips[1].additionalEffects?.first?.end, 4)
        XCTAssertEqual(try XCTUnwrap(project.cues?.first?.start), music.start - 7.38, accuracy: 0.001)
        XCTAssertEqual(project.cues?.last, detached)
        XCTAssertEqual(project.linkedOriginalAudioCues[1].speed, 2)
        XCTAssertEqual(project.linkedOriginalAudioCues[1].id, edited.id)
        XCTAssertEqual(project.linkedOriginalAudioCues[2].start, first.duration + 7.38, accuracy: 0.001)
        XCTAssertFalse(project.applyMainClipSpeed(draft))

        var restore = MainClipSpeedDraft(clip: project.clips[1])
        restore.selectRate(1)
        XCTAssertTrue(project.applyMainClipSpeed(restore))
        XCTAssertEqual(project.clips[1], edited)
        XCTAssertEqual(try XCTUnwrap(project.cues?.first?.start), music.start, accuracy: 0.001)
        XCTAssertEqual(project.cues?.last, detached)
        XCTAssertEqual(project.duration, first.duration + 14.76 + last.duration, accuracy: 0.001)
    }

    func testMainClipSpeedSliderMapsAbsoluteTouchToStableRateSteps() {
        let bounds = MainClipSpeedDraft.allowedRates
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: -0.1), bounds.lowerBound)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 0), 0.25)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 1), 10)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 1.1), bounds.upperBound)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 0.5), 2, accuracy: 0.000001)
        for tick in 0...195 {
            let rate = (Double(tick) + 5) / 20
            let position = MainClipSpeedDraft.normalizedPosition(forRate: rate)
            XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: position), rate, accuracy: 0.000001)
        }

        let clip = EditClip(fileName: "video.mov", sourceDuration: 14.76, end: 14.76)
        var project = EditProject(name: "Speed slider", clips: [clip])
        var draft = MainClipSpeedDraft(clip: clip)
        for position in [0.0, 0.2, 0.56, 0.95, 0.3, 1.0] {
            draft.selectRate(MainClipSpeedDraft.rate(atNormalizedPosition: position))
            XCTAssertEqual(project.clips[0], clip)
        }
        XCTAssertEqual(draft.proposedDuration, 1.476, accuracy: 0.000001)
        XCTAssertTrue(project.applyMainClipSpeed(draft))
        XCTAssertEqual(project.clips[0].duration, 1.476, accuracy: 0.000001)
        let linked = project.clips[0].linkedOriginalCue(at: 0, laneID: UUID())
        XCTAssertEqual(linked?.speed, 10)
        var restored = MainClipSpeedDraft(clip: project.clips[0])
        restored.selectRate(MainClipSpeedDraft.rate(atNormalizedPosition: MainClipSpeedDraft.normalizedPosition(forRate: 1)))
        XCTAssertTrue(project.applyMainClipSpeed(restored))
        XCTAssertEqual(project.clips[0], clip)
    }

    func testMainClipSpeedDraftClampsRatesAndRejectsStaleClip() {
        let clip = EditClip(fileName: "video.mov", sourceDuration: 8, end: 8)
        var draft = MainClipSpeedDraft(clip: clip)
        draft.selectRate(11)
        XCTAssertEqual(draft.rate, 10)
        draft.selectRate(0.01)
        XCTAssertEqual(draft.rate, 0.25)
        draft.selectRate(.infinity)
        XCTAssertEqual(draft.rate, 0.25)
        var project = EditProject(name: "Stale", clips: [clip])
        project.clips[0].end = 5
        XCTAssertFalse(project.applyMainClipSpeed(draft))
        XCTAssertEqual(project.clips[0].end, 5)
        XCTAssertEqual(project.clips[0].speed, 1)
    }

    func testClipDurationUsesPlaybackSpeed() {
        let fastClip = EditClip(fileName: "fast.mov", sourceDuration: 10, end: 10, speed: 2)
        let slowClip = EditClip(fileName: "slow.mov", sourceDuration: 10, end: 10, speed: 0.5)

        XCTAssertEqual(fastClip.duration, 5, accuracy: 0.001)
        XCTAssertEqual(slowClip.duration, 20, accuracy: 0.001)
    }

    func testClipDurationClampsUnsupportedSpeedValues() {
        let tooFast = EditClip(fileName: "fast.mov", sourceDuration: 10, end: 10, speed: 20)
        let tooSlow = EditClip(fileName: "slow.mov", sourceDuration: 10, end: 10, speed: 0.01)

        XCTAssertEqual(tooFast.duration, 5, accuracy: 0.001)
        XCTAssertEqual(tooSlow.duration, 40, accuracy: 0.001)
    }

    func testProjectDurationSumsSpeedAdjustedClips() {
        let project = EditProject(name: "검증", clips: [
            EditClip(fileName: "a.mov", sourceDuration: 8, end: 8),
            EditClip(fileName: "b.mov", sourceDuration: 6, end: 6, speed: 2)
        ])

        XCTAssertEqual(project.duration, 11, accuracy: 0.001)
    }
    func testSpeedCurveMapsTrimmedSourceToContinuousOutput() {
        let curve = SpeedCurve(rates:[0.5,1,3,1,0.5])
        let segments = curve.segments(from:2,to:12)
        XCTAssertEqual(segments.count,80)
        XCTAssertEqual(segments.first?.sourceStart,2)
        XCTAssertEqual(segments.last?.sourceEnd,12)
        XCTAssertEqual(curve.rate(at:0.5),3,accuracy:0.000001)
        for (a,b) in zip(segments,segments.dropFirst()) {
            XCTAssertEqual(a.sourceEnd,b.sourceStart,accuracy:0.000001)
            XCTAssertEqual(a.outputStart+a.length,b.outputStart,accuracy:0.000001)
        }
        XCTAssertEqual(SpeedCurve.outputTime(2,segments:segments),0,accuracy:0.000001)
        XCTAssertEqual(SpeedCurve.outputTime(12,segments:segments),curve.duration(from:2,to:12),accuracy:0.000001)
        XCTAssertEqual(SpeedCurve(rates:[2,2,2,2,2]).duration(from:2,to:12),5,accuracy:0.000001)
    }

    @MainActor
    func testDuplicateAndFreezePreserveDecodedFrameOrientation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "orientation", clips: [], canvas: "1:1")
        let url = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        }
        let length = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: url, duration: 1)
        let clip = EditClip(fileName: url.lastPathComponent, sourceDuration: length, end: length)
        let freezeURL = library.projectFile("freeze.mp4", projectID: project.id)
        _ = try await AdvancedMediaProcessor.shared.freeze(url: url, clip: clip, at: 0.5, duration: 0.5, output: freezeURL)

        func sample(_ image: CGImage, y: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: image.width / 2, y: y, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        func assertOrientation(_ image: CGImage) throws {
            let top = try sample(image, y: image.height / 4)
            let bottom = try sample(image, y: image.height * 3 / 4)
            XCTAssertGreaterThan(top[0], 150)
            XCTAssertLessThan(top[2], 100)
            XCTAssertGreaterThan(bottom[2], 150)
            XCTAssertLessThan(bottom[0], 100)
        }

        for file in [url, freezeURL] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            let (frame, _) = try await generator.image(at: CMTime(seconds: 0.2, preferredTimescale: 600))
            try assertOrientation(frame)
        }
        project.clips = [clip]
        _ = try XCTUnwrap(project.duplicateMainClip(id: clip.id))
        for custom in [false, true] {
            let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: custom)
            let tracks = try await result.composition.loadTracks(withMediaType: .video)
            XCTAssertEqual(tracks.count, 2)
            let generator = AVAssetImageGenerator(asset: result.composition)
            generator.videoComposition = result.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for seconds in [length - 1.0 / 30, length, length + 1.0 / 30, length + 0.5] {
                let (image, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
                try assertOrientation(image)
            }
        }
    }

    @MainActor
    func testAdvancedMediaGeneratesReadableDerivedClips() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let original = directory.appendingPathComponent("source.mp4")
        let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x:0,y:0,width:64,height:36))
        }
        let length = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:original,duration:1)
        let clip = EditClip(fileName:"source.mp4",sourceDuration:length,end:length)
        let processor = AdvancedMediaProcessor.shared
        let curve = try await processor.speedCurve(url:original,clip:clip,curve:SpeedCurve(rates:[2,2,2,2,2]),
            output:directory.appendingPathComponent("curve.mp4"))
        XCTAssertEqual(curve,0.5,accuracy:0.12)
        let reverse = try await processor.reverse(url:original,clip:clip,output:directory.appendingPathComponent("reverse.mp4")) { _ in }
        XCTAssertEqual(reverse,1,accuracy:0.12)
        let freeze = try await processor.freeze(url:original,clip:clip,at:0.5,duration:1.5,
            output:directory.appendingPathComponent("freeze.mp4"))
        XCTAssertEqual(freeze,1.5,accuracy:0.12)
    }


}
