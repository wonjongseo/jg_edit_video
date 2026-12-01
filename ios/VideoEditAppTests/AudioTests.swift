import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class AudioTests: XCTestCase {
    func testHorizontalAudioMovePreservesSourceAndEditingSettings() throws {
        var cue = AudioCue(file: "audio.m4a", label: "음원", start: 2, sourceStart: 1, length: 8, speed: 2, volume: 0.6,
                            fadeInDuration: 0.3, fadeOutDuration: 0.5, kind: "music", trackID: UUID())
        cue.setVolumePoint(at: 4, value: 0.4)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 10, projectDuration: 12))
        let moved = cue.moved(to: 6, visible: range, sourceEnd: 10, sourceBeginning: 0, projectDuration: 12)
        var expected = cue
        expected.start = 6
        XCTAssertEqual(moved, expected)
        let movedRange = try XCTUnwrap(AudioEditorRange.make(cue: moved, sourceEnd: 10, projectDuration: 12))
        XCTAssertEqual(movedRange.start, 6)
        XCTAssertEqual(movedRange.duration, 4)
    }

    func testHorizontalAudioMoveDoesNotRevealPreviouslyClippedSamples() throws {
        var cue = AudioCue(file: "audio.m4a", label: "음원", start: 7, sourceStart: 1, length: 8, speed: 1)
        cue.setVolumePoint(at: 2, value: 0.5)
        let visible = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 12, projectDuration: 10))
        let moved = cue.moved(to: 2, visible: visible, sourceEnd: 12, sourceBeginning: 0, projectDuration: 10)
        XCTAssertEqual(moved.sourceStart, visible.sourceStart)
        XCTAssertEqual(moved.length, visible.sourceLength)
        XCTAssertEqual(moved.volumePoints, cue.volumePoints)
        let result = try XCTUnwrap(AudioEditorRange.make(cue: moved, sourceEnd: 12, projectDuration: 10))
        XCTAssertEqual(result.start, 2)
        XCTAssertEqual(result.duration, 3)
    }

    func testDetachedOriginalAudioKeepsLayerPosition() {
        let original = "cue:original"
        let music = "cue:music"
        let detached = "cue:detached"
        let current = [original, music]
        let order = TimelineTrackOrder.detaching(detached, from: original, keepingOriginal: false, in: current)
        XCTAssertEqual(order, [detached, music])
        // 음원 배열 순서가 달라져도 저장된 표시 순서를 우선합니다.
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: order, available: [music, detached]), [detached, music])
    }

    func testDetachedOriginalAudioRespectsManualOrderAndRemainingOriginalClips() {
        let original = "cue:original"
        let firstDetached = "cue:first"
        let lastDetached = "cue:last"
        let overlay = "overlay:text"
        let music = "cue:music"
        let current = [music, original, overlay]
        let firstOrder = TimelineTrackOrder.detaching(firstDetached, from: original, keepingOriginal: true, in: current)
        XCTAssertEqual(firstOrder, [music, original, firstDetached, overlay])
        let lastOrder = TimelineTrackOrder.detaching(lastDetached, from: original, keepingOriginal: false, in: firstOrder)
        XCTAssertEqual(lastOrder, [music, lastDetached, firstDetached, overlay])
        XCTAssertEqual(
            TimelineTrackOrder.resolved(stored: lastOrder, available: [overlay, firstDetached, music, lastDetached]),
            lastOrder
        )
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: current, available: [overlay, original, music]), current)
    }

    func testLinkedOriginalAudioDerivesStableIdentityAndTimingFromVideo() throws {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, start: 2, end: 8, speed: 2)
        let second = EditClip(fileName: "b.mov", sourceDuration: 6, end: 6)
        var project = EditProject(name: "원본 소리", clips: [first, second])
        let cues = project.linkedOriginalAudioCues
        XCTAssertEqual(cues.map(\.id), [first.id, second.id])
        XCTAssertEqual(cues.map(\.laneID), [project.id, project.id])
        XCTAssertEqual(cues.map(\.start), [0, 3])
        XCTAssertEqual(cues[0].sourceStart, 2)
        XCTAssertEqual(cues[0].length, 6)
        XCTAssertEqual(cues[0].speed, 2)
        XCTAssertNil(project.cues)

        project.clips.swapAt(0, 1)
        project.clips[0].end = 4
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.id), [second.id, first.id])
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.start), [0, 4])
        project.clips[0].speed = 2
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.start), [0, 2])
    }

    func testLinkedOriginalAudioSettingsRoundTripAndLegacyVolume() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 8, end: 8)
        clip.volume = 0
        let legacy = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(clip))
        XCTAssertNil(legacy.originalAudioSettings)
        XCTAssertNil(legacy.originalAudioDetached)
        var project = EditProject(name: "원본 소리", clips: [legacy])
        var cue = try XCTUnwrap(project.audioCue(id: clip.id))
        XCTAssertEqual(cue.volume, 0)
        cue.volume = 0.6
        cue.fadeInDuration = 1
        cue.fadeOutDuration = 2
        cue.muted = true
        cue.setVolumePoint(at: 3, value: 0.4)
        project.storeAudioCueSettings(cue)
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.audioCue(id: clip.id), cue)
        XCTAssertNil(decoded.cues)
        XCTAssertEqual(decoded.clips[0].volume, 0.6)

        var restored = decoded
        cue.muted = false
        cue.fadeInDuration = nil
        cue.fadeOutDuration = nil
        cue.volumePoints = nil
        restored.storeAudioCueSettings(cue)
        XCTAssertNil(restored.clips[0].originalAudioSettings)
        XCTAssertEqual(restored.audioCue(id: clip.id)?.volume, 0.6)
    }

    func testDetachAndDeleteOriginalAudioDoNotDuplicateOrRippleDetachedCue() throws {
        let first = EditClip(fileName: "a.mov", sourceDuration: 4, end: 4)
        let second = EditClip(fileName: "b.mov", sourceDuration: 8, end: 8)
        var project = EditProject(name: "원본 소리", clips: [first, second])
        var detached = try XCTUnwrap(project.audioCue(id: second.id))
        detached.file = "audio.m4a"; detached.kind = "originalDetached"; detached.trackID = detached.id
        XCTAssertTrue(project.disconnectOriginalAudio(id: second.id, replacement: detached))
        XCTAssertTrue(project.clips[1].originalAudioDetached == true)
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.id), [first.id])
        XCTAssertEqual(project.cues, [detached])
        XCTAssertEqual(project.audioCue(id: second.id), detached)
        XCTAssertFalse(project.disconnectOriginalAudio(id: second.id, replacement: detached))
        project.shiftLayers(startingAt: 2, by: 3)
        project.shiftLayers(afterRemoving: 2..<5)
        XCTAssertEqual(project.cues, [detached])
        XCTAssertTrue(project.disconnectOriginalAudio(id: first.id))
        XCTAssertTrue(project.linkedOriginalAudioCues.isEmpty)
        XCTAssertEqual(project.clips.count, 2)
        XCTAssertEqual(project.cues, [detached])
    }

    func testReconnectOriginalAudioRestoresVideoTimingAndCompatibleSettings() throws {
        let first = EditClip(fileName: "a.mov", sourceDuration: 4, end: 4)
        let clip = EditClip(fileName: "b.mov", sourceDuration: 12, start: 2, end: 8, speed: 2)
        let music = AudioCue(file: "music.m4a", label: "음악", start: 0, kind: "music")
        var project = EditProject(name: "연결", clips: [first, clip], cues: [music])
        var detached = try XCTUnwrap(project.audioCue(id: clip.id))
        detached.file = "extracted.m4a"
        detached.kind = "originalDetached"; detached.trackID = clip.id
        detached.originalAudioSourceOffset = -1
        detached.start = 1; detached.sourceStart = 1
        detached.length = 3; detached.speed = 1
        detached.volume = 0.4; detached.fadeInDuration = 0.2; detached.fadeOutDuration = 0.3
        detached.muted = true
        detached.volumePoints = [AudioVolumePoint(sourceTime: 2, value: 0.6)]
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id, replacement: detached))
        XCTAssertEqual(project.detachedOriginalOwner(for: detached), clip.id)
        project.clips.swapAt(0, 1)
        let detachedState = project
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id, preferredCueID: detached.id))
        XCTAssertEqual(project.cues, [music])
        XCTAssertTrue(project.isLinkedOriginalAudio(clip.id))
        let linked = try XCTUnwrap(project.audioCue(id: clip.id))
        XCTAssertEqual(linked.file, clip.fileName)
        XCTAssertEqual(linked.start, 0)
        XCTAssertEqual(linked.sourceStart, 2)
        XCTAssertEqual(linked.length, 6)
        XCTAssertEqual(linked.speed, 2)
        XCTAssertEqual(linked.laneID, project.id)
        XCTAssertEqual(linked.volume, 0.4)
        XCTAssertEqual(linked.fadeInDuration, 0.2)
        XCTAssertEqual(linked.fadeOutDuration, 0.3)
        XCTAssertEqual(linked.muted, true)
        XCTAssertEqual(linked.volumePoints, [AudioVolumePoint(sourceTime: 3, value: 0.6)])
        XCTAssertFalse(project.reconnectOriginalAudio(id: clip.id))
        // 이전 스냅샷은 독립 파일을 그대로 참조하고, 저장한 결과는 연결된 원본을 참조합니다.
        let restored = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.audioCue(id: clip.id), linked)
        XCTAssertEqual(detachedState.detachedOriginalAudio(for: clip.id), [detached])
    }

    func testReconnectOriginalAudioUsesLaneIdentityForSplitAndLegacyCues() throws {
        let clip = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        let other = EditClip(fileName: "other.mov", sourceDuration: 5, end: 5)
        var project = EditProject(name: "분할", clips: [clip, other])
        var detached = try XCTUnwrap(project.audioCue(id: clip.id))
        detached.kind = "originalDetached"; detached.trackID = clip.id; detached.file = "extracted.m4a"
        detached.volume = 0.2
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id, replacement: detached))
        var (left, right) = try XCTUnwrap(detached.split(at: 4, sourceEnd: 10))
        left.volume = 0.3
        right.volume = 0.7; right.volumePoints = [AudioVolumePoint(sourceTime: 5, value: 0.5)]
        let unrelated = AudioCue(file: "extracted.m4a", label: "다른 오디오", start: 0, kind: "music")
        var foreign = try XCTUnwrap(project.audioCue(id: other.id))
        foreign.kind = "originalDetached"; foreign.file = "other.m4a"; foreign.trackID = other.id
        XCTAssertTrue(project.disconnectOriginalAudio(id: other.id, replacement: foreign))
        project.cues = [left, unrelated, right, foreign]
        XCTAssertEqual(project.detachedOriginalOwner(for: right), clip.id)
        XCTAssertNil(project.detachedOriginalOwner(for: unrelated))
        XCTAssertFalse(project.reconnectOriginalAudio(id: clip.id, preferredCueID: foreign.id))
        project.cues?[0].locked = true
        XCTAssertFalse(project.reconnectOriginalAudio(id: clip.id, preferredCueID: right.id))
        project.cues?[0].locked = nil
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id, preferredCueID: right.id, sourceOffset: -1))
        XCTAssertEqual(project.cues, [unrelated, foreign])
        XCTAssertEqual(project.audioCue(id: clip.id)?.volume, 0.7)
        XCTAssertEqual(project.audioCue(id: clip.id)?.volumePoints, [AudioVolumePoint(sourceTime: 6, value: 0.5)])
        XCTAssertFalse(project.isLinkedOriginalAudio(other.id))
    }

    func testRestoreDeletedOriginalAudioAndKeepIndependentClips() throws {
        var clip = EditClip(fileName: "video.mov", sourceDuration: 5, end: 5)
        clip.volume = 0.5
        let music = AudioCue(file: "music.m4a", label: "배경 음악", start: 0, kind: "music")
        var project = EditProject(name: "복원", clips: [clip], cues: [music])
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id))
        XCTAssertTrue(project.detachedOriginalAudio(for: clip.id).isEmpty)
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id))
        XCTAssertEqual(project.cues, [music])
        XCTAssertEqual(project.audioCue(id: clip.id)?.volume, 0.5)
        XCTAssertTrue(project.isLinkedOriginalAudio(clip.id))
    }

    func testReconnectOriginalAudioKeepsOtherLaneOrder() {
        let original = "cue:original", detached = "cue:detached", music = "cue:music", text = "overlay:text"
        XCTAssertEqual(TimelineTrackOrder.reconnecting(detached, to: original, in: [music, detached, text]), [music, original, text])
        XCTAssertEqual(TimelineTrackOrder.reconnecting(detached, to: original, in: [music, original, text, detached]), [music, original, text])
        XCTAssertEqual(TimelineTrackOrder.reconnecting(detached, to: original, in: [music, text]), [original, music, text])
    }

    func testPreviewOptimizerKeepsLinkedAudioFadeAndDetachBoundaries() throws {
        var first = EditClip(fileName: "source.mov", sourceDuration: 8, end: 4)
        var second = EditClip(fileName: "source.mov", sourceDuration: 8, start: 4, end: 8)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 1)
        var cue = try XCTUnwrap(first.linkedOriginalCue(at: 0, laneID: UUID()))
        cue.fadeOutDuration = 1
        first.originalAudioSettings = LinkedOriginalAudioSettings(cue: cue)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
        first.originalAudioSettings = nil
        second.originalAudioDetached = true
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    @MainActor
    func testCompositionUsesOneOriginalAudioPathBeforeAndAfterDetach() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "원본 소리 합성", clips: [])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let silent = folder.appendingPathComponent("silent.mp4")
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: silent)
        let sound = try library.soundEffect("팝", projectID: project.id)
        let soundAsset = AVURLAsset(url: library.projectFile(sound, projectID: project.id))
        let videoAsset = AVURLAsset(url: silent)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let soundTracks = try await soundAsset.loadTracks(withMediaType: .audio)
        let videoSource = try XCTUnwrap(videoTracks.first)
        let soundSource = try XCTUnwrap(soundTracks.first)
        let videoRange = try await videoSource.load(.timeRange)
        let soundRange = try await soundSource.load(.timeRange)
        let mux = AVMutableComposition()
        let muxVideo = try XCTUnwrap(mux.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let muxAudio = try XCTUnwrap(mux.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try muxVideo.insertTimeRange(videoRange, of: videoSource, at: .zero)
        let length = CMTimeMinimum(soundRange.duration, videoRange.duration)
        try muxAudio.insertTimeRange(CMTimeRange(start: soundRange.start, duration: length), of: soundSource, at: .zero)
        let source = folder.appendingPathComponent("with_audio.mov")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: mux, presetName: AVAssetExportPresetPassthrough))
        exporter.outputURL = source; exporter.outputFileType = .mov
        await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
        guard exporter.status == .completed else { throw exporter.error ?? ExportError.exportFailed }

        let clip = EditClip(fileName: source.lastPathComponent, sourceDuration: videoRange.duration.seconds, end: videoRange.duration.seconds)
        project.clips = [clip]
        func audibleTrackCount(_ result: CompositionResult) -> Int {
            result.composition.tracks(withMediaType: .audio).filter { !$0.segments.allSatisfy { $0.isEmpty } }.count
        }

        let direct = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(direct), 1)
        var cue = try XCTUnwrap(project.audioCue(id: clip.id))
        cue.fadeInDuration = 0.05
        project.storeAudioCueSettings(cue)
        let edited = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(edited), 1)
        cue.muted = true
        project.storeAudioCueSettings(cue)
        let muted = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(muted), 0)

        cue.muted = nil
        cue.kind = "originalDetached"; cue.trackID = cue.id
        cue.file = sound; cue.sourceStart = soundRange.start.seconds; cue.length = length.seconds
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id, replacement: cue))
        let detached = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(detached), 1)
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id, preferredCueID: cue.id))
        let reconnected = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(reconnected), 1)
        XCTAssertTrue(project.cues?.isEmpty == true)
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id))
        let deleted = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(deleted), 0)
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id))
        let restored = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(restored), 1)
    }

    func testAudioCatalogPreservesGeneratedFilesAndSearch() throws {
        XCTAssertEqual(AudioCatalog.music.count, 50)
        XCTAssertEqual(AudioCatalog.effects.count, 58)
        XCTAssertEqual(Set(AudioCatalog.all.map(\.id)).count, 108)
        XCTAssertEqual(Set(AudioCatalog.all.map(\.fileName)).count, 108)
        XCTAssertEqual(AudioCatalog.music.first?.fileName, "frame_bgm_v2_0.caf")
        XCTAssertEqual(AudioCatalog.effects.first?.title, "팝")
        XCTAssertEqual(AudioCatalog.effects[8].title, "버튼 톡")
        XCTAssertEqual(AudioCatalog.effects[8].fileName, "frame_sfx_8.caf")
        XCTAssertEqual(AudioCatalog.effects.last?.fileName, "frame_sfx_57.caf")
        #if JG_LITE_RESOURCES
        XCTAssertEqual(AudioCatalog.libraryMusic.count, 5)
        XCTAssertEqual(AudioCatalog.libraryEffects.count, 10)
        XCTAssertEqual(AudioCatalog.libraryMusic.map(\.index), [0, 5, 10, 15, 20])
        XCTAssertEqual(AudioCatalog.filtered(kind: .music, category: "여행", search: "").count, 1)
        #else
        XCTAssertEqual(AudioCatalog.libraryMusic.count, 50)
        XCTAssertEqual(AudioCatalog.libraryEffects.count, 58)
        XCTAssertEqual(AudioCatalog.filtered(kind: .music, category: "여행", search: "").count, 5)
        #endif
        XCTAssertEqual(AudioCatalog.filtered(kind: .effect, category: "전체", search: "버튼 클릭").map(\.title), ["버튼 톡"])
        XCTAssertEqual(AudioCatalog.filtered(kind: nil, category: "전체", search: "", ids: ["sfx-팝", "missing", "sfx-팝", "music-0"]).map(\.id),
                       ["sfx-팝", "music-0"])
        XCTAssertEqual(AudioCatalog.music[0].duration, 32 * 60 / 90.0, accuracy: 0.0001)
        XCTAssertEqual(AudioCatalog.effects[0].duration, 0.16, accuracy: 0.0001)
    }

    func testAudioEditorRangeMatchesCompositionWithSpeedAndClipping() throws {
        let cue = AudioCue(file: "test.caf", label: "테스트", start: 2, sourceStart: 1, length: 8, speed: 2)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 10, sourceBeginning: 3, projectDuration: 5))
        XCTAssertEqual(range.start, 3)
        XCTAssertEqual(range.sourceStart, 3)
        XCTAssertEqual(range.sourceLength, 4)
        XCTAssertEqual(range.duration, 2)
        XCTAssertEqual(range.end, 5)
        XCTAssertEqual(range.fraction(at: 4), 0.5)
        XCTAssertEqual(range.time(at: 0.75), 4.5)
        XCTAssertEqual(range.fraction(at: 99), 1)
        XCTAssertNil(AudioEditorRange.make(cue: cue, sourceEnd: 1, projectDuration: 5))
        XCTAssertNil(AudioEditorRange.make(cue: cue, sourceEnd: 10, projectDuration: 1))
    }

    @MainActor
    func testPrepareBuiltInAudioKeepsStableFilenameAndReusesValidFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let id = UUID()
        let folder = library.projectFile("placeholder", projectID: id).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let entry = AudioCatalog.effects[0]
        let name = try await library.prepareBuiltInAudio(entry, projectID: id)
        XCTAssertEqual(name, "frame_sfx_0.caf")
        let file = library.projectFile(name, projectID: id)
        let audio = try AVAudioFile(forReading: file)
        XCTAssertGreaterThan(audio.length, 0)
        XCTAssertEqual(Double(audio.length) / audio.processingFormat.sampleRate, entry.duration, accuracy: 0.01)
        let original = try Data(contentsOf: file)
        let second = try await library.prepareBuiltInAudio(entry, projectID: id)
        XCTAssertEqual(name, second)
        XCTAssertEqual(original, try Data(contentsOf: file))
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

    func testWaveformResolutionAndResamplingPreserveTransientPeak() {
        let waveform = AudioWaveform(start: 2, duration: 4, peaks: [0.1, 0.9, 0.2, 0])
        XCTAssertEqual(AudioWaveform.recommendedBinCount(duration: 0.2), 256)
        XCTAssertEqual(AudioWaveform.recommendedBinCount(duration: 30), 4800)
        XCTAssertEqual(AudioWaveform.recommendedBinCount(duration: 3600), 48000)
        XCTAssertEqual(waveform.peak(from: 2, to: 4), 0.9, accuracy: 0.00001)
        XCTAssertEqual(waveform.peak(from: 3.2, to: 3.3), 0.9, accuracy: 0.00001)
        XCTAssertEqual(waveform.peak(from: 4, to: 5), 0.2, accuracy: 0.00001)
        XCTAssertEqual(waveform.peak(from: 5, to: 6), 0)
        XCTAssertEqual(waveform.peak(from: 6, to: 7), 0)
    }

    func testVisibleTimelineAudioSlicePreservesSourceCoordinates() throws {
        let full = try XCTUnwrap(TimelineAudioSlice.make(start: 2, end: 6, center: 4,
                                                        pixelsPerSecond: 20, viewportWidth: 100))
        XCTAssertEqual(full.x, 10)
        XCTAssertEqual(full.width, 80)
        XCTAssertTrue(full.showsStart)
        XCTAssertTrue(full.showsEnd)
        XCTAssertEqual(full.fraction(at: 40), 0.5, accuracy: 0.000001)
        let zoomed = try XCTUnwrap(TimelineAudioSlice.make(start: 2, end: 6, center: 4,
                                                          pixelsPerSecond: 50, viewportWidth: 100))
        XCTAssertEqual(zoomed.x, 0)
        XCTAssertEqual(zoomed.width, 100)
        XCTAssertFalse(zoomed.showsStart)
        XCTAssertFalse(zoomed.showsEnd)
        XCTAssertEqual(zoomed.startFraction, 0.25, accuracy: 0.000001)
        XCTAssertEqual(zoomed.endFraction, 0.75, accuracy: 0.000001)
        XCTAssertEqual(zoomed.fraction(at: 50), 0.5, accuracy: 0.000001)
        XCTAssertNil(TimelineAudioSlice.make(start: 2, end: 6, center: 20,
                                             pixelsPerSecond: 50, viewportWidth: 100))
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

    func testAudioSplitKeepsLaneIdentityAcrossRepeatedSplitsAndEncoding() throws {
        let original = AudioCue(file: "audio.m4a", label: "음악", start: 1, length: 9)
        // 이전 버전의 저장 데이터에는 trackID가 없습니다.
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AudioCue.self, from: data)
        XCTAssertNil(decoded.trackID)
        XCTAssertEqual(decoded.laneID, decoded.id)

        let (left, right) = try XCTUnwrap(decoded.split(at: 4, sourceEnd: 10))
        let (middle, last) = try XCTUnwrap(right.split(at: 7, sourceEnd: 10))
        XCTAssertEqual(Set([left.id, middle.id, last.id]).count, 3)
        XCTAssertEqual(Set([left.laneID, middle.laneID, last.laneID]), [original.id])
        let restored = try JSONDecoder().decode([AudioCue].self, from: JSONEncoder().encode([middle, last]))
        // 첫 클립을 삭제해도 나머지 클립의 트랙과 순서는 변경되지 않습니다.
        XCTAssertEqual(restored.map(\.laneID), [original.id, original.id])
        let key = "cue:" + original.id.uuidString
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: [key], available: restored.map { "cue:" + $0.laneID.uuidString }), [key])
    }

    func testAudioLaneBoundsIgnoreOtherLanesAndPreventOverlap() throws {
        let lane = UUID()
        let selected = AudioLaneSpan(id: UUID(), laneID: lane, start: 3, end: 5)
        let left = AudioLaneSpan(id: UUID(), laneID: lane, start: 0, end: 2)
        let right = AudioLaneSpan(id: UUID(), laneID: lane, start: 8, end: 10)
        let unrelated = AudioLaneSpan(id: UUID(), laneID: UUID(), start: 0, end: 12)
        let spans = [selected, left, right, unrelated]
        XCTAssertEqual(AudioLaneLayout.bounds(for: selected, in: spans, duration: 12), 2...8)
        XCTAssertEqual(AudioLaneLayout.firstFreeStart(after: 5, length: 2, laneID: lane, in: spans, duration: 12), 5)
        XCTAssertEqual(AudioLaneLayout.firstFreeStart(after: 5, length: 4, laneID: lane, in: spans, duration: 16), 10)
        XCTAssertNil(AudioLaneLayout.firstFreeStart(after: 5, length: 4, laneID: lane, in: spans, duration: 12))
        let overlapping = AudioLaneSpan(id: UUID(), laneID: lane, start: 4, end: 6)
        XCTAssertNil(AudioLaneLayout.bounds(for: selected, in: spans + [overlapping], duration: 12))
        let adjacent = AudioLaneSpan(id: UUID(), laneID: lane, start: 5, end: 7)
        XCTAssertEqual(AudioLaneLayout.bounds(for: selected, in: spans + [adjacent], duration: 12), 2...5)
    }

    func testAudioSpeedDraftKeepsOriginalLengthUntilConfirmed() throws {
        let cue = AudioCue(file: "music.m4a", label: "음악", start: 0, length: 14.76, speed: 1)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 14.76, projectDuration: 20))
        var draft = AudioSpeedDraft(cue: cue, range: range)
        XCTAssertFalse(draft.hasChanges)
        draft.selectRate(2)
        XCTAssertEqual(draft.originalDuration, 14.76, accuracy: 0.000001)
        XCTAssertEqual(draft.proposedDuration, 7.38, accuracy: 0.000001)
        XCTAssertEqual(cue.speed, 1)
        XCTAssertTrue(draft.hasChanges)
        draft.selectRate(1)
        XCTAssertEqual(draft.originalDuration, 14.76, accuracy: 0.000001)
        XCTAssertEqual(draft.proposedDuration, 14.76, accuracy: 0.000001)
        XCTAssertFalse(draft.hasChanges)
        draft.selectRate(0.5)
        XCTAssertFalse(draft.fits(maximumDuration: 20))
        XCTAssertTrue(draft.fits(maximumDuration: 30))
        XCTAssertTrue(draft.matches(cue: cue, range: range))
    }

    func testAudioSpeedDraftRejectsStaleClipAndSupportsPreviouslyAppliedRate() throws {
        let cue = AudioCue(file: "music.m4a", label: "음악", start: 2, length: 14.76, speed: 2)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 14.76, projectDuration: 25))
        var draft = AudioSpeedDraft(cue: cue, range: range)
        draft.selectRate(1)
        XCTAssertEqual(draft.originalDuration, 7.38, accuracy: 0.000001)
        XCTAssertEqual(draft.proposedDuration, 14.76, accuracy: 0.000001)
        XCTAssertTrue(draft.fits(maximumDuration: 23))
        var edited = cue
        edited.start = 3
        let moved = try XCTUnwrap(AudioEditorRange.make(cue: edited, sourceEnd: 14.76, projectDuration: 25))
        XCTAssertFalse(draft.matches(cue: edited, range: moved))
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

    func testBrowseMemoryKeepsAudioFiltersSeparateAndBoundsAnchors() {
        var memory = EditorBrowseMemory()
        memory.audio["음악"] = EditorBrowseFilter(category: "여행", query: "walking")
        memory.audio["효과음"] = EditorBrowseFilter(category: "전환", query: "whoosh")
        memory.audio["즐겨찾기:최근 사용"] = EditorBrowseFilter(category: "전체", query: "wind")
        XCTAssertEqual(memory.audioFilter(for: "음악").query, "walking")
        XCTAssertEqual(memory.audioFilter(for: "효과음").category, "전환")
        XCTAssertEqual(memory.audioFilter(for: "즐겨찾기:즐겨찾기").query, "")
        XCTAssertEqual(memory.audioFilter(for: "즐겨찾기:최근 사용").query, "wind")
        for i in 0...EditorBrowseMemory.maxContexts {
            memory.remember("item", for: EditorBrowseKey(page: "effect.list", search: String(i)))
        }
        XCTAssertNil(memory.anchor(for: EditorBrowseKey(page: "effect.list", search: "0")))
        XCTAssertEqual(memory.anchor(for: EditorBrowseKey(page: "effect.list", search: String(EditorBrowseMemory.maxContexts))), "item")
    }

    func testEditingTemplatesPreserveSourceClipIdsAndAudio() {
        let first = EditClip(fileName:"a.mp4",sourceDuration:3,end:3)
        let second = EditClip(fileName:"b.mp4",sourceDuration:4,end:4)
        let original = EditProject(name:"template",clips:[first,second],
            cues:[AudioCue(file:"music.m4a",label:"music",start:1)])
        XCTAssertEqual(EditTemplate.catalog.count,12)
        for template in EditTemplate.catalog {
            XCTAssertNotNil(ColorFilterCatalog.byID[template.filter],template.id)
            XCTAssertNotNil(TransitionCatalog.byID[template.transition],template.id)
            let result = template.applying(to:original,addTitle:true)
            XCTAssertEqual(result.clips.map(\.id),[first.id,second.id])
            XCTAssertEqual(result.cues,original.cues)
            XCTAssertEqual(result.duration,original.duration,accuracy:0.000001)
            XCTAssertEqual(result.canvas,template.ratio)
            XCTAssertEqual(result.clips[0].transitionTarget,second.id)
            XCTAssertEqual(result.canvasOverlays.count,1)
        }
    }


}
