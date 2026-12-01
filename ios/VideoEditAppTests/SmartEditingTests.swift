import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class SmartEditingTests: XCTestCase {
    func testSmartSilencePlanUsesSourceRangeAndPreservesOriginal() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 10, start: 2, end: 8, speed: 2)
        var peaks = [Float](repeating: 0.4, count: 1000)
        for i in 300..<600 { peaks[i] = 0 }
        let waveform = AudioWaveform(start: 0, duration: 10, peaks: peaks)
        let ranges = try XCTUnwrap(waveform.smartEditRanges(clipStart: clip.start, clipEnd: clip.end, speed: clip.speed, mode: .silence))
        XCTAssertEqual(ranges.count, 2)
        let plan = SmartClipEditPlan(original: clip, mode: .silence, ranges: ranges)
        XCTAssertEqual(plan.removedDuration, 1.26, accuracy: 0.001)
        let next = EditClip(fileName: "b.mp4", sourceDuration: 4, end: 4)
        var project = EditProject(name: "smart", clips: [clip, next])
        XCTAssertTrue(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.clips.count, 3)
        XCTAssertEqual(project.clips[0].id, clip.id)
        XCTAssertEqual(project.clips[0].fileName, clip.fileName)
        XCTAssertEqual(project.clips[1].fileName, clip.fileName)
        XCTAssertEqual(project.clips[0].start, 2, accuracy: 0.001)
        XCTAssertEqual(project.clips[0].end, 3.24, accuracy: 0.001)
        XCTAssertEqual(project.clips[1].start, 5.76, accuracy: 0.001)
        XCTAssertEqual(project.clips[1].end, 8, accuracy: 0.001)
        XCTAssertEqual(project.clips.last, next)
        XCTAssertEqual(project.duration, 7 - plan.removedDuration, accuracy: 0.001)
        let after = project.clips
        XCTAssertFalse(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.clips, after)
        var complex = EditProject(name: "complex", clips: [clip])
        complex.overlays = [CanvasOverlay(text: "keep", x: 0.5, y: 0.5)]
        XCTAssertTrue(complex.applySmartClipEdit(plan))
        XCTAssertEqual(complex.clips.count, 2)
        XCTAssertEqual(complex.canvasOverlays.count, 2)
        XCTAssertEqual(complex.duration, 3 - plan.removedDuration, accuracy: 0.001)
        XCTAssertNil(AudioWaveform(start: 0, duration: 10, peaks: Array(repeating: 0, count: 1000))
            .smartEditRanges(clipStart: 2, clipEnd: 8, speed: 2, mode: .silence))
    }

    func testExtendedSmartRipplePreservesUnrelatedAndLockedLayers() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 10, end: 10)
        var project = EditProject(name: "ripple", clips: [clip])
        var before = CanvasOverlay(text: "before", x: 0.5, y: 0.5)
        before.visibleFrom = 0; before.visibleUntil = 2
        var after = CanvasOverlay(text: "after", x: 0.5, y: 0.5)
        after.visibleFrom = 7; after.visibleUntil = 9
        var locked = CanvasOverlay(text: "locked", x: 0.5, y: 0.5)
        locked.visibleFrom = 3; locked.visibleUntil = 7; locked.locked = true
        project.overlays = [before, after, locked]
        let audio = AudioCue(file: "a.caf", label: "voice", start: 1, sourceStart: 2, length: 8)
        project.cues = [audio]
        let plan = SmartClipEditPlan(original: clip, mode: .silence, ranges: [0..<3, 5..<10])
        XCTAssertTrue(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.duration, 8, accuracy: 0.001)
        XCTAssertEqual(project.canvasOverlays[0], before)
        XCTAssertEqual(project.canvasOverlays[1].visibleFrom ?? -1, 5, accuracy: 0.001)
        XCTAssertEqual(project.canvasOverlays[2], locked)
        let pieces = try XCTUnwrap(project.cues)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[1].start, 3, accuracy: 0.001)
        XCTAssertEqual(pieces[1].sourceStart, 6, accuracy: 0.001)
        XCTAssertEqual(pieces[0].laneID, pieces[1].laneID)
    }

    func testSmartTransientSplitKeepsDurationAndRejectsInvalidPlan() throws {
        let clip = EditClip(fileName: "beat.mp4", sourceDuration: 4, end: 4)
        var peaks = [Float](repeating: 0.02, count: 400)
        for index in [100, 200, 300] { peaks[index] = 0.8 }
        let waveform = AudioWaveform(start: 0, duration: 4, peaks: peaks)
        let ranges = try XCTUnwrap(waveform.smartEditRanges(clipStart: 0, clipEnd: 4, speed: 1, mode: .transients))
        XCTAssertEqual(ranges, [0..<1, 1..<2, 2..<3, 3..<4])
        var project = EditProject(name: "split", clips: [clip])
        XCTAssertFalse(project.applySmartClipEdit(SmartClipEditPlan(original: clip, mode: .transients, ranges: [0..<1, 2..<4])))
        XCTAssertTrue(project.applySmartClipEdit(SmartClipEditPlan(original: clip, mode: .transients, ranges: ranges)))
        XCTAssertEqual(project.duration, 4, accuracy: 0.001)
        XCTAssertEqual(project.clips.count, 4)
        XCTAssertEqual(Set(project.clips.map(\.id)).count, 4)
    }


}
