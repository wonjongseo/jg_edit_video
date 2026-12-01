import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class LayersTests: XCTestCase {
    func testPIPSplitPreservesPlacementAndSourceTiming() throws {
        let clip = EditClip(fileName: "pip.mp4", sourceDuration: 10, start: 2, end: 8, speed: 2)
        var layer = VideoLayer(clip: clip, start: 1)
        layer.scaleMotion = [MotionPoint(time: 0, x: 1, y: 0), MotionPoint(time: 3, x: 2, y: 0)]
        let parts = try XCTUnwrap(layer.split(at: 2, projectDuration: 10, layoutIndex: 2))
        XCTAssertEqual(parts.0.id, layer.id)
        XCTAssertNotEqual(parts.1.id, layer.id)
        XCTAssertEqual(parts.0.clip.end, 4, accuracy: 0.001)
        XCTAssertEqual(parts.1.clip.start, 4, accuracy: 0.001)
        XCTAssertEqual(parts.1.start, 2, accuracy: 0.001)
        XCTAssertEqual(parts.0.layoutIndex, parts.1.layoutIndex)
        XCTAssertEqual(parts.0.scale(at: 2), parts.1.scale(at: 2), accuracy: 0.001)
    }

    @MainActor
    func testPIPScaleOverrideMatchesRebuiltCompositionPixels() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "PIP live scale", clips: [], canvas: "1:1")

        func writeClip(_ file: String, color: UIColor) async throws -> EditClip {
            let url = library.projectFile(file, projectID: project.id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
            }
            _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: url, duration: 1)
            return EditClip(fileName: file, sourceDuration: 1, end: 1)
        }

        let main = try await writeClip("main.mp4", color: .blue)
        let pipClip = try await writeClip("pip.mp4", color: .red)
        project.clips = [main]
        var layer = VideoLayer(clip: pipClip, start: 0)
        layer.x = 0.5; layer.y = 0.5; layer.scale = 1
        project.videoLayers = [layer]
        let original = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: true)
        let initial = try await EditorPausedFrameRenderer.shared.frame(asset: original.composition,
            videoComposition: original.videoComposition, time: 0.5)
        var draft = AdvancedVisualDraft(clip: pipClip, layer: layer)
        draft.layer?.setScale(2, at: 0.5)
        let updated = try XCTUnwrap(draft.layer)
        let live = try await EditorPausedFrameRenderer.shared.frame(asset: original.composition,
            videoComposition: original.videoComposition, time: 0.5, pipOverrides: [layer.id: updated], motionPreviewTime: 0.5)
        let committed = draft.applying(to: project)
        let rebuilt = try await CompositionBuilder.make(project: committed, library: library, quality: .p480, forceCustomVideoComposition: true)
        let final = try await EditorPausedFrameRenderer.shared.frame(asset: rebuilt.composition,
            videoComposition: rebuilt.videoComposition, time: 0.5)
        func pixel(_ image: CGImage) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: Int(Double(image.width) * 0.69), y: image.height / 2, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        let before = try pixel(initial), during = try pixel(live), after = try pixel(final)
        XCTAssertGreaterThan(before[2], before[0])
        XCTAssertGreaterThan(during[0], during[2])
        XCTAssertGreaterThan(after[0], after[2])
        XCTAssertEqual(project.videoLayers?.first?.scale, 1)
        XCTAssertEqual(committed.videoLayers?.first?.scale, 2)
    }

    func testHorizontalOverlayAndVideoLayerMovePreserveAnimationTiming() {
        let point = MotionPoint(time: 3, x: 0.4, y: 0.6)
        var item = CanvasOverlay(text: "텍스트", x: 0.5, y: 0.5)
        item.visibleFrom = 2; item.visibleUntil = 6
        item.motion = [point]; item.scaleMotion = [point]; item.rotationMotion = [point]; item.opacityMotion = [point]
        item.move(to: 6...10, from: 2)
        XCTAssertEqual(item.interval(duration: 15), 6...10)
        XCTAssertEqual(item.motion?.first?.time, 7)
        XCTAssertEqual(item.scaleMotion?.first?.time, 7)
        XCTAssertEqual(item.rotationMotion?.first?.time, 7)
        XCTAssertEqual(item.opacityMotion?.first?.time, 7)
        XCTAssertEqual(item.motion?.first?.x, point.x)

        let clip = EditClip(fileName: "pip.mov", sourceDuration: 12, start: 1, end: 9, speed: 2)
        var layer = VideoLayer(clip: clip, start: 2, motion: [point])
        layer.move(to: 6...10)
        XCTAssertEqual(layer.start, 6)
        XCTAssertEqual(layer.clip, clip)
        XCTAssertEqual(layer.motion, [point])
        // 영상 끝에 잘렸던 레이어는 화면에 보이던 길이로 이동합니다.
        layer.start = 8
        layer.move(to: 2...4)
        XCTAssertEqual(layer.clip.duration, 2, accuracy: 0.000001)
        XCTAssertEqual(layer.clip.start, clip.start)
        XCTAssertEqual(layer.motion, [point])
    }

    func testLegacyVideoLayerDecodesWithoutLayoutIndex() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 4, end: 4)
        let original = VideoLayer(clip: clip, start: 1)
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(VideoLayer.self, from: encoded)
        XCTAssertNil(decoded.layoutIndex)
        XCTAssertEqual(decoded.defaultPosition(index: 1, in: CGSize(width: 100, height: 100), size: CGSize(width: 20, height: 20)),
                       original.defaultPosition(index: 1, in: CGSize(width: 100, height: 100), size: CGSize(width: 20, height: 20)))
    }
    func testRemovingRangeSplitsPIPAndKeepsOtherLayerPlacement() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 20, end: 12, speed: 2)
        let layer = VideoLayer(clip: clip, start: 2, motion: [MotionPoint(time: 0, x: 0, y: 0), MotionPoint(time: 6, x: 1, y: 0)])
        var otherClip = clip
        otherClip.id = UUID()
        let other = VideoLayer(clip: otherClip, start: 8)
        var project = EditProject(name: "PIP", clips: [], videoLayers: [layer, other])
        let canvas = CGSize(width: 720, height: 1280)
        let size = CGSize(width: 200, height: 200)
        let originalPosition = other.defaultPosition(index: 1, in: canvas, size: size)
        project.shiftLayers(afterRemoving: 4..<6)
        let layers = try XCTUnwrap(project.videoLayers)
        XCTAssertEqual(layers.count, 3)
        XCTAssertEqual(layers[0].start, 2)
        XCTAssertEqual(layers[0].clip.end, 4)
        XCTAssertEqual(layers[1].start, 4)
        XCTAssertEqual(layers[1].clip.start, 8)
        XCTAssertNotEqual(layers[0].id, layers[1].id)
        XCTAssertEqual(try XCTUnwrap(layers[1].motion?.first).x, 4.0 / 6, accuracy: 0.001)
        XCTAssertEqual(layers[2].start, 6)
        XCTAssertEqual(layers[2].defaultPosition(index: 2, in: canvas, size: size), originalPosition)
    }
    func testRemovingRangeShortensPIPThatEndsInsideIt() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 10, end: 4)
        var project = EditProject(name: "PIP 동기화", clips: [], videoLayers: [VideoLayer(clip: clip, start: 2)])
        project.shiftLayers(afterRemoving: 4..<7)
        let result = try XCTUnwrap(project.videoLayers?.first)
        XCTAssertEqual(result.start, 2)
        XCTAssertEqual(result.clip.end, 2)
    }

    func testLayerPlacementUsesNormalizedPosition() {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 6, end: 6)
        let pip = VideoLayer(clip: clip, start: 1, x: 0.4, y: 0.6, scale: 2)
        let canvas = CGSize(width: 1080, height: 1920)
        let size = pip.fittedSize(in: canvas, source: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(size.width, 626.4, accuracy: 0.001)
        XCTAssertEqual(size.height, 352.35, accuracy: 0.001)
        let position = pip.position(index: 0, in: canvas, size: size, at: 2)
        XCTAssertEqual(position.x, 0.4, accuracy: 0.001)
        XCTAssertEqual(position.y, 0.6, accuracy: 0.001)
    }

    func testAdvancedVisualSettingsRoundTripAndCancelDoesNotChangeProject() throws {
        let clip = EditClip(fileName:"source.mp4",sourceDuration:3,end:3)
        let project = EditProject(name:"visual",clips:[clip])
        var draft = AdvancedVisualDraft(clip:clip)
        draft.mask = AdvancedMask(shape:"star",scale:0.8,feather:0.07)
        draft.chroma = AdvancedChroma(red:0,green:0,blue:1)
        draft.clip.automaticCutout = "person"
        draft.animate(.zoomIn,seconds:0.8)
        XCTAssertTrue(draft.hasChanges)
        XCTAssertNil(project.clips[0].advancedMask)
        let result = draft.applying(to:project)
        let decoded = try JSONDecoder().decode(EditClip.self,from:JSONEncoder().encode(result.clips[0]))
        XCTAssertEqual(decoded,result.clips[0])
        XCTAssertNotNil(decoded.mainMotion)
        XCTAssertEqual(decoded.advancedMask?.shape,"star")
        XCTAssertEqual(decoded.automaticCutout,"person")
        XCTAssertLessThan(decoded.advancedChroma?.alphaAndColor(red:0,green:0,blue:1).3 ?? 1,0.001)
        draft.disableChroma()
        draft.mask = AdvancedMask(shape:"none")
        XCTAssertNil(draft.clip.advancedMask)
        XCTAssertNil(draft.clip.advancedChroma)
        XCTAssertEqual(AdvancedBlendMode.options.count,16)
    }

    @MainActor
    func testAdvancedMaskAndChromaAffectActualCompositionPixels() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"advanced pixels",clips:[],canvas:"1:1")
        let url = library.projectFile("source.mp4",projectID:project.id)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let image = UIGraphicsImageRenderer(size:CGSize(width:48,height:48)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x:0,y:0,width:48,height:48))
        }
        _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:url,duration:1)
        var clip = EditClip(fileName:url.lastPathComponent,sourceDuration:1,end:1)
        clip.backdrop = "solid_00FF00"
        clip.advancedMask = AdvancedMask(shape:"ellipse",scale:0.6)
        project.clips = [clip]
        func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to:CGRect(x:x,y:y,width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(crop,in:CGRect(x:0,y:0,width:1,height:1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        let masked = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        let frame = try await EditorPausedFrameRenderer.shared.frame(asset:masked.composition,videoComposition:masked.videoComposition,time:0.5)
        let center = try pixel(frame,x:frame.width/2,y:frame.height/2)
        let corner = try pixel(frame,x:5,y:5)
        XCTAssertGreaterThan(center[0],center[1])
        XCTAssertGreaterThan(corner[1],corner[0])
        clip.advancedMask = nil
        clip.advancedChroma = AdvancedChroma(red:1,green:0,blue:0)
        project.clips = [clip]
        let keyed = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        let keyedFrame = try await EditorPausedFrameRenderer.shared.frame(asset:keyed.composition,videoComposition:keyed.videoComposition,time:0.5)
        let keyedCenter = try pixel(keyedFrame,x:keyedFrame.width/2,y:keyedFrame.height/2)
        XCTAssertGreaterThan(keyedCenter[1],keyedCenter[0])
    }

}
