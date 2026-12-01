import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class EffectsTests: XCTestCase {
    func testAllClipsScopeEffectsScaleToDurationAndRetainExistingEffects() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        let existing = ClipEffect(kind: "invert", start: 0.5, end: 2, intensity: 0.6)
        second.additionalEffects = [existing]; second.volume = 0.4
        let originals = [first, second]
        var draft = VideoEffectDraft(clip: first)
        XCTAssertFalse(draft.allClips)
        let id = draft.choose("glow")
        draft.set(.start, value: 2, id: id)
        draft.set(.end, value: 6, id: id)
        draft.set(.intensity, value: 0.5, id: id)
        XCTAssertEqual(draft.applying(to: originals)[1], second)
        draft.allClips = true
        let applied = draft.applying(to: originals)
        let effects = try XCTUnwrap(applied[1].additionalEffects)
        XCTAssertEqual(effects.count, 2)
        XCTAssertEqual(effects[0], existing)
        XCTAssertEqual(effects[1].start, 1)
        XCTAssertEqual(effects[1].end, 3)
        XCTAssertEqual(effects[1].intensity, 0.5)
        XCTAssertEqual(applied[1].volume, second.volume)
        var removal = VideoEffectDraft(clip: applied[0])
        removal.remove(id); removal.allClips = true
        XCTAssertEqual(removal.applying(to: applied)[1].additionalEffects, [existing])
    }

    func testClipEffectRangeRespectsSplitBoundary() {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 10, end: 10)
        clip.visualEffect = "blur"; clip.effectStart = 3; clip.effectEnd = 8
        XCTAssertEqual(clip.effectRange(in: 0..<5), 3...5)
        XCTAssertEqual(clip.effectRange(in: 5..<10), 0...3)
        XCTAssertNil(clip.effectRange(in: 0..<2))
    }

    func testVideoEffectDraftPreservesLegacyEffectAndDoesNotChangeOriginal() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 12, start: 2, end: 10)
        clip.visualEffect = "blur"
        clip.effectStart = 1; clip.effectEnd = 4; clip.effectIntensity = 0.6
        let extra = ClipEffect(kind: "vhs", start: 2, end: 3, intensity: 0.4)
        clip.additionalEffects = [extra]
        clip.tintFilter = "mono"
        var draft = VideoEffectDraft(clip: clip)
        let primary = try XCTUnwrap(draft.effects.first)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.renderedClip(), clip)
        draft.set(.intensity, value: 0.8, id: primary.id)
        let edited = draft.renderedClip()
        XCTAssertTrue(draft.hasChanges)
        XCTAssertEqual(edited.visualEffect, "blur")
        XCTAssertEqual(edited.effectIntensity, 0.8)
        XCTAssertEqual(edited.effectStart, 1)
        XCTAssertEqual(edited.additionalEffects, [extra])
        XCTAssertEqual(edited.tintFilter, "mono")
        XCTAssertEqual(clip.effectIntensity, 0.6)
        draft.remove(primary.id)
        XCTAssertNil(draft.renderedClip().visualEffect)
        XCTAssertEqual(draft.renderedClip().additionalEffects, [extra])
    }

    func testVideoEffectDraftCandidateReplacementAndStacking() throws {
        let clip = EditClip(fileName: "a.mov", sourceDuration: 12, end: 12, speed: 2)
        var draft = VideoEffectDraft(clip: clip)
        let first = draft.choose("glitch")
        XCTAssertEqual(draft.effect(first)?.end, 6)
        draft.set(.start, value: 2, id: first)
        draft.set(.intensity, value: 0.7, id: first)
        XCTAssertEqual(draft.choose("shake", replacing: first), first)
        XCTAssertEqual(draft.effects.count, 1)
        XCTAssertEqual(draft.effect(first)?.kind, "shake")
        XCTAssertEqual(draft.effect(first)?.start, 2)
        let second = draft.choose("shake")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(draft.effects.count, 2)
        draft.set(.end, value: 0, id: first)
        let effect = try XCTUnwrap(draft.effect(first))
        XCTAssertGreaterThan(effect.end, effect.start)
        XCTAssertEqual(effect.intensity, 0.7, accuracy: 0.000001)
        draft.set(.intensity, value: 3, id: first)
        XCTAssertEqual(draft.effect(first)?.intensity, 1)
        draft.fullRange(first)
        XCTAssertEqual(draft.effect(first)?.start, 0)
        XCTAssertEqual(draft.effect(first)?.end, 6)
        let rendered = draft.renderedClip()
        XCTAssertEqual(rendered.allEffects.map(\.id), [first, second])
        XCTAssertEqual(clip.allEffects.count, 0)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(rendered)), rendered)
        draft.removeAll()
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.renderedClip(), clip)
    }

    func testVideoEffectSampleDescriptionsAreComplete() {
        let entries = VideoEffectCatalog.entries
        XCTAssertEqual(entries.count, 120)
        XCTAssertEqual(Set(entries.map(\.detail)).count, entries.count)
        XCTAssertTrue(entries.allSatisfy { !$0.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    @MainActor
    func testBundledSampleUsesRealVideoAndSharedEffectRenderer() async throws {
        let url = try XCTUnwrap(VideoEffectSampleCache.sampleURL)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, VideoEffectSampleCache.duration, accuracy: 0.05)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertTrue(audioTracks.isEmpty)
        let cache = VideoEffectSampleCache()
        let original = try await cache.preview(kind: "none", animated: false)
        let inverted = try await cache.preview(kind: "invert", animated: false)
        let newEffect = try await cache.preview(kind: "white_border", animated: false)
        XCTAssertEqual(original.frames.count, 1)
        XCTAssertEqual(inverted.frames.count, 1)
        XCTAssertEqual(newEffect.frames.count, 1)
        func pixels(_ image: CGImage) throws -> Data {
            try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let input = try XCTUnwrap(original.frames.first)
        XCTAssertEqual(input.width, 240)
        XCTAssertEqual(input.height, 135)
        XCTAssertNotEqual(try pixels(input), try pixels(XCTUnwrap(inverted.frames.first)))
        XCTAssertNotEqual(try pixels(input), try pixels(XCTUnwrap(newEffect.frames.first)))

        let loop = try await cache.preview(kind: "sway", animated: true)
        XCTAssertEqual(loop.frames.count, VideoEffectSampleCache.frameCount)
        XCTAssertEqual(loop.interval, 1 / VideoEffectSampleCache.fps, accuracy: 0.0001)
        XCTAssertTrue(loop.frames.allSatisfy { $0.width == 240 && $0.height == 135 })
        XCTAssertNotEqual(try pixels(XCTUnwrap(loop.frames.first)), try pixels(XCTUnwrap(loop.frames.last)))
        XCTAssertNotNil(loop.frame(at: Date()))
        let cached = try await cache.preview(kind: "sway", animated: true)
        XCTAssertEqual(try pixels(XCTUnwrap(cached.frames.first)), try pixels(XCTUnwrap(loop.frames.first)))
    }

    func testExpandedVideoEffectCatalogKeepsOldIDsAndSearchesAcrossCategories() {
        let entries = VideoEffectCatalog.entries
        let legacy: Set<String> = [
            "zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat",
            "noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade",
            "warm", "cool", "vivid", "dream", "bloom", "invert", "poster", "glitch",
            "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"
        ]
        XCTAssertEqual(entries.count, 120)
        XCTAssertEqual(Set(entries.map(\.id)).count, 120)
        XCTAssertTrue(legacy.isSubset(of: Set(entries.map(\.id))))
        XCTAssertEqual(VideoEffectCatalog.Category.allCases.count, 10)
        XCTAssertEqual(VideoEffectCatalog.entries(in: "전체").count, 120)
        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기").map(\.id), VideoEffectCatalog.popularIDs)
        for category in VideoEffectCatalog.Category.allCases {
            XCTAssertFalse(VideoEffectCatalog.entries(in: category.rawValue).isEmpty)
        }
        XCTAssertEqual(VideoEffectCatalog.entries(in: "필름", search: "컨페티").map(\.id), ["confetti"])
        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기", search: "TEAL_ORANGE").map(\.id), ["teal_orange"])
        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기", search: "  "), VideoEffectCatalog.entries(in: "인기"))
        XCTAssertTrue(VideoEffectCatalog.entries(in: "전체", search: "no_such_effect").isEmpty)
        XCTAssertTrue(entries.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty })
    }

    @MainActor
    func testNewVideoEffectsRenderDifferentNonemptyFramesAndKeepFrameSize() throws {
        let legacy: Set<String> = [
            "zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat",
            "noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade",
            "warm", "cool", "vivid", "dream", "bloom", "invert", "poster", "glitch",
            "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"
        ]
        let added = VideoEffectCatalog.entries.filter { !legacy.contains($0.id) }
        XCTAssertEqual(added.count, 88)
        let context = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpaceCreateDeviceRGB()
        let width = 240, height = 160
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let input = UIGraphicsImageRenderer(size: bounds.size, format: UIGraphicsImageRendererFormat.default()).image { draw in
            UIColor(red: 0.27, green: 0.39, blue: 0.55, alpha: 1).setFill()
            draw.fill(bounds)
            for (index, color) in [UIColor.red, .green, .blue, .orange, .purple, .yellow].enumerated() {
                color.setFill()
                draw.fill(CGRect(x: CGFloat(index * 33 + 5), y: CGFloat(9 + (index % 3) * 43), width: 28, height: 61))
            }
            UIColor.white.setFill()
            draw.fill(CGRect(x: 32, y: 128, width: 110, height: 10))
        }
        let cg = try XCTUnwrap(input.cgImage)
        let source = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / CGFloat(cg.width),
                                                y: CGFloat(height) / CGFloat(cg.height)))
            .cropped(to: bounds)

        func pixels(_ frame: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                if let ptr = buffer.baseAddress {
                    context.render(frame, toBitmap: ptr, rowBytes: width * 4, bounds: bounds, format: .RGBA8, colorSpace: space)
                }
            }
            return bytes
        }
        func changed(_ a: [UInt8], _ b: [UInt8]) -> Bool {
            zip(a, b).contains { abs(Int($0.0) - Int($0.1)) > 4 }
        }
        let baseline = pixels(source)
        for entry in added {
            try autoreleasepool {
                let first = try XCTUnwrap(VideoEffectRenderer.render(entry.id, image: source, time: 0.37, duration: 3),
                                          "렌더러 누락: \(entry.id)")
                XCTAssertEqual(first.extent, bounds, entry.id)
                let result = pixels(first)
                XCTAssertTrue(changed(result, baseline), "실제 프레임이 변경되어야 합니다: \(entry.id)")
                XCTAssertTrue(stride(from: 0, to: result.count, by: 4).contains {
                    result[$0] > 60 || result[$0 + 1] > 60 || result[$0 + 2] > 60
                }, "프레임 전체가 검으면 안 됩니다: \(entry.id)")
                XCTAssertTrue(stride(from: 3, to: result.count, by: 4).allSatisfy { result[$0] >= 250 },
                              "불투명 원본의 알파를 보존해야 합니다: \(entry.id)")
                if entry.animated {
                    let later = try XCTUnwrap(VideoEffectRenderer.render(entry.id, image: source, time: 1.13, duration: 3))
                    XCTAssertTrue(changed(result, pixels(later)), "동적 효과는 시간에 따라 변해야 합니다: \(entry.id)")
                }
            }
        }
    }

    func testExpandedEffectsRemainCompatibleWithSavedProjectsAndDrafts() throws {
        let clip = EditClip(fileName: "test.mov", sourceDuration: 4, end: 4)
        var draft = VideoEffectDraft(clip: clip)
        let first = draft.choose("light_leak")
        draft.set(.intensity, value: 0.35, id: first)
        draft.set(.start, value: 0.6, id: first)
        _ = draft.choose("confetti")
        let saved = draft.renderedClip()
        let decoded = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(saved, decoded)
        XCTAssertEqual(decoded.allEffects.map(\.kind), ["light_leak", "confetti"])
        XCTAssertEqual(decoded.allEffects.first?.intensity, 0.35)
        XCTAssertEqual(decoded.allEffects.first?.start, 0.6)
        XCTAssertTrue(clip.allEffects.isEmpty)
    }

    @MainActor
    func testCustomEffectPreviewRendersSourceAndSelectedEffectRatherThanBlack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "효과 미리보기 검증", clips: [])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        let file = folder.appendingPathComponent("source.mp4")
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
        let clip = EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3)
        var draft = VideoEffectDraft(clip: clip)
        let id = draft.choose("invert")
        draft.set(.start, value: 1, id: id)
        draft.set(.end, value: 2, id: id)
        let border = draft.choose("white_border")
        draft.set(.start, value: 1, id: border)
        draft.set(.end, value: 2, id: border)
        project.clips = [draft.renderedClip()]
        let result = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertNotNil(result.videoComposition.customVideoCompositorClass)
        let generator = AVAssetImageGenerator(asset: result.composition)
        generator.videoComposition = result.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        func pixelRGB(_ frame: CGImage, x: Int? = nil, y: Int? = nil) throws -> [UInt8] {
            let center = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x ?? frame.width / 2),
                                                                 y: CGFloat(y ?? frame.height / 2), width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let succeeded = rgba.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(succeeded)
            return rgba
        }

        // 직접 미리보기 렌더러: AVPlayerItem 준비/seek 및 커스텀 생성기 없이도 같은 효과를 그려야 합니다.
        let directBefore = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 0.5)
        let directInside = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 1.5)
        let directAfter = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 2.5)
        let scrubSession = UUID()
        let scrubBefore = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 0.5, quality: .scrub, scrubSession: scrubSession)
        let scrubInside = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 1.5, quality: .scrub, scrubSession: scrubSession)
        await EditorPausedFrameRenderer.shared.endScrubSession(scrubSession)
        XCTAssertLessThanOrEqual(max(scrubInside.width, scrubInside.height), 640)
        XCTAssertEqual(Double(scrubInside.width) / Double(scrubInside.height),
                       Double(directInside.width) / Double(directInside.height), accuracy: 0.02)
        XCTAssertGreaterThan(try pixelRGB(scrubBefore)[0], 135)
        XCTAssertGreaterThan(try pixelRGB(scrubInside)[1], 130)
        XCTAssertGreaterThan(try pixelRGB(scrubInside)[2], 130)
        XCTAssertLessThan(try pixelRGB(scrubInside)[0], 110)
        // 근접 프레임 캐시를 사용한 뒤에도 정밀 출력의 크기와 합성 결과가 유지됩니다.
        let preciseAfterScrub = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 1.5)
        XCTAssertEqual(preciseAfterScrub.width, directInside.width)
        XCTAssertEqual(preciseAfterScrub.height, directInside.height)
        XCTAssertEqual(try pixelRGB(preciseAfterScrub), try pixelRGB(directInside))
        var dark = ClipColorGrade(); dark.brightness = -0.3
        let override = PreviewColorOverride(grade: dark, lutURL: nil)
        let overridden = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 0.5, colorOverrides: [clip.id: override])
        XCTAssertLessThan(try pixelRGB(overridden)[0], try pixelRGB(directBefore)[0])
        let thumbnailSource = try await ColorFilterThumbnailCache.shared.sourceFrame(url: file, seconds: 0.5)
        let thumbnail = try await ColorFilterThumbnailCache.shared.thumbnail(key: "test-original", grade: ClipColorGrade(), source: thumbnailSource)
        XCTAssertGreaterThan(try pixelRGB(thumbnail)[0], 135)
        XCTAssertLessThan(try pixelRGB(thumbnail)[1], 110)

        let directOriginalRGB = try pixelRGB(directBefore)
        let directEffectRGB = try pixelRGB(directInside)
        let directAfterRGB = try pixelRGB(directAfter)
        XCTAssertGreaterThan(directOriginalRGB[0], 135)
        XCTAssertLessThan(directOriginalRGB[1], 110)
        XCTAssertGreaterThan(directEffectRGB[1], 130)
        XCTAssertGreaterThan(directEffectRGB[2], 130)
        XCTAssertLessThan(directEffectRGB[0], 110)
        XCTAssertGreaterThan(directAfterRGB[0], 135)
        XCTAssertLessThan(directAfterRGB[1], 110)
        XCTAssertGreaterThan(try pixelRGB(directInside, x: directInside.width / 2, y: 5)[0], 180)

        let (before, _) = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
        let beforeRGB = try pixelRGB(before)
        XCTAssertGreaterThan(beforeRGB[0], 135, "원본 프레임이 검게 렌더링되면 안 됩니다")
        XCTAssertLessThan(beforeRGB[1], 110)
        let (inside, _) = try await generator.image(at: CMTime(seconds: 1.5, preferredTimescale: 600))
        let insideRGB = try pixelRGB(inside)
        XCTAssertGreaterThan(insideRGB[1], 130, "반전 효과 적용 시 녹색/파랑 채널이 보여야 합니다")
        XCTAssertGreaterThan(insideRGB[2], 130)
        XCTAssertLessThan(insideRGB[0], 110)
        let borderRGB = try pixelRGB(inside, x: inside.width / 2, y: 5)
        XCTAssertGreaterThan(borderRGB[0], 180, "신규 테두리 효과가 합성 경로에도 적용되어야 합니다")
        XCTAssertGreaterThan(borderRGB[1], 180)
        XCTAssertGreaterThan(borderRGB[2], 180)
        let (after, _) = try await generator.image(at: CMTime(seconds: 2.5, preferredTimescale: 600))
        let afterRGB = try pixelRGB(after)
        XCTAssertGreaterThan(afterRGB[0], 135)
        XCTAssertLessThan(afterRGB[1], 110)

        var switched = project
        switched.clips[0].visualEffect = nil
        switched.clips[0].additionalEffects = nil
        let plainResult = try await CompositionBuilder.make(project: switched, library: library, quality: .p720)
        let plainFrame = try await EditorPausedFrameRenderer.shared.frame(asset: plainResult.composition,
            videoComposition: plainResult.videoComposition, time: 1.5)
        XCTAssertGreaterThan(try pixelRGB(plainFrame)[0], 135)
        let plainScrub = try await EditorPausedFrameRenderer.shared.frame(asset: plainResult.composition,
            videoComposition: plainResult.videoComposition, time: 1.5, quality: .scrub)
        XCTAssertGreaterThan(try pixelRGB(plainScrub)[0], 135)
        XCTAssertLessThanOrEqual(max(plainScrub.width, plainScrub.height), 640)
        switched.clips[0].visualEffect = "invert"
        switched.clips[0].effectStart = 0
        switched.clips[0].effectEnd = 3
        switched.clips[0].speed = 2
        let switchedResult = try await CompositionBuilder.make(project: switched, library: library, quality: .p720)
        let spedFrame = try await EditorPausedFrameRenderer.shared.frame(asset: switchedResult.composition,
            videoComposition: switchedResult.videoComposition, time: 0.75)
        XCTAssertGreaterThan(try pixelRGB(spedFrame)[1], 130)
        XCTAssertGreaterThan(try pixelRGB(spedFrame)[2], 130)
    }

    func testPreviewOptimizerKeepsTimeDependentEffectsSeparate() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        first.visualEffect = "zoom_in"
        var second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        second.visualEffect = "zoom_in"
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    func testSnackbarReportsMosaicApplyUndoRedoAndDeletion() throws {
        let clip = EditClip(fileName: "clip.mov", sourceDuration: 4, end: 4)
        let before = EditorSnapshot(clips: [clip], name: "test")
        var draft = VideoEffectDraft(clip: clip)
        let id = draft.choose("mosaic")
        let after = EditorSnapshot(clips: draft.applying(to: [clip]), name: "test")
        let applied = try XCTUnwrap(EditorOperationFeedback.effectChange(before: before.clips, after: after.clips))
        XCTAssertEqual(applied.appliedMessage, "모자이크 효과를 적용했습니다.")
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: after, undo: true), "모자이크 효과 적용 작업을 되돌렸습니다.")
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: after, undo: false), "모자이크 효과 적용 작업을 다시 실행했습니다.")
        draft.set(.intensity, value: 0.4, id: id)
        let adjusted = try XCTUnwrap(EditorOperationFeedback.effectChange(before: after.clips, after: draft.applying(to: [clip])))
        XCTAssertEqual(adjusted.appliedMessage, "모자이크 효과를 조절했습니다.")
        XCTAssertEqual(EditorOperationFeedback.effectChange(before: after.clips, after: before.clips)?.appliedMessage, "모자이크 효과를 삭제했습니다.")
        let stored = try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(after))
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: stored, undo: true), "모자이크 효과 적용 작업을 되돌렸습니다.")
    }

    func testSnackbarIgnoresLegacyEffectIdentityAndRecognizesActualOperations() throws {
        var clip = EditClip(fileName: "clip.mov", sourceDuration: 4, end: 4)
        clip.visualEffect = "mosaic"
        XCTAssertNil(EditorOperationFeedback.effectChange(before: [clip], after: [clip]))
        let before = EditorSnapshot(clips: [clip], name: "test")
        var left = clip; left.end = 2
        var right = clip; right.id = UUID(); right.start = 2
        let split = EditorSnapshot(clips: [left, right], name: "test")
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: split), "영상 분할")
        var duplicate = clip; duplicate.id = UUID()
        let copied = EditorSnapshot(clips: [clip, duplicate], name: "test")
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: copied), "영상 복제")
        var faster = clip; faster.speed = 2
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: EditorSnapshot(clips: [faster], name: "test")), "영상 속도 변경")
        var detached = clip; detached.originalAudioDetached = true
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: EditorSnapshot(clips: [detached], name: "test")), "원본 오디오 연결 해제")
        var text = before
        text.overlays = [CanvasOverlay(text: "hello", x: 0.5, y: 0.5)]
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: text), "텍스트 추가")
        var audio = before
        audio.cues = [AudioCue(file: "music.m4a", label: "music", start: 0)]
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: audio), "오디오 추가")
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: before, undo: true), "되돌릴 변경 사항이 없습니다.")
    }

    func testReturningToEffectBrowserReplacesInsteadOfDuplicating() {
        let clip = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        var draft = VideoEffectDraft(clip: clip)
        let first = draft.choose("blur")
        draft.set(.intensity, value: 0.65, id: first)
        draft.set(.start, value: 2, id: first)
        let returned = EditorBrowseMemory.validEffectSelection(selected: first, browsing: nil, available: draft.effects.map(\.id))
        XCTAssertEqual(returned, first)
        XCTAssertEqual(draft.choose("glow", replacing: returned), first)
        XCTAssertEqual(draft.effects.count, 1)
        XCTAssertEqual(draft.effect(first)?.intensity, 0.65)
        XCTAssertEqual(draft.effect(first)?.start, 2)
        XCTAssertEqual(EditorBrowseMemory.validEffectSelection(selected: UUID(), browsing: first, available: [first]), first)
        XCTAssertNil(EditorBrowseMemory.validEffectSelection(selected: first, browsing: nil, available: []))
        let added = draft.choose("glow")
        XCTAssertNotEqual(added, first)
        XCTAssertEqual(draft.effects.count, 2)
    }

    func testCustomClipRenderingPreservesEveryEffectTrigger() {
        let plain = EditClip(fileName: "plain.mp4", sourceDuration: 3, end: 3)
        XCTAssertFalse(CompositionBuilder.requiresCustomClipRendering(plain))

        // 기존 합성 선택 조건들을 각각 독립적으로 검증합니다.
        func assertCustom<T>(_ keyPath: WritableKeyPath<EditClip, T?>, _ value: T,
                             file: StaticString = #filePath, line: UInt = #line) {
            var clip = plain
            clip[keyPath: keyPath] = value
            XCTAssertTrue(CompositionBuilder.requiresCustomClipRendering(clip), file: file, line: line)
        }

        assertCustom(\.advancedMask, AdvancedMask())
        assertCustom(\.advancedChroma, AdvancedChroma())
        assertCustom(\.automaticCutout, "person")
        assertCustom(\.crop, ClipCrop())
        assertCustom(\.visualEffect, "invert")
        assertCustom(\.additionalEffects, [ClipEffect(kind: "invert", end: 1)])
        assertCustom(\.backdrop, "black")
        assertCustom(\.tintFilter, "warm")
        assertCustom(\.lutFile, "test.cube")
        assertCustom(\.rgbCurves, RGBCurves())
        assertCustom(\.hslAdjustments, HSLAdjustments())
        assertCustom(\.advancedColor, AdvancedColorGrade())
        let colorFields: [WritableKeyPath<EditClip, Double?>] = [
            \.brightness, \.contrast, \.saturation, \.exposure, \.warmth, \.hue,
            \.sharpness, \.vignetteAmount, \.highlights, \.shadows
        ]
        for field in colorFields { assertCustom(field, 0.1) }

        var emptyEffects = plain
        emptyEffects.additionalEffects = []
        XCTAssertFalse(CompositionBuilder.requiresCustomClipRendering(emptyEffects))
    }


}
