import XCTest
@testable import VideoEditApp

final class ProjectModelTests: XCTestCase {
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
        XCTAssertEqual(ExportQuality.p720.longEdge, 1280)
        XCTAssertEqual(ExportQuality.p1080.longEdge, 1920)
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
}
