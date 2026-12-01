import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class CanvasTests: XCTestCase {
    func testCanvasPrecisionPositionPreservesOtherAxis() {
        var clip = EditClip(fileName: "main.mp4", sourceDuration: 5, start: 0, end: 5)
        clip.canvasX = 0; clip.canvasY = 1
        let source = CGSize(width: 1920, height: 1080)
        let canvas = CGSize(width: 720, height: 1280)
        let before = CanvasPlacement.center(source: source, canvas: canvas, clip: clip)
        CanvasPlacement.setCenter(&clip, x: 0.25, y: nil, current: before)
        let after = CanvasPlacement.center(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(after.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(after.y, before.y, accuracy: 0.001)
        XCTAssertNil(clip.canvasX); XCTAssertNil(clip.canvasY)
        CanvasPlacement.setCenter(&clip, x: nil, y: 0.75, current: after)
        XCTAssertEqual(clip.canvasCenterX, 0.25)
        XCTAssertEqual(clip.canvasCenterY, 0.75)
    }

    func testAllClipsScopeRotationAndCropPreserveOtherEdits() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        second.crop = ClipCrop(x: 0.1, y: 0.2, width: 0.4, height: 0.5)
        second.tintFilter = "warm"; second.volume = 0.4
        let clips = [first, second]
        var rotation = ClipRotationDraft(clip: first)
        XCTAssertFalse(rotation.allClips)
        rotation.clip.turnWithCrop(clockwise: true)
        XCTAssertEqual(rotation.applying(to: clips)[1], second)
        rotation.allClips = true
        var expected = second; expected.turnWithCrop(clockwise: true)
        XCTAssertEqual(rotation.applying(to: clips)[1], expected)
        XCTAssertEqual(clips[1], second)
        var crop = first; crop.crop = ClipCrop(x: 0.2, y: 0.1, width: 0.6, height: 0.7)
        let cropped = ClipCropScope.applying(original: first, edited: crop, allClips: true, to: clips)
        XCTAssertEqual(cropped[1].crop, crop.crop)
        XCTAssertEqual(cropped[1].fileName, second.fileName)
        XCTAssertEqual(cropped[1].duration, second.duration)
        XCTAssertEqual(cropped[1].tintFilter, second.tintFilter)
        XCTAssertEqual(cropped[1].volume, second.volume)
        XCTAssertEqual(ClipCropScope.applying(original: first, edited: crop, allClips: false, to: clips)[1], second)
    }

    func testCanvasCenterSnapIndependentAxesAndHysteresis() {
        let canvas = CGSize(width: 300, height: 600)
        let first = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.52, y: 0.4), canvas: canvas)
        XCTAssertEqual(first.point.x, 0.5)
        XCTAssertEqual(first.point.y, 0.4)
        XCTAssertTrue(first.axes.x)
        XCTAssertFalse(first.axes.y)
        let kept = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.54, y: 0.51), canvas: canvas, previous: first.axes)
        XCTAssertEqual(kept.point, CGPoint(x: 0.5, y: 0.5))
        XCTAssertTrue(kept.axes.x && kept.axes.y)
        let escaped = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.56, y: 0.53), canvas: canvas, previous: kept.axes)
        XCTAssertEqual(escaped.point, CGPoint(x: 0.56, y: 0.53))
        XCTAssertFalse(escaped.axes.x || escaped.axes.y)
        let bounded = CanvasCenterSnap.resolve(raw: CGPoint(x: -0.5, y: 1.5), canvas: canvas,
                                               inset: CGPoint(x: 0.15, y: 0.2))
        XCTAssertEqual(bounded.point, CGPoint(x: 0.15, y: 0.8))
        XCTAssertFalse(bounded.axes.x || bounded.axes.y)
        XCTAssertFalse(CanvasCenterSnap.resolve(raw: CGPoint(x: 0.5, y: 0.5), canvas: .zero).axes.x)
    }

    func testCanvasBackdropRoundTripAndValidation() throws {
        XCTAssertEqual(CanvasBackdrop.hex(" #f0ab12 "), "F0AB12")
        XCTAssertNil(CanvasBackdrop.hex("12#3456"))
        XCTAssertNil(CanvasBackdrop.hex("12345"))
        XCTAssertNil(CanvasBackdrop.hex("xyzxyz"))
        XCTAssertEqual(CanvasBackdrop.parse(nil), .solid("000000"))
        XCTAssertEqual(CanvasBackdrop.parse("black"), .solid("000000"))
        XCTAssertEqual(CanvasBackdrop.parse("blur"), .blur(0.5))
        XCTAssertEqual(CanvasBackdrop.parse("image"), .image)
        XCTAssertEqual(CanvasBackdrop.parse("gradient_sunset"), .gradient("FF7A5C", "8542AD", 315))
        XCTAssertEqual(CanvasBackdrop.parse("blur_nan"), .solid("000000"))
        XCTAssertEqual(CanvasBackdrop.parse("blur_8"), .blur(1))
        var styles = CanvasBackdrop.solids.map { CanvasBackdrop.solid($0.1) }
        styles.append(contentsOf: CanvasBackdrop.gradients.map { CanvasBackdrop.gradient($0.1, $0.2, 45) })
        styles.append(contentsOf: CanvasBackdrop.patterns.map { CanvasBackdrop.pattern($0.0) })
        styles.append(contentsOf: [.blur(0.35), .gradient("123456", "FEDCBA", 135), .image])
        for style in styles { XCTAssertEqual(CanvasBackdrop.parse(style.storage), style) }
        XCTAssertEqual(Set(CanvasBackdrop.solids.map { $0.1 }).count, 24)
        XCTAssertEqual(CanvasBackdrop.gradients.count, 12)
        XCTAssertEqual(CanvasBackdrop.patterns.count, 6)
    }

    func testCanvasScopePreservesOtherClipFieldsAndUnchangedPlacement() throws {
        var first = EditClip(fileName: "first.mp4", sourceDuration: 8, end: 8)
        first.visualEffect = "invert"; first.tintFilter = "warm"; first.canvasScale = 0.8
        var second = EditClip(fileName: "second.mp4", sourceDuration: 6, start: 1, end: 5, speed: 2)
        second.canvasScale = 1.3; second.canvasX = 0.2; second.volume = 0.25
        second.backdrop = "image"; second.backgroundFile = "original.jpg"
        let third = EditClip(fileName: "third.mp4", sourceDuration: 3, end: 3)
        let originals = [first, second, third]
        var draft = CanvasEditDraft(clip: first, ratio: "9:16")
        draft.ratio = "1:1"
        XCTAssertEqual(draft.applying(to: originals), originals)
        draft.clip.backdrop = CanvasBackdrop.solid("ABCDEF").storage
        draft.clip.backgroundFile = nil
        draft.additionalClipIDs = [second.id]
        let applied = draft.applying(to: originals)
        var expectedFirst = first; expectedFirst.backdrop = "solid_ABCDEF"
        var expectedSecond = second; expectedSecond.backdrop = "solid_ABCDEF"; expectedSecond.backgroundFile = nil
        XCTAssertEqual(applied, [expectedFirst, expectedSecond, third])
        XCTAssertEqual(originals[1], second)
        var scopeOnly = CanvasEditDraft(clip: first, ratio: nil)
        scopeOnly.copyPlacement = true; scopeOnly.allClips = true
        let copied = scopeOnly.applying(to: originals)
        XCTAssertEqual(copied[1].canvasScale, first.canvasScale)
        XCTAssertEqual(copied[1].backgroundFile, second.backgroundFile)
        draft.clip.canvasScale = 0.6; draft.clip.canvasCenterX = 0.25; draft.clip.canvasCenterY = 0.75
        draft.allClips = true
        let all = draft.applying(to: originals)
        XCTAssertTrue(all.allSatisfy { $0.canvasScale == 0.6 && $0.canvasCenterX == 0.25 && $0.canvasCenterY == 0.75 })
        XCTAssertEqual(all[1].speed, second.speed)
        XCTAssertEqual(all[1].volume, second.volume)
        XCTAssertEqual(all[0].visualEffect, first.visualEffect)
        XCTAssertEqual(all[0].tintFilter, first.tintFilter)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(all[0])), all[0])
        let legacy = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(first))
        XCTAssertNil(legacy.canvasCenterX); XCTAssertNil(legacy.canvasCenterY)
    }

    func testCanvasPlacementLegacyAlignmentAndNormalizedCenter() {
        var clip = EditClip(fileName: "a.mp4", sourceDuration: 4, end: 4)
        let source = CGSize(width: 160, height: 90), canvas = CGSize(width: 100, height: 100)
        clip.canvasX = 0; clip.canvasY = 1
        let legacy = CanvasPlacement.rect(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(legacy.minX, 0, accuracy: 0.001)
        XCTAssertEqual(legacy.maxY, 100, accuracy: 0.001)
        XCTAssertEqual(legacy.height, 56.25, accuracy: 0.001)
        clip.canvasCenterX = 0.75; clip.canvasCenterY = 0.25; clip.canvasScale = 0.5
        let moved = CanvasPlacement.rect(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(moved.midX, 75, accuracy: 0.001)
        XCTAssertEqual(moved.midY, 25, accuracy: 0.001)
        XCTAssertEqual(moved.width, 50, accuracy: 0.001)
        clip.canvasFill = true; clip.canvasScale = 1
        let filled = CanvasPlacement.rect(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(filled.height, 100, accuracy: 0.001)
        XCTAssertEqual(filled.midX, 75, accuracy: 0.001)
        XCTAssertEqual(filled.midY, 25, accuracy: 0.001)
        let a = EditClip(fileName: "same.mp4", sourceDuration: 8, start: 0, end: 4)
        var b = EditClip(fileName: "same.mp4", sourceDuration: 8, start: 4, end: 8)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([a,b]).count, 1)
        b.canvasCenterX = 0.25
        XCTAssertEqual(PreviewClipOptimizer.coalesced([a,b]).count, 2)
    }

    @MainActor
    func testCanvasFastPreviewMatchesCommittedComposition() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "캔버스 렌더링 검증", clips: [], canvas: "1:1")
        let file = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
        let original = EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3)
        project.clips = [original]
        let before = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: true)
        var draft = CanvasEditDraft(clip: original, ratio: project.canvas)
        draft.clip.backdrop = "solid_00FF00"
        draft.clip.canvasScale = 0.5
        draft.clip.canvasCenterX = 0.25; draft.clip.canvasCenterY = 0.75
        let edited = draft.applying(to: project.clips)
        let fast = try await EditorPausedFrameRenderer.shared.frame(asset: before.composition, videoComposition: before.videoComposition,
                                                                    time: 1, canvasOverrides: [original.id: edited[0]])
        project.clips = edited
        let committed = try await CompositionBuilder.make(project: project, library: library, quality: .p480)
        let normal = try await EditorPausedFrameRenderer.shared.frame(asset: committed.composition, videoComposition: committed.videoComposition, time: 1)
        XCTAssertEqual(fast.width, normal.width)
        XCTAssertEqual(fast.height, normal.height)
        func sample(_ frame: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
            var value = [UInt8](repeating: 0, count: 4)
            let ok = value.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return value
        }
        let background = try sample(fast, x: fast.width * 3 / 4, y: fast.height / 4)
        XCTAssertGreaterThan(background[1], 220)
        XCTAssertLessThan(background[0], 30)
        let finalBackground = try sample(normal, x: normal.width * 3 / 4, y: normal.height / 4)
        XCTAssertEqual(background, finalBackground)
        let foreground = try sample(fast, x: fast.width / 4, y: fast.height * 3 / 4)
        XCTAssertGreaterThan(foreground[0], 180)
        let finalForeground = try sample(normal, x: normal.width / 4, y: normal.height * 3 / 4)
        XCTAssertEqual(foreground, finalForeground)
    }

    func testCustomCanvasRatioValidation() throws {
        XCTAssertEqual(try XCTUnwrap(CanvasAspectRatio.value("21:9")), 21.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(CanvasAspectRatio.value("5:7")), 5.0 / 7, accuracy: 0.0001)
        XCTAssertNil(CanvasAspectRatio.value("0:5"))
        XCTAssertNil(CanvasAspectRatio.value("1:1000"))
        XCTAssertNil(CanvasAspectRatio.value("abc:9"))
        XCTAssertNil(CanvasAspectRatio.value(nil))
    }
    func testRotationChangesPortraitBoundsToLandscape() {
        let bounds = CompositionBuilder.rotatedBounds(size: CGSize(width: 1080, height: 1920), degrees: 90)
        XCTAssertEqual(bounds.width, 1920, accuracy: 0.001)
        XCTAssertEqual(bounds.height, 1080, accuracy: 0.001)
    }

    func testHalfTurnPreservesBounds() {
        let bounds = CompositionBuilder.rotatedBounds(size: CGSize(width: 1080, height: 1920), degrees: 180)
        XCTAssertEqual(bounds.width, 1080, accuracy: 0.001)
        XCTAssertEqual(bounds.height, 1920, accuracy: 0.001)
    }

    func testClipCropDraftPresetsAndGesturesStayInsideSource() throws {
        let source = CGSize(width: 1920, height: 1080)
        let original = EditClip(fileName: "crop.mov", sourceDuration: 10, start: 2, end: 8)
        var draft = ClipCropDraft(clip: original)
        XCTAssertEqual(draft.renderedClip(), original)
        draft.choosePreset(.portrait, source: source)
        let portrait = draft.region.rect(in: source)
        XCTAssertEqual(portrait.width / portrait.height, 9.0/16, accuracy: 0.00001)
        let resized = draft.region.resized(horizontal: 1, vertical: 1, dx: -0.1, dy: -0.2,
                                           aspect: 9.0/16, in: source)
        let pixels = resized.rect(in: source)
        XCTAssertEqual(pixels.width / pixels.height, 9.0/16, accuracy: 0.00001)
        XCTAssertEqual(resized.x, draft.region.x, accuracy: 0.00001)
        XCTAssertEqual(resized.y, draft.region.y, accuracy: 0.00001)
        let moved = resized.moved(dx: 5, dy: -5)
        XCTAssertEqual(moved.x + moved.width, 1, accuracy: 0.00001)
        XCTAssertEqual(moved.y, 0)
        let zoomed = moved.zoomed(by: 2)
        XCTAssertEqual(zoomed.width, moved.width/2, accuracy: 0.00001)
        XCTAssertEqual(zoomed.height, moved.height/2, accuracy: 0.00001)
        draft.region = zoomed
        draft.region.straighten = 8.5
        let committed = draft.renderedClip()
        XCTAssertEqual(committed.start, original.start)
        XCTAssertEqual(committed.end, original.end)
        XCTAssertEqual(committed.duration, original.duration)
        XCTAssertEqual(committed.id, original.id)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self,
                              from: JSONEncoder().encode(committed)), committed)
        draft.reset()
        XCTAssertEqual(draft.renderedClip(), original)
    }

    func testClipCropRotatesReflectsAndKeepsSplitBoundaries() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 8, end: 4)
        clip.crop = ClipCrop(x: 0.1, y: 0.2, width: 0.3, height: 0.4, straighten: 5)
        let original = try XCTUnwrap(clip.crop)
        clip.turnWithCrop(clockwise: true)
        let turned = try XCTUnwrap(clip.crop)
        XCTAssertEqual(turned.x, 0.4, accuracy: 0.00001)
        XCTAssertEqual(turned.y, 0.1, accuracy: 0.00001)
        XCTAssertEqual(turned.width, 0.4, accuracy: 0.00001)
        XCTAssertEqual(turned.height, 0.3, accuracy: 0.00001)
        clip.turnWithCrop(clockwise: false)
        clip.flipWithCrop()
        XCTAssertEqual(try XCTUnwrap(clip.crop).straighten, -5)
        clip.flipWithCrop()
        XCTAssertEqual(try XCTUnwrap(clip.crop).x, original.x, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(clip.crop).y, original.y, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(clip.crop).straighten, 5)
        var next = EditClip(fileName: clip.fileName, sourceDuration: 8, start: 4, end: 8)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([clip, next]).count, 2)
        next.crop = clip.crop
        next.mirrored = clip.mirrored
        next.rotationDegrees = clip.rotationDegrees
        XCTAssertEqual(PreviewClipOptimizer.coalesced([clip, next]).count, 1)
        let scale = ClipCropGeometry.straightenScale(size: CGSize(width: 1920, height: 1080), degrees: 15)
        XCTAssertGreaterThan(scale, 1)
        XCTAssertEqual(ClipCropGeometry.straightenScale(size: CGSize(width: 1920, height: 1080), degrees: 0), 1)
    }

    @MainActor
    func testClipCropPausedAndVideoCompositionRenderSameVisibleRegion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "크롭 렌더 검증", clips: [], canvas: "16:9")
        let file = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 72)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
            UIColor.green.setFill(); ctx.fill(CGRect(x: 64, y: 0, width: 64, height: 36))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 36, width: 64, height: 36))
            UIColor.yellow.setFill(); ctx.fill(CGRect(x: 64, y: 36, width: 64, height: 36))
        }
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
        var clip = EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3)
        clip.crop = ClipCrop(x: 0.1, y: 0.1, width: 0.3, height: 0.3)
        clip.canvasScale = 0.5
        project.clips = [clip]
        let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480)
        XCTAssertNotNil(result.videoComposition.customVideoCompositorClass)
        let frame = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
                         videoComposition: result.videoComposition, time: 1)
        func pixel(_ frame: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let sample = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        func assertCrop(_ image: CGImage) throws {
            let center = try pixel(image, x: image.width/2, y: image.height/2)
            XCTAssertGreaterThan(center[0], 160)
            XCTAssertLessThan(center[1], 90)
            XCTAssertLessThan(center[2], 90)
            let outside = try pixel(image, x: image.width/8, y: image.height/8)
            XCTAssertLessThan(outside[0], 45)
            XCTAssertLessThan(outside[1], 45)
            XCTAssertLessThan(outside[2], 45)
        }
        try assertCrop(frame)
        let generator = AVAssetImageGenerator(asset: result.composition)
        generator.videoComposition = result.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (composed, _) = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600))
        try assertCrop(composed)
    }


}
