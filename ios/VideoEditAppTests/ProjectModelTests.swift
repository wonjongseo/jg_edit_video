import XCTest
import UIKit
import AVFoundation
@testable import VideoEditApp

final class ProjectModelTests: XCTestCase {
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
    func testSRTImportAndExportKeepsTimingAndMultilineText() throws {
        let input = "\u{FEFF}1\r\n00:00:01,250 --> 00:00:03,750\r\n안녕하세요\r\nHello\r\n\r\n2\r\n00:01:02,000 --> 00:01:03,500\r\n다음"
        let cues = try SubtitleCodec.parse(Data(input.utf8))
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 1.25, accuracy: 0.001)
        XCTAssertEqual(cues[0].end, 3.75, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "안녕하세요\nHello")
        XCTAssertEqual(try SubtitleCodec.parse(Data(SubtitleCodec.encode(cues).utf8)), cues)
    }

    func testSRTRejectsMalformedAndReversedTimes() {
        XCTAssertThrowsError(try SubtitleCodec.parse(Data("1\n00:00:04,000 --> 00:00:03,000\n자막".utf8)))
        XCTAssertThrowsError(try SubtitleCodec.parse(Data("1\n00:00:01,000 --> broken\n자막".utf8)))
    }
    func testClipEffectRangeRespectsSplitBoundary() {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 10, end: 10)
        clip.visualEffect = "blur"; clip.effectStart = 3; clip.effectEnd = 8
        XCTAssertEqual(clip.effectRange(in: 0..<5), 3...5)
        XCTAssertEqual(clip.effectRange(in: 5..<10), 0...3)
        XCTAssertNil(clip.effectRange(in: 0..<2))
    }

    func testShapeOverlayRoundTrips() throws {
        var overlay = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
        overlay.shape = "arrow"; overlay.textColor = "FF334F"
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(overlay))
        XCTAssertEqual(decoded.shape, "arrow")
        XCTAssertEqual(decoded.textColor, "FF334F")
    }
    func testPreviewOptimizerKeepsColorAdjustmentsOnSeparateClips() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        first.brightness = 0.2
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
        first.brightness = nil
        first.saturation = 1.3
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
        first.saturation = nil
        first.tintFilter = "warm"; first.filterIntensity = 0.4
        var filteredSecond = second
        filteredSecond.tintFilter = "warm"; filteredSecond.filterIntensity = 0.8
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, filteredSecond]).count, 2)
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
    func testCustomCanvasRatioValidation() throws {
        XCTAssertEqual(try XCTUnwrap(CanvasAspectRatio.value("21:9")), 21.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(CanvasAspectRatio.value("5:7")), 5.0 / 7, accuracy: 0.0001)
        XCTAssertNil(CanvasAspectRatio.value("0:5"))
        XCTAssertNil(CanvasAspectRatio.value("1:1000"))
        XCTAssertNil(CanvasAspectRatio.value("abc:9"))
        XCTAssertNil(CanvasAspectRatio.value(nil))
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

    func testRemovingRangeShortensPIPThatEndsInsideIt() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 10, end: 4)
        var project = EditProject(name: "PIP 동기화", clips: [], videoLayers: [VideoLayer(clip: clip, start: 2)])
        project.shiftLayers(afterRemoving: 4..<7)
        let result = try XCTUnwrap(project.videoLayers?.first)
        XCTAssertEqual(result.start, 2)
        XCTAssertEqual(result.clip.end, 2)
    }

    func testRemovingRangeSplitsOverlappingAudioWithCorrectSourceOffsets() throws {
        var project = EditProject(name: "오디오 동기화", clips: [])
        project.cues = [AudioCue(file: "a.m4a", label: "음악", start: 2, sourceStart: 3, length: 16, speed: 2, fadeInDuration: 0.5, fadeOutDuration: 1)]
        project.shiftLayers(afterRemoving: 4..<7, audioSourceEnds: ["a.m4a": 19])
        let cues = try XCTUnwrap(project.cues)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 2)
        XCTAssertEqual(cues[0].sourceStart, 3)
        XCTAssertEqual(cues[0].length, 4)
        XCTAssertEqual(cues[1].start, 4)
        XCTAssertEqual(cues[1].sourceStart, 13)
        XCTAssertEqual(cues[1].length, 6)
        XCTAssertNil(cues[0].fadeOutDuration)
        XCTAssertNil(cues[1].fadeInDuration)
        XCTAssertNotEqual(cues[0].id, cues[1].id)
    }

    func testRemovingRangeTrimsAudioStartingInsideDeletedRange() throws {
        var project = EditProject(name: "오디오 동기화", clips: [])
        project.cues = [AudioCue(file: "a.m4a", label: "음성", start: 5, sourceStart: 1, length: 8)]
        project.shiftLayers(afterRemoving: 4..<7)
        let cue = try XCTUnwrap(project.cues?.first)
        XCTAssertEqual(cue.start, 4)
        XCTAssertEqual(cue.sourceStart, 3)
        XCTAssertEqual(cue.length, 6)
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

    @MainActor
    func testWaveformReadsRealAudioSamples() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let id = UUID()
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Projects").appendingPathComponent(id.uuidString), withIntermediateDirectories: true)
        let name = try library.soundEffect("팝", projectID: id)
        let waveform = try await AudioWaveform.read(url: library.projectFile(name, projectID: id), bins: 32)
        XCTAssertEqual(waveform.peaks.count, 32)
        XCTAssertGreaterThan(waveform.duration, 0)
        XCTAssertGreaterThan(waveform.peaks.max() ?? 0, 0)
    }

    func testAudioTrimMapsTimelineToSourceAtPlaybackSpeed() throws {
        let cue = AudioCue(file: "audio.m4a", label: "음성", start: 3, sourceStart: 4, length: 8, speed: 2)
        let left = cue.trimmed(to: 4...7, leading: true, sourceEnd: 20)
        XCTAssertEqual(left.start, 4, accuracy: 0.001)
        XCTAssertEqual(left.sourceStart, 6, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(left.length), 6, accuracy: 0.001)
        let right = cue.trimmed(to: 3...5, leading: false, sourceEnd: 20)
        XCTAssertEqual(try XCTUnwrap(right.length), 4, accuracy: 0.001)
    }

    func testAudioSplitPreservesSourceAndOuterFades() throws {
        let cue = AudioCue(file: "audio.m4a", label: "음성", start: 2, sourceStart: 4, length: 8, speed: 2, fadeInDuration: 0.5, fadeOutDuration: 1)
        let (left, right) = try XCTUnwrap(cue.split(at: 4, sourceEnd: 20))
        XCTAssertEqual(left.length, 4)
        XCTAssertEqual(right.sourceStart, 8)
        XCTAssertEqual(right.length, 4)
        XCTAssertEqual(left.fadeInDuration, 0.5)
        XCTAssertNil(left.fadeOutDuration)
        XCTAssertNil(right.fadeInDuration)
        XCTAssertEqual(right.fadeOutDuration, 1)
        XCTAssertNotEqual(left.id, right.id)
        XCTAssertNil(cue.split(at: 2, sourceEnd: 20))
    }

    func testAudioFadesFitWithinShortClip() {
        let cue = AudioCue(file: "audio.m4a", label: "음성", start: 0, fadeInDuration: 2, fadeOutDuration: 1)
        let (fadeIn, fadeOut) = cue.fadeDurations(for: 1)
        XCTAssertEqual(fadeIn, 0.5)
        XCTAssertEqual(fadeOut, 0.5)
    }

    func testLegacyAudioCueDecodesWithoutNewSettings() throws {
        let json = #"{"id":"CA76130C-57B8-4A00-91D2-0B131ADEADEF","file":"music.m4a","label":"음악","start":0,"sourceStart":0,"speed":1,"volume":0.25}"#
        let cue = try JSONDecoder().decode(AudioCue.self, from: Data(json.utf8))
        XCTAssertNil(cue.fadeInDuration)
        XCTAssertNil(cue.fadeOutDuration)
        XCTAssertNil(cue.kind)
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

    func testPreviewOptimizerPreservesIncomingTransitionDuration() {
        var before = EditClip(fileName: "before.mov", sourceDuration: 5, end: 5)
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 0.2)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 0.2, end: 10)
        before.transitionOut = "fade_black"
        before.transitionTarget = first.id
        XCTAssertEqual(PreviewClipOptimizer.coalesced([before, first, second]).count, 3)
    }

    func testPreviewOptimizerPreservesShortFadeInDuration() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 0.2)
        first.fadeIn = true
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 0.2, end: 10)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    func testPreviewOptimizerKeepsOutgoingTransitionOnSecondClip() {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        var second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        second.transitionOut = "fade_black"
        second.transitionTarget = UUID()
        let result = PreviewClipOptimizer.coalesced([first, second])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[1].transitionTarget, second.transitionTarget)
    }

    func testPreviewOptimizerKeepsTimeDependentEffectsSeparate() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        first.visualEffect = "zoom_in"
        var second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        second.visualEffect = "zoom_in"
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    func testPreviewOptimizerCombinesPlainContinuousClips() {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        let result = PreviewClipOptimizer.coalesced([first, second])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].end, 10)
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

    func testMotionInterpolationAndReplacingKeyAtSameFrame() {
        let a = MotionPoint.setting(nil, time: 1, position: CGPoint(x: 0.1, y: 0.8))
        let b = MotionPoint.setting(a, time: 3, position: CGPoint(x: 0.9, y: 0.2))
        let mid = MotionPoint.position(b, at: 2, fallback: .zero)
        XCTAssertEqual(mid.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(mid.y, 0.5, accuracy: 0.0001)
        XCTAssertEqual(MotionPoint.setting(b, time: 3.001, position: .zero).count, 2)
        XCTAssertEqual(MotionPoint.position(b, at: 8, fallback: .zero).x, 0.9, accuracy: 0.0001)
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

    func testLegacyOverlayDecodesWithoutNewFields() throws {
        let json = #"{"id":"CA76130C-57B8-4A00-91D2-0B131ADEADEF","text":"hello","x":0.5,"y":0.6}"#
        let overlay = try JSONDecoder().decode(CanvasOverlay.self, from: Data(json.utf8))
        XCTAssertEqual(overlay.safeScale, 1)
        XCTAssertEqual(overlay.safeOpacity, 1)
        XCTAssertEqual(overlay.interval(duration: 5), 0...5)
    }

    func testStyledOverlayRoundTripAndIntervalClamping() throws {
        let overlay = CanvasOverlay(text: nil, x: 0.3, y: 0.7, visibleFrom: 2, visibleUntil: 9,
                                    scale: 1.5, rotation: 15, opacity: 0.75, sticker: "✨")
        let copy = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(overlay))
        XCTAssertEqual(copy, overlay)
        XCTAssertEqual(copy.interval(duration: 4), 2...4)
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

    func testExportQualityDefinesExpectedLongEdge() {
        XCTAssertEqual(ExportQuality.p480.longEdge, 854)
        XCTAssertEqual(ExportQuality.p720.longEdge, 1280)
        XCTAssertEqual(ExportQuality.p1080.longEdge, 1920)
        XCTAssertEqual(ExportQuality.p2K.longEdge, 2048)
        XCTAssertEqual(ExportQuality.p4K.longEdge, 3840)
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

    func testProjectDurationSumsSpeedAdjustedClips() {
        let project = EditProject(name: "검증", clips: [
            EditClip(fileName: "a.mov", sourceDuration: 8, end: 8),
            EditClip(fileName: "b.mov", sourceDuration: 6, end: 6, speed: 2)
        ])

        XCTAssertEqual(project.duration, 11, accuracy: 0.001)
    }
    func testApplyingTextStylePreservesContentTimingAndPosition() {
        var source = CanvasOverlay(text: "원본", x: 0.2, y: 0.3)
        source.textColor = "FF0000"; source.lineSpacing = 4; source.textShadow = true
        var target = CanvasOverlay(text: "대상", x: 0.7, y: 0.8, visibleFrom: 2, visibleUntil: 4)
        target.applyTextStyle(from: source)
        XCTAssertEqual(target.text, "대상")
        XCTAssertEqual(target.x, 0.7)
        XCTAssertEqual(target.visibleFrom, 2)
        XCTAssertEqual(target.visibleUntil, 4)
        XCTAssertEqual(target.textColor, "FF0000")
        XCTAssertEqual(target.lineSpacing, 4)
        XCTAssertEqual(target.textShadow, true)
    }

    func testLockedLayersKeepTheirTimelinePositionsWhenMainClipIsRemoved() {
        var overlay = CanvasOverlay(text: "자막", x: 0.5, y: 0.5, visibleFrom: 5, visibleUntil: 8)
        overlay.locked = true
        var cue = AudioCue(file: "sound.m4a", label: "음악", start: 5, length: 3)
        cue.locked = true
        var project = EditProject(name: "잠금", clips: [EditClip(fileName: "a.mov", sourceDuration: 10, end: 10)])
        project.overlays = [overlay]; project.cues = [cue]
        project.shiftLayers(afterRemoving: 1..<3)
        XCTAssertEqual(project.overlays?.first, overlay)
        XCTAssertEqual(project.cues?.first, cue)
    }

    @MainActor
    func testLongTextWrapsAndFitsAndWidthCanBeAdjusted() {
        let canvas = CGSize(width: 360, height: 640)
        var item = CanvasOverlay(text: String(repeating: "길고 긴 텍스트를 여러 줄로 보여줍니다. ", count: 5), x: 0.5, y: 0.5)
        let standard = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThan(standard.size.height, min(canvas.width, canvas.height) * 0.16)
        item.textBoxWidth = 0.45
        let narrow = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertLessThan(narrow.size.width, standard.size.width)
        XCTAssertGreaterThanOrEqual(narrow.size.height, standard.size.height)
        let fontSize = narrow.fontSize ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: item.text ?? "", attributes: [.font: UIFont.systemFont(ofSize: fontSize, weight: .bold), .paragraphStyle: paragraph])
        let height = text.boundingRect(with: CGSize(width: narrow.size.width * 0.91, height: 1_000_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        XCTAssertLessThanOrEqual(height, narrow.size.height * 0.88 + 1)
    }

    @MainActor
    func testManualTextBoxHeightIsRespectedAndTextFits() {
        let canvas = CGSize(width: 360, height: 640)
        var item = CanvasOverlay(text: String(repeating: "긴 문장이 잘리지 않아야 합니다. ", count: 8), x: 0.5, y: 0.5)
        item.textBoxWidth = 0.55
        item.textBoxHeight = 0.20
        let layout = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertEqual(layout.size.height, 128, accuracy: 0.001)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: item.text ?? "", attributes: [.font: UIFont.systemFont(ofSize: layout.fontSize ?? 1, weight: .bold), .paragraphStyle: paragraph])
        let measured = text.boundingRect(with: CGSize(width: layout.size.width * 0.91, height: 1_000_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        XCTAssertLessThanOrEqual(measured, layout.size.height * 0.88 + 1)
    }

    func testTextBoxWidthSurvivesProjectSerialization() throws {
        var item = CanvasOverlay(text: "자막", x: 0.5, y: 0.5)
        item.textBoxWidth = 0.42
        item.textBoxHeight = 0.33
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded.textBoxWidth, 0.42)
        XCTAssertEqual(decoded.textBoxHeight, 0.33)
    }

}
