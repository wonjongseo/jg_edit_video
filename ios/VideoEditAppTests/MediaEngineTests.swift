import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class MediaEngineTests: XCTestCase {
    func testPreviewSelectionPolicyHidesDesignGuidesAndKeepsResize() {
        func mode(_ tab: String?, selected: Bool = true, playing: Bool = false,
                  fullScreen: Bool = false, animating: Bool = false, moving: Bool = false,
                  canResize: Bool = true) -> PreviewSelectionPolicy.Mode {
            PreviewSelectionPolicy.mode(selected: selected, playing: playing, fullScreen: fullScreen,
                animating: animating, tab: tab, moving: moving, canResize: canResize)
        }
        for tab in ["스타일", "글꼴", "색상", "배경", "간격", "외곽선", "그림자", "고급", "애니메이션"] {
            XCTAssertEqual(mode(tab), .hidden)
        }
        XCTAssertEqual(mode("입력"), .corners)
        XCTAssertEqual(mode("배치"), .resize)
        XCTAssertEqual(mode(nil), .resize)
        XCTAssertEqual(mode(nil, canResize: false), .corners)
        XCTAssertEqual(mode("조절", canResize: false), .corners)
        XCTAssertEqual(mode("배경", moving: true), .corners)
        XCTAssertEqual(mode(nil, moving: true), .resize)
        XCTAssertEqual(mode("배치", playing: true), .hidden)
        XCTAssertEqual(mode("배치", fullScreen: true), .hidden)
        XCTAssertEqual(mode("입력", animating: true), .hidden)
        XCTAssertEqual(mode("배치", selected: false), .hidden)
    }

    func testBuildModePackagesOnlySelectedResources() throws {
        let root = try XCTUnwrap(Bundle.main.resourceURL)
        let files = FileManager.default
        #if JG_LITE_RESOURCES
        XCTAssertTrue(BuiltInResourceMode.isLite)
        XCTAssertTrue(Bundle.main.bundleIdentifier?.hasSuffix(".lite") == true)
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("StickerPack.json").path))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("BuiltInGIFs").path))
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("ResourcesLite/StickerPack.json").path))
        XCTAssertEqual(StickerGIFLibrary.assets.count, 5)
        #else
        XCTAssertFalse(BuiltInResourceMode.isLite)
        XCTAssertFalse(Bundle.main.bundleIdentifier?.hasSuffix(".lite") == true)
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("StickerPack.json").path))
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("BuiltInGIFs").path))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("ResourcesLite").path))
        XCTAssertEqual(StickerGIFLibrary.assets.count, 60)
        #endif
        XCTAssertTrue(StickerGIFLibrary.assets.allSatisfy { StickerGIFLibrary.url($0.file) != nil })
    }

    @MainActor
    func testExportPreservesSplitTimingAndPlaybackSpeed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "내보내기 검증", clips: [])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 9)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 9))
        }
        let data = try XCTUnwrap(image.pngData())
        let file = folder.appendingPathComponent("source.mp4")
        _ = try await StillImageMovieWriter.write(imageData: data, to: file)
        let first = EditClip(fileName: "source.mp4", sourceDuration: 3, end: 1)
        let second = EditClip(fileName: "source.mp4", sourceDuration: 3, start: 1, end: 2, speed: 2)
        project.clips = [first, second]
        project.canvas = "2:3"
        let output = try await VideoExporter().export(project: project, library: library, quality: .p720, frameRate: 25)
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.5, accuracy: 0.08)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let actualFrameRate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(actualFrameRate, 25, accuracy: 0.5)
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform).standardized
        XCTAssertEqual(bounds.width / bounds.height, 2.0 / 3.0, accuracy: 0.01)
        let generator = AVAssetImageGenerator(asset: asset)
        let (frame, _) = try await generator.image(at: CMTime(seconds: 1.2, preferredTimescale: 600))
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
    }

    func testPreviewScrubQueueCoalescesWithoutStarvingCompletedFrames() {
        var queue = PreviewScrubQueue()
        queue.request(1)
        XCTAssertEqual(queue.takeNext(), 1)
        queue.request(2)
        queue.request(3)
        queue.request(4)
        XCTAssertNil(queue.takeNext())
        XCTAssertEqual(queue.pending, 4)
        queue.finish(rendered: true)
        XCTAssertEqual(queue.lastRendered, 1)
        XCTAssertEqual(queue.takeNext(), 4)
        queue.request(2)
        queue.request(1)
        queue.finish(rendered: true)
        XCTAssertEqual(queue.takeNext(), 1)
        queue.finish(rendered: true)
        queue.request(1.001)
        XCTAssertNil(queue.takeNext())
    }

    func testPreviewScrubQueueClearsSupersededRequestsAndRetriesAfterFailure() {
        var queue = PreviewScrubQueue()
        queue.request(2)
        XCTAssertEqual(queue.takeNext(), 2)
        queue.request(10)
        queue.request(2.001)
        XCTAssertNil(queue.pending)
        queue.finish(rendered: false)
        XCTAssertNil(queue.lastRendered)
        queue.request(2)
        XCTAssertEqual(queue.takeNext(), 2)
        queue.finish(rendered: true)
        queue.request(.nan)
        XCTAssertNil(queue.takeNext())
        queue.request(-3)
        XCTAssertEqual(queue.takeNext(), 0)
    }

    func testPreviewDecodeTimeDoesNotSeekPastLastAvailableFrame() {
        XCTAssertEqual(PreviewFrameTime.decodable(3, duration: 3, frameDuration: 1.0 / 30),
                       3 - 1.0 / 30, accuracy: 0.000001)
        XCTAssertEqual(PreviewFrameTime.decodable(0.5, duration: 3, frameDuration: 1.0 / 30), 0.5)
        XCTAssertEqual(PreviewFrameTime.decodable(-1, duration: 3, frameDuration: 1.0 / 30), 0)
        XCTAssertEqual(PreviewFrameTime.decodable(0.02, duration: 0.02, frameDuration: 1.0 / 30), 0)
    }

    func testCompositionRejectsInvalidClipInsteadOfDroppingIt() throws {
        let valid = EditClip(fileName: "ok.mov", sourceDuration: 10, end: 10)
        let invalid = EditClip(fileName: "broken.mov", sourceDuration: 10, start: 4, end: 4)
        XCTAssertThrowsError(try CompositionBuilder.validatedClips([valid, invalid])) { error in
            guard case CompositionError.invalidClipRange(let name) = error else {
                return XCTFail("잘못된 오류: \(error)")
            }
            XCTAssertEqual(name, "broken.mov")
        }
        XCTAssertEqual(try CompositionBuilder.validatedClips([valid]).count, 1)
    }

    func testCompositionRejectsNonFiniteClipTimes() {
        let clip = EditClip(fileName: "invalid.mov", sourceDuration: 10, end: .infinity)
        XCTAssertThrowsError(try CompositionBuilder.validatedClips([clip]))
    }

    func testPreviewOptimizerPreservesShortFadeInDuration() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 0.2)
        first.fadeIn = true
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 0.2, end: 10)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    func testPreviewOptimizerCombinesPlainContinuousClips() {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        let result = PreviewClipOptimizer.coalesced([first, second])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].end, 10)
    }

    func testExportQualityDefinesExpectedLongEdge() {
        XCTAssertEqual(ExportQuality.p480.longEdge, 854)
        XCTAssertEqual(ExportQuality.p720.longEdge, 1280)
        XCTAssertEqual(ExportQuality.p1080.longEdge, 1920)
        XCTAssertEqual(ExportQuality.p2K.longEdge, 2048)
        XCTAssertEqual(ExportQuality.p4K.longEdge, 3840)
    }


}
