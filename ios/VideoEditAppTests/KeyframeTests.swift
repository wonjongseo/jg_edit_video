import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class KeyframeTests: XCTestCase {
    func testMainVideoAdjustmentDraftPreservesMotionChannels() {
        var clip = EditClip(fileName: "main.mp4", sourceDuration: 8, start: 2, end: 6, speed: 2)
        clip.mainMotion = VisualMotionTracks(scale: [MotionPoint(time: 2, x: 1, y: 0), MotionPoint(time: 6, x: 2, y: 0)])
        var draft = AdvancedVisualDraft(clip: clip)
        draft.setAdjustmentScale(2, at: 0.5)
        draft.setAdjustmentPosition(CGPoint(x: 0.7, y: 0.3), at: 0.5)
        draft.setAdjustmentOpacity(0.5, at: 0.5)
        XCTAssertEqual(draft.adjustmentScale(at: 0.5), 2, accuracy: 0.001)
        XCTAssertEqual(Double(draft.adjustmentPosition(at: 0.5).x), 0.7, accuracy: 0.001)
        XCTAssertEqual(draft.adjustmentOpacity(at: 0.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(draft.clip.mainMotion?.scale?.map(\.time), [2, 6])
        XCTAssertEqual(clip.visualMotion(at: 0.5).opacity, 1)
        XCTAssertEqual(AdvancedVisualDraft(clip: clip).adjustmentVolume, 1)
        XCTAssertEqual(AdvancedVisualDraft(clip: clip, layer: VideoLayer(clip: clip, start: 0)).adjustmentVolume, 0)
    }

    func testInlineMotionPresetPreservesOtherChannelsAndTrimmedKeys() {
        let target = VisualMotionTarget.main(UUID())
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time:0,x:0.2,y:0.3),MotionPoint(time:4,x:0.8,y:0.9)]
        tracks.scale = [MotionPoint(time:0,x:1,y:0),MotionPoint(time:8,x:2,y:0)]
        tracks.rotation = [MotionPoint(time:4,x:30,y:0)]
        tracks.opacity = [MotionPoint(time:4,x:0.5,y:0)]
        var draft = VisualMotionDraft(target:target,label:"영상",timelineStart:4,duration:2,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:tracks,panRange:VisualPanRange(start:2,end:5))
        XCTAssertTrue(draft.hasPositionScaleKeys)
        for preset in VisualMotionPreset.allCases {
            XCTAssertTrue(draft.applyPreset(preset))
            XCTAssertEqual(draft.tracks.rotation,tracks.rotation)
            XCTAssertEqual(draft.tracks.opacity,tracks.opacity)
            XCTAssertEqual(draft.tracks.position?.first,tracks.position?.first)
            XCTAssertEqual(draft.tracks.scale?.last,tracks.scale?.last)
            XCTAssertEqual(draft.times,[2,4,6])
            XCTAssertNil(draft.panRange)
            let (first,last) = preset.endpoints
            XCTAssertEqual(draft.value(at:4).scale,first.scale,accuracy:0.0001)
            XCTAssertEqual(draft.value(at:6).scale,last.scale,accuracy:0.0001)
            XCTAssertEqual(draft.value(at:4).position,first.position)
            XCTAssertEqual(draft.value(at:6).position,last.position)
        }
        var overlay = VisualMotionDraft(target:.overlay(UUID()),label:"스티커",timelineStart:0,duration:2,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertFalse(overlay.applyPreset(.zoomIn))
        XCTAssertFalse(overlay.hasChanges)
    }

    func testVisualMotionUsesSourceTimeThroughClipTrimSpeedAndSplit() throws {
        let fallback = VisualMotionValue()
        var tracks = VisualMotionTracks()
        tracks.set(.scale,time:1,point:CGPoint(x:1,y:0),anchor:1,initial:CGPoint(x:1,y:0))
        tracks.set(.scale,time:5,point:CGPoint(x:3,y:0),anchor:1,initial:CGPoint(x:1,y:0))
        var clip = EditClip(fileName:"motion.mp4",sourceDuration:8,start:1,end:7)
        clip.mainMotion = tracks
        XCTAssertEqual(clip.visualMotion(at:2).scale,2,accuracy:0.000001)
        var trimmed = clip; trimmed.start = 3
        XCTAssertEqual(trimmed.visualMotion(at:0).scale,2,accuracy:0.000001)
        trimmed.speed = 2
        XCTAssertEqual(trimmed.visualMotion(at:0.5).scale,2.5,accuracy:0.000001)
        var left = clip; left.end = 3
        var right = clip; right.id = UUID(); right.start = 3
        XCTAssertEqual(left.visualMotion(at:left.duration),right.visualMotion(at:0))
        XCTAssertEqual(PreviewClipOptimizer.coalesced([left,right]).count,2)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self,from:JSONEncoder().encode(clip)),clip)
        var legacy = clip; legacy.mainMotion = nil
        XCTAssertEqual(legacy.visualMotion(at:2),fallback)
    }

    func testKeyframeWorkspaceChannelSelectionAndCollisionAreAtomic() {
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time:0,x:0.2,y:0.3),MotionPoint(time:2,x:0.8,y:0.9)]
        tracks.scale = [MotionPoint(time:0,x:1,y:0),MotionPoint(time:2,x:2,y:0)]
        let selected: Set<MotionKeyReference> = [.init(channel:.position,time:0)]
        let old = tracks
        XCTAssertFalse(tracks.moveSelection(selected,delta:2,in:0...4))
        XCTAssertEqual(tracks,old)
        XCTAssertFalse(tracks.moveSelection(selected,delta:-1,in:0...4))
        XCTAssertTrue(tracks.moveSelection(selected,delta:1,in:0...4))
        XCTAssertEqual(tracks.position?.map(\.time),[1,2])
        XCTAssertEqual(tracks.scale,old.scale)
        tracks.remove(.position,at:1)
        XCTAssertEqual(tracks.position?.map(\.time),[2])
        XCTAssertEqual(tracks.scale,old.scale)
    }

    func testKeyframeWorkspaceBezierSpatialAndLegacyCurves() throws {
        XCTAssertEqual(MotionInterpolation.progress("linear",at:0.25),0.25,accuracy:0.00001)
        XCTAssertEqual(MotionInterpolation.progress("hold",at:0.99),0)
        let custom = MotionInterpolation.bezier(0.25,0.25,0.75,0.75)
        XCTAssertEqual(MotionInterpolation.progress(custom,at:0.35),0.35,accuracy:0.00001)
        for curve in ["bounce","elastic","overshoot",custom] {
            XCTAssertEqual(MotionInterpolation.progress(curve,at:0),0)
            XCTAssertEqual(MotionInterpolation.progress(curve,at:1),1)
        }
        let a = MotionPoint(time:0,x:0,y:0,easing:"linear|0.5")
        let b = MotionPoint(time:2,x:1,y:0)
        let mid = MotionPoint.position([a,b],at:1,fallback:.zero)
        XCTAssertEqual(mid.x,0.5,accuracy:0.00001)
        XCTAssertEqual(mid.y,0.25,accuracy:0.00001)
        let restored = try JSONDecoder().decode(MotionPoint.self,from:JSONEncoder().encode(a))
        XCTAssertEqual(restored,a)
    }

    func testKeyframeWorkspaceClipboardRateReverseAndRejectedPaste() throws {
        var source = VisualMotionTracks()
        source.scale = [MotionPoint(time:2,x:1,y:0,easing:"easeIn"),MotionPoint(time:6,x:2,y:0)]
        let selected: Set<MotionKeyReference> = [.init(channel:.scale,time:2),.init(channel:.scale,time:6)]
        let clipboard = try XCTUnwrap(MotionKeyClipboard(tracks:source,selection:selected,rate:2))
        XCTAssertEqual(clipboard.duration,2)
        var destination = VisualMotionTracks()
        XCTAssertNotNil(destination.paste(clipboard.reversed(),at:1,rate:0.5,in:0...4,allowed:[.scale]))
        XCTAssertEqual(destination.scale?.map(\.time),[1,2])
        XCTAssertEqual(destination.scale?.first?.x,2)
        XCTAssertEqual(destination.value(at:1.5,fallback:VisualMotionValue()).scale,1.25,accuracy:0.00001)
        let old = destination
        XCTAssertNil(destination.paste(clipboard,at:1,rate:1,in:0...4,allowed:[.scale]))
        XCTAssertEqual(destination,old)
        XCTAssertNil(destination.paste(clipboard,at:0,rate:1,in:0...4,allowed:[.opacity]))
    }

    func testKeyframeWorkspaceFrameSnapAndAnimatedColorRoundTrip() throws {
        var clip = EditClip(fileName:"main",sourceDuration:10,start:2,end:8,speed:2)
        clip.brightness = -0.1
        var tracks = VisualMotionTracks()
        tracks.set(.brightness,time:2,point:CGPoint(x:-0.1,y:0),anchor:2,initial:CGPoint(x:-0.1,y:0))
        tracks.set(.brightness,time:6,point:CGPoint(x:0.3,y:0),anchor:2,initial:CGPoint(x:-0.1,y:0))
        clip.mainMotion = tracks
        XCTAssertEqual(try XCTUnwrap(clip.animatedColor(at:1).brightness),0.1,accuracy:0.00001)
        XCTAssertEqual(clip.brightness,-0.1)
        var trimmed = clip; trimmed.start = 4
        XCTAssertEqual(try XCTUnwrap(trimmed.animatedColor(at:0).brightness),0.1,accuracy:0.00001)
        let restored = try JSONDecoder().decode(EditClip.self,from:JSONEncoder().encode(clip))
        XCTAssertEqual(restored,clip)
        let draft = VisualMotionDraft(target:.main(clip.id),label:"main",timelineStart:1,duration:3,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:tracks)
        XCTAssertEqual(draft.snappedStorageTime(1.043,frameDuration:1.0/24),2+2.0/24,accuracy:0.00001)
        XCTAssertEqual(draft.snappedStorageTime(4,frameDuration:1.0/24),8,accuracy:0.00001)
    }

    func testVisualMotionChannelsHoldMoveCopyAndPanRange() throws {
        var tracks = VisualMotionTracks()
        tracks.set(.rotation,time:0,point:CGPoint(x:0,y:0),anchor:0,initial:.zero)
        tracks.set(.rotation,time:2,point:CGPoint(x:90,y:0),anchor:0,initial:.zero)
        tracks.setEasing("hold",at:0)
        XCTAssertEqual(tracks.value(at:1,fallback:VisualMotionValue()).rotation,0)
        XCTAssertEqual(tracks.value(at:2,fallback:VisualMotionValue()).rotation,90)
        let oldRotation = tracks.rotation
        tracks.replacePan(start:1,end:3,first:VisualMotionValue(),
            last:VisualMotionValue(position:CGPoint(x:0.25,y:0.6),scale:2),in:0...4)
        XCTAssertEqual(tracks.rotation,oldRotation)
        XCTAssertEqual(tracks.value(at:0.5,fallback:VisualMotionValue()).scale,1)
        XCTAssertEqual(tracks.value(at:2,fallback:VisualMotionValue()).scale,1.5,accuracy:0.001)
        XCTAssertEqual(tracks.value(at:3.5,fallback:VisualMotionValue()).scale,2)
        let before = tracks
        XCTAssertFalse(tracks.move(from:1,to:2,in:0...4))
        XCTAssertEqual(tracks,before)
        XCTAssertTrue(tracks.move(from:1,to:0.5,in:0...4))
        XCTAssertTrue(tracks.times(in:0...4).contains(0.5))
        XCTAssertFalse(tracks.times(in:0...4).contains(1))
        tracks.remove(at:0.5)
        XCTAssertFalse(tracks.times(in:0...4).contains(0.5))
        XCTAssertEqual(MainVisualMotion.panPosition(CGPoint(x:-4,y:4),scale:2),CGPoint(x:0,y:1))
    }

    func testMotionDraftCommitsOnlySelectedTargetAndRoundTrips() throws {
        let clip = EditClip(fileName:"main",sourceDuration:7,start:1,end:6,speed:2)
        let overlay = CanvasOverlay(text:"안녕",x:0.2,y:0.3)
        let pip = VideoLayer(clip:EditClip(fileName:"pip",sourceDuration:3,end:3),start:0.5)
        var project = EditProject(name:"motion",clips:[clip])
        project.overlays = [overlay]; project.videoLayers = [pip]
        var draft = VisualMotionDraft(target:.main(clip.id),label:"영상",timelineStart:0,duration:clip.duration,
            origin:clip.start,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.storageTime(1),3)
        XCTAssertEqual(draft.globalTime(3),1)
        draft.tracks.replacePan(start:2,end:4,first:VisualMotionValue(),last:VisualMotionValue(scale:2),in:draft.storageRange)
        draft.panRange = VisualPanRange(start:2,end:4)
        let updated = draft.applying(to:project)
        XCTAssertNil(project.clips[0].mainMotion)
        XCTAssertEqual(updated.clips[0].mainPanRange,draft.panRange)
        XCTAssertEqual(updated.canvasOverlays,[overlay])
        XCTAssertEqual(updated.videoLayers,[pip])
        XCTAssertEqual(updated.duration,project.duration)
        let roundTrip = try JSONDecoder().decode(EditProject.self,from:JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip.clips,updated.clips)

        var overlayDraft = VisualMotionDraft(target:.overlay(overlay.id),label:"텍스트",timelineStart:0,duration:2,origin:0,
            rate:1,fallback:VisualMotionValue(position:CGPoint(x:overlay.x,y:overlay.y)),tracks:overlay.visualTracks)
        overlayDraft.tracks.set(.position,time:1,point:CGPoint(x:0.8,y:0.9),anchor:0,initial:CGPoint(x:0.2,y:0.3))
        let afterOverlay = overlayDraft.applying(to:updated)
        XCTAssertEqual(afterOverlay.clips,updated.clips)
        XCTAssertEqual(afterOverlay.canvasOverlays[0].motion,overlayDraft.tracks.position)
        XCTAssertEqual(afterOverlay.videoLayers,updated.videoLayers)
        var pipDraft = VisualMotionDraft(target:.pip(pip.id),label:"PIP",timelineStart:0.5,duration:2,origin:0,
            rate:1,fallback:VisualMotionValue(),tracks:pip.visualTracks)
        pipDraft.tracks.set(.opacity,time:1,point:CGPoint(x:0.3,y:0),anchor:0,initial:CGPoint(x:1,y:0))
        let afterPIP = pipDraft.applying(to:afterOverlay)
        let newPIP = try XCTUnwrap(afterPIP.videoLayers?.first)
        XCTAssertEqual(newPIP.opacity(at:1.5),0.3,accuracy:0.001)
        XCTAssertEqual(afterPIP.canvasOverlays,afterOverlay.canvasOverlays)
    }

    @MainActor
    func testAnimatedColorPausedPreviewMatchesCommittedFrame() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"색상 키프레임",clips:[],canvas:"16:9")
        let file = library.projectFile("source.mp4",projectID:project.id)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        let image = UIGraphicsImageRenderer(size:CGSize(width:128,height:72)).image { ctx in
            UIColor(white:0.3,alpha:1).setFill()
            ctx.fill(CGRect(x:0,y:0,width:128,height:72))
        }
        _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:file)
        var clip = EditClip(fileName:file.lastPathComponent,sourceDuration:3,end:3)
        project.clips = [clip]
        let prepared = try await CompositionBuilder.make(project:project,library:library,quality:.p480,forceCustomVideoComposition:true)
        var keys = VisualMotionTracks()
        keys.set(.brightness,time:0,point:CGPoint(x:0,y:0),anchor:0,initial:.zero)
        keys.set(.brightness,time:2,point:CGPoint(x:0.3,y:0),anchor:0,initial:.zero)
        clip.mainMotion = keys
        project.clips = [clip]
        let committed = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        XCTAssertNotNil(committed.videoComposition.customVideoCompositorClass)
        let base = try await EditorPausedFrameRenderer.shared.frame(asset:prepared.composition,videoComposition:prepared.videoComposition,time:1)
        let draft = try await EditorPausedFrameRenderer.shared.frame(asset:prepared.composition,videoComposition:prepared.videoComposition,time:1,canvasOverrides:[clip.id:clip])
        let final = try await EditorPausedFrameRenderer.shared.frame(asset:committed.composition,videoComposition:committed.videoComposition,time:1)
        func red(_ frame: CGImage) throws -> UInt8 {
            let sample = try XCTUnwrap(frame.cropping(to:CGRect(x:CGFloat(frame.width/2),y:CGFloat(frame.height/2),width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(sample,in:CGRect(x:0,y:0,width:1,height:1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba[0]
        }
        XCTAssertGreaterThan(try red(draft),try red(base))
        XCTAssertEqual(try red(draft),try red(final))
    }

    func testMainMotionPreviewOverridesMatchCommittedRendering() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"팬 앤 줌",clips:[],canvas:"16:9")
        let file = library.projectFile("source.mp4",projectID:project.id)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        let image = UIGraphicsImageRenderer(size:CGSize(width:128,height:72)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x:0,y:0,width:64,height:72))
            UIColor.blue.setFill(); ctx.fill(CGRect(x:64,y:0,width:64,height:72))
        }
        _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:file)
        let original = EditClip(fileName:file.lastPathComponent,sourceDuration:3,end:3)
        project.clips = [original]
        let prepared = try await CompositionBuilder.make(project:project,library:library,quality:.p480,forceCustomVideoComposition:true)
        var clip = original; var tracks = VisualMotionTracks()
        tracks.replacePan(start:0,end:2,first:VisualMotionValue(),last:VisualMotionValue(position:CGPoint(x:0,y:0.5),scale:2),in:0...3)
        clip.mainMotion = tracks; project.clips = [clip]
        let committed = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        XCTAssertNotNil(committed.videoComposition.customVideoCompositorClass)
        let duration = try await committed.composition.load(.duration)
        XCTAssertEqual(duration.seconds,3,accuracy:0.05)
        let fast = try await EditorPausedFrameRenderer.shared.frame(asset:prepared.composition,videoComposition:prepared.videoComposition,time:2,canvasOverrides:[clip.id:clip])
        let rendered = try await EditorPausedFrameRenderer.shared.frame(asset:committed.composition,videoComposition:committed.videoComposition,time:2)
        func center(_ frame: CGImage) throws -> [UInt8] {
            let sample = try XCTUnwrap(frame.cropping(to:CGRect(x:CGFloat(frame.width/2),y:CGFloat(frame.height/2),width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1)); return true
            }
            XCTAssertTrue(ok); return rgba
        }
        let a = try center(fast), b = try center(rendered)
        XCTAssertGreaterThan(a[2],150)
        XCTAssertLessThan(a[0],70)
        XCTAssertEqual(a,b)
        // 내보내기/AVPlayer와 동일한 AVVideoComposition 경로도 확인합니다.
        let generator = AVAssetImageGenerator(asset:committed.composition)
        generator.videoComposition = committed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (frame,_) = try await generator.image(at:CMTime(seconds:2,preferredTimescale:600))
        XCTAssertGreaterThan(try center(frame)[2],150)
    }

    func testTimelineOverlayDraftKeepsAllKeyframesAndGIFInSyncWithCommit() {
        let points = [MotionPoint(time: 2, x: 0.4, y: 0.6), MotionPoint(time: 4, x: 0.8, y: 0.2)]
        let original = CanvasOverlay(text: nil, x: 0.5, y: 0.5, motion: points,
                                     scaleMotion: points, rotationMotion: points, opacityMotion: points,
                                     visibleFrom: 1, visibleUntil: 5, gifFile: "sample.gif")
        let preview = original.applyingTimelineRange(4...8, movingFrom: 1)
        var expected = original
        expected.move(to: 4...8, from: 1)
        XCTAssertEqual(preview, expected)
        XCTAssertEqual(preview.gifFile, original.gifFile)
        XCTAssertEqual(preview.motion?.map(\.time), [5, 7])
        XCTAssertEqual(preview.scaleMotion?.map(\.time), [5, 7])
        XCTAssertEqual(preview.rotationMotion?.map(\.time), [5, 7])
        XCTAssertEqual(preview.opacityMotion?.map(\.time), [5, 7])
        XCTAssertEqual(original.motion, points)
        XCTAssertEqual(original.interval(duration: 12), 1...5)

        // 트림은 표시 범위만 바꾸고 키프레임의 절대 시간은 유지합니다.
        let range = TimelineMath.trimmed(start: 1, end: 5, delta: -2, leading: false, duration: 12)
        let trimmed = original.applyingTimelineRange(range, movingFrom: nil)
        XCTAssertEqual(trimmed.interval(duration: 12), 1...3)
        XCTAssertEqual(trimmed.motion, points)
        XCTAssertEqual(trimmed.scaleMotion, points)
        XCTAssertEqual(trimmed.rotationMotion, points)
        XCTAssertEqual(trimmed.opacityMotion, points)
        XCTAssertEqual(trimmed.gifFile, original.gifFile)
    }

    func testAudioKeyframesStayAtSourceTimesAfterSplitAndTrim() throws {
        var cue = AudioCue(file: "a.m4a", label: "소리", start: 2, sourceStart: 4, length: 8, speed: 2)
        cue.setVolumePoint(at: 4, value: 0)
        cue.setVolumePoint(at: 12, value: 1)
        XCTAssertEqual(cue.volumeMultiplier(at: 8), 0.5, accuracy: 0.0001)
        let (_, right) = try XCTUnwrap(cue.split(at: 4, sourceEnd: 12))
        XCTAssertEqual(right.sourceStart, 8)
        XCTAssertEqual(right.volumeMultiplier(at: right.sourceStart), 0.5, accuracy: 0.0001)
        let trimmed = cue.trimmed(to: 3...6, leading: true, sourceEnd: 12)
        XCTAssertEqual(trimmed.sourceStart, 6)
        XCTAssertEqual(trimmed.volumeMultiplier(at: trimmed.sourceStart), 0.25, accuracy: 0.0001)
    }
    func testRemovingRangeTrimsOverlappingPIPAndRebasesMotion() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 20, end: 14, speed: 2)
        let layer = VideoLayer(clip: clip, start: 5, motion: [MotionPoint(time: 0, x: 0, y: 0), MotionPoint(time: 7, x: 1, y: 0)])
        var project = EditProject(name: "PIP 동기화", clips: [], videoLayers: [layer])
        project.shiftLayers(afterRemoving: 4..<7)
        let result = try XCTUnwrap(project.videoLayers?.first)
        XCTAssertEqual(result.start, 4)
        XCTAssertEqual(result.clip.start, 4)
        XCTAssertEqual(result.clip.end, 14)
        XCTAssertEqual(try XCTUnwrap(result.motion?.first).time, 0)
        XCTAssertEqual(try XCTUnwrap(result.motion?.first).x, 2.0 / 7, accuracy: 0.001)
        XCTAssertEqual(result.id, layer.id)
    }

    func testRemovingRangeRemapsOverlappingOverlayAndKeyframes() throws {
        let overlay = CanvasOverlay(text: "움직임", x: 0, y: 0,
                                    motion: [MotionPoint(time: 0, x: 0, y: 0), MotionPoint(time: 10, x: 1, y: 0)],
                                    visibleFrom: 2, visibleUntil: 9)
        var project = EditProject(name: "동기화", clips: [], overlays: [overlay])
        project.shiftLayers(afterRemoving: 4..<7)
        let edited = try XCTUnwrap(project.overlays?.first)
        XCTAssertEqual(edited.visibleFrom, 2)
        XCTAssertEqual(edited.visibleUntil, 6)
        XCTAssertEqual(MotionPoint.position(edited.motion, at: 4, fallback: .zero).x, 0.7, accuracy: 0.001)
        XCTAssertEqual(MotionPoint.position(edited.motion, at: 7, fallback: .zero).x, 1, accuracy: 0.001)
    }

    func testTimelineFadeAndKeyframesFollowTrimmedSourceAtChangedSpeed() throws {
        var cue = AudioCue(file: "a.m4a", label: "음악", start: 3, sourceStart: 4, length: 8,
                           speed: 2, fadeInDuration: 1, fadeOutDuration: 0.5)
        cue.setVolumePoint(at: 2, value: 0.2)
        cue.setVolumePoint(at: 6, value: 0.4)
        cue.setVolumePoint(at: 10, value: 0.8)
        cue.setVolumePoint(at: 13, value: 1)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 20, projectDuration: 20))
        let annotations = TimelineAudioAnnotations(cue: cue, range: range)
        XCTAssertEqual(annotations.fadeInFraction, 0.25, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeOutFraction, 0.125, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeLevel(at: 0.125), 0.5, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeLevel(at: 0.5), 1, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeLevel(at: 0.9375), 0.5, accuracy: 0.000001)
        XCTAssertEqual(annotations.keyframes, [TimelineAudioMarker(fraction: 0.25, value: 0.4),
                                               TimelineAudioMarker(fraction: 0.75, value: 0.8)])
    }

    func testTimelineKeyframeTapOnlyHitsVisibleDiamond() throws {
        var cue = AudioCue(file: "a.m4a", label: "음악", start: 3, sourceStart: 4, length: 8, speed: 2)
        cue.setVolumePoint(at: 4, value: 0.6)
        cue.setVolumePoint(at: 6, value: 0.4)
        cue.setVolumePoint(at: 10, value: 0.8)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 20, projectDuration: 20))
        let annotations = TimelineAudioAnnotations(cue: cue, range: range)
        let slice = try XCTUnwrap(TimelineAudioSlice.make(start: 3, end: 7, center: 5,
                                                         pixelsPerSecond: 50, viewportWidth: 100))
        let size = CGSize(width: 100, height: 56)
        let left = TimelineAudioMarker(fraction: 0.25, value: 0.4)
        let right = TimelineAudioMarker(fraction: 0.75, value: 0.8)
        let leftCenter = slice.markerCenter(left, in: size)
        let rightCenter = slice.markerCenter(right, in: size)
        XCTAssertEqual(leftCenter.x, 4, accuracy: 0.000001)
        XCTAssertEqual(rightCenter.x, 96, accuracy: 0.000001)
        XCTAssertEqual(annotations.keyframe(at: leftCenter, in: slice, size: size), left)
        XCTAssertEqual(annotations.keyframe(at: rightCenter, in: slice, size: size), right)
        // 같은 시간의 파형을 탭해도 다이아몬드에서 멀면 탐색하지 않습니다.
        XCTAssertNil(annotations.keyframe(at: CGPoint(x: leftCenter.x, y: 5), in: slice, size: size))
        XCTAssertNil(annotations.keyframe(at: CGPoint(x: 50, y: 28), in: slice, size: size))
        XCTAssertNil(annotations.keyframe(at: slice.markerCenter(TimelineAudioMarker(fraction: 0, value: 0.6), in: size),
                                         in: slice, size: size))
    }

    func testMotionInterpolationAndReplacingKeyAtSameFrame() {
        let a = MotionPoint.setting(nil, time: 1, position: CGPoint(x: 0.1, y: 0.8))
        let b = MotionPoint.setting(a, time: 3, position: CGPoint(x: 0.9, y: 0.2))
        let mid = MotionPoint.position(b, at: 2, fallback: .zero)
        XCTAssertEqual(mid.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(mid.y, 0.5, accuracy: 0.0001)
        XCTAssertEqual(MotionPoint.setting(b, time: 3.001, position: .zero).count, 2)
        XCTAssertEqual(MotionPoint.position(b, at: 8, fallback: .zero).x, 0.9, accuracy: 0.0001)
    }

    func testExtendedMotionAndAudioBalanceRoundTrip() throws {
        var item = CanvasOverlay(text: "motion", x: 0.5, y: 0.5)
        var tracks = item.visualTracks
        tracks[.scaleX] = [MotionPoint(time: 0, x: 1, y: 0), MotionPoint(time: 2, x: 3, y: 0)]
        tracks[.anchorY] = [MotionPoint(time: 0, x: 0.25, y: 0)]
        tracks[.textFillOpacity] = [MotionPoint(time: 0, x: 0.5, y: 0)]
        item.visualTracks = tracks
        let restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(restored.visualTracks, tracks)
        let value = restored.motionValue(at: 1)
        XCTAssertEqual(value.axisScale.width, 2, accuracy: 0.001)
        XCTAssertEqual(value.anchor.y, 0.25, accuracy: 0.001)
        XCTAssertEqual(value.scalar(.textFillOpacity), 0.5, accuracy: 0.001)
        var audio = AudioCue(file: "voice.caf", label: "voice", start: 0)
        audio.setBalancePoint(at: 0, value: -1)
        audio.setBalancePoint(at: 2, value: 1)
        let decoded = try JSONDecoder().decode(AudioCue.self, from: JSONEncoder().encode(audio))
        XCTAssertEqual(decoded.balance(at: 1), 0, accuracy: 0.001)
        let gains = AudioBalancePoint.gains(-0.5)
        XCTAssertEqual(gains.0, 1, accuracy: 0.001)
        XCTAssertEqual(gains.1, 0.5, accuracy: 0.001)
    }

    func testMotionChannelRejectsDuplicateTimesAndNonFinitePaste() {
        var tracks = VisualMotionTracks()
        tracks[.scale] = [MotionPoint(time: 0, x: 1, y: 0), MotionPoint(time: 0, x: 2, y: 0)]
        XCTAssertEqual(tracks[.scale]?.count, 1)
        XCTAssertEqual(tracks.value(at: 0, fallback: VisualMotionValue()).scale, 2, accuracy: 0.00001)
        let nested = String(repeating: "reverse:", count: 1000) + "easeIn"
        XCTAssertEqual(MotionInterpolation.progress(nested, at: 0.25), 0.0625, accuracy: 0.00001)
    }


}
