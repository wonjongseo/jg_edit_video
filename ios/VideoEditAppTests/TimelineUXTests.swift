import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class TimelineUXTests: XCTestCase {
    @MainActor
    func testTrackHeaderEdgeScrollDirections() {
        XCTAssertLessThan(TimelineTrackHeaderHoldBridge.edgeStep(y: 0, height: 200), 0)
        XCTAssertEqual(TimelineTrackHeaderHoldBridge.edgeStep(y: 100, height: 200), 0)
        XCTAssertGreaterThan(TimelineTrackHeaderHoldBridge.edgeStep(y: 200, height: 200), 0)
        XCTAssertEqual(TimelineTrackHeaderHoldBridge.edgeStep(y: 0, height: 0), 0)
    }

    func testSharedVideoToolOrder() {
        XCTAssertEqual(SharedVideoTool.allCases.map(\.rawValue),
                       ["분할", "속도", "회전", "크롭", "크기", "위치", "음량", "복제", "삭제", "더보기"])
    }

    func testWorkspaceUpperAndLowerResizeIndependently() {
        let base = EditorWorkspaceHeights.portrait(available: 720, previewFraction: 0.40, workFraction: 0.28)
        let upper = base.movingUpper(by: 40)
        XCTAssertEqual(upper.work, base.work, accuracy: 0.001)
        XCTAssertEqual(upper.preview, base.preview + 40, accuracy: 0.001)
        XCTAssertEqual(upper.timeline, base.timeline - 40, accuracy: 0.001)
        let lower = base.movingLower(by: -40)
        XCTAssertEqual(lower.preview, base.preview, accuracy: 0.001)
        XCTAssertEqual(lower.work, base.work + 40, accuracy: 0.001)
        XCTAssertEqual(lower.timeline, base.timeline - 40, accuracy: 0.001)
    }

    func testWorkspaceResizeClampsAndRestoresStoredFractions() {
        for height: CGFloat in [100, 320, 480, 720, 1024] {
            let base = EditorWorkspaceHeights.portrait(available: height, previewFraction: 0.40, workFraction: 0.28)
            for delta: CGFloat in [-10000, -40, 0, 40, 10000] {
                for layout in [base.movingUpper(by: delta), base.movingLower(by: delta)] {
                    XCTAssertGreaterThanOrEqual(layout.preview + 0.001, layout.minPreview)
                    XCTAssertGreaterThanOrEqual(layout.timeline + 0.001, layout.minTimeline)
                    XCTAssertGreaterThanOrEqual(layout.work + 0.001, layout.minWork)
                    XCTAssertEqual(layout.preview + layout.timeline + layout.work, layout.total, accuracy: 0.001)
                    if layout.total > 0 {
                        let restored = EditorWorkspaceHeights.portrait(available: height,
                            previewFraction: Double(layout.preview / layout.total), workFraction: Double(layout.work / layout.total))
                        XCTAssertEqual(restored.preview, layout.preview, accuracy: 0.001)
                        XCTAssertEqual(restored.work, layout.work, accuracy: 0.001)
                    }
                }
            }
        }
        let landscape = EditorWorkspaceHeights.landscape(available: 400, workFraction: 0.36)
        let moved = landscape.movingLower(by: -25)
        XCTAssertEqual(moved.preview, 0)
        XCTAssertEqual(moved.work, landscape.work + 25, accuracy: 0.001)
        XCTAssertEqual(moved.timeline, landscape.timeline - 25, accuracy: 0.001)
    }

    // The same decoded PIP frame must visibly grow with a draft override, before commit.
    func testTimelinePanDirectionPrioritizesVerticalScrolling() {
        XCTAssertTrue(TimelineWorkspaceMath.prefersHorizontalPan(dx: 80, dy: 8))
        XCTAssertTrue(TimelineWorkspaceMath.prefersHorizontalPan(dx: -80, dy: 8))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 8, dy: 80))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 8, dy: -80))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 30, dy: 30))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 33, dy: 30))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 0, dy: 0))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: .infinity, dy: 1))
    }

    func testTimelineWorkspaceVisibilityAndEdgeScroll() {
        XCTAssertTrue(TimelineWorkspaceMath.isVisible(4...6, center: 5, width: 200, pps: 60))
        XCTAssertFalse(TimelineWorkspaceMath.isVisible(15...16, center: 5, width: 200, pps: 60))
        XCTAssertTrue(TimelineWorkspaceMath.isVisible(8...9, center: 5, width: 200, pps: 60))
        let frame = CGRect(x: 76, y: 0, width: 300, height: 200)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 76, frame: frame), -1)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 226, frame: frame), 0)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 376, frame: frame), 1)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 98, frame: frame), -0.5, accuracy: 0.001)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 0, frame: .zero), 0)
    }

    func testTimelineTrackNamesRoundTripAndHistory() throws {
        var project = EditProject(name: "timeline", clips: [])
        let legacy = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertNil(legacy.timelineTrackNames)
        project.timelineTrackNames = ["main": "메인", "music": "BGM"]
        let restored = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.timelineTrackNames, project.timelineTrackNames)
        let before = EditorSnapshot(clips: [], name: "timeline")
        var after = before
        after.timelineTrackNames = project.timelineTrackNames
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: after), "트랙 이름 변경")
        let history = try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(after))
        XCTAssertEqual(history.timelineTrackNames, after.timelineTrackNames)
    }

    func testTrackHeaderReorderRequiresVerticalMovementAfterHold() {
        XCTAssertFalse(TimelineTrackHeaderHoldBridge.canStartReorder(.zero))
        XCTAssertFalse(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: 0, y: 5)))
        XCTAssertFalse(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: 30, y: 10)))
        XCTAssertTrue(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: 2, y: 12)))
        XCTAssertTrue(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: -2, y: -12)))
    }

    func testCommonEditorGridFitsNormalPanelAndPreservesActionSlots() {
        XCTAssertEqual(EditorActionLayout.columns,4)
        XCTAssertEqual(EditorActionLayout.standardGridHeight,95)
        XCTAssertEqual(EditorActionLayout.copyIndex,4)
        XCTAssertEqual(EditorActionLayout.deleteIndex,6)
        XCTAssertEqual(EditorActionLayout.moreIndex,7)
        let panel = EditorStandardPanelLayout.toolHeight(available: 800)
        XCTAssertLessThanOrEqual(44+2+EditorActionLayout.standardGridHeight+4,panel)
    }

    func testStandardToolPanelAndTimelineGeometryRemainBounded() {
        XCTAssertEqual(EditorStandardPanelLayout.toolHeight(available: 800),145)
        XCTAssertEqual(EditorStandardPanelLayout.toolHeight(available: 400),120)
        XCTAssertEqual(EditorStandardPanelLayout.toolHeight(available: 200),76)
        XCTAssertEqual(EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: nil,focused: false),320)
        XCTAssertEqual(EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: 260,focused: false),260)
        XCTAssertEqual(EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: 260,focused: false,translation: 20),240)
        let focused = EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: 260,focused: true)
        XCTAssertGreaterThan(focused,320)
        XCTAssertLessThanOrEqual(focused+EditorStandardPanelLayout.toolHeight(available: 800)+168,800)
    }

    func testCompactBottomPanelOnlyReservesSpaceForVisibleTools() {
        typealias Layout = EditorStandardPanelLayout
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .navigation), 58)
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .inspectorCollapsed), 88)
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .inspectorExpanded), 136)
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .trackEditing), 145)
        XCTAssertEqual(Layout.toolHeight(available: 400, mode: .navigation), 58)
        XCTAssertEqual(Layout.toolHeight(available: 400, mode: .trackEditing), 120)
        let normalTimeline = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: false, mode: .navigation)
        let trackTimeline = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: false, mode: .trackEditing)
        XCTAssertEqual(normalTimeline, trackTimeline)
        let focusedNavigation = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: true, mode: .navigation)
        let focusedEditing = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: true, mode: .trackEditing)
        XCTAssertGreaterThan(focusedNavigation, focusedEditing)
        XCTAssertLessThanOrEqual(focusedNavigation + Layout.toolHeight(available: 800, mode: .navigation) + 168, 800)
    }

    func testDetailWorkspaceExpansionKeepsStoredRatioAndClamps() {
        let stored = 0.61
        let base = EditorDetailWorkspaceMath.base(stored: stored,fallback: 0.65,expanded: false)
        XCTAssertEqual(base,stored)
        let expanded = EditorDetailWorkspaceMath.base(stored: stored,fallback: 0.65,expanded: true)
        let normalFraction = StickerPanelLayout.fraction(base,available: 700,landscape: false)
        let expandedFraction = StickerPanelLayout.fraction(expanded,available: 700,landscape: false)
        XCTAssertGreaterThan(expandedFraction,normalFraction)
        XCTAssertLessThanOrEqual(expandedFraction,0.8)
        XCTAssertEqual(EditorDetailWorkspaceMath.base(stored: stored,fallback: 0.65,expanded: false),stored)
        XCTAssertEqual(EditorDetailWorkspaceMath.base(stored: .nan,fallback: 0.65,expanded: false),0.65)
    }

    func testExistingTimelineMarkerSelectsExactSourceKeyWithoutMutation() throws {
        let id = UUID()
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time: 2,x: 0.5,y: 0.5),MotionPoint(time: 5.123,x: 0.8,y: 0.4),MotionPoint(time: 8,x: 0.4,y: 0.5)]
        let draft = VisualMotionDraft(target: .main(id),label: "영상",timelineStart: 10,duration: 3,
            origin: 2,rate: 2,fallback: VisualMotionValue(),tracks: tracks)
        let global = draft.globalTime(5.123)
        XCTAssertEqual(try XCTUnwrap(draft.existingMarkerKey(at: global)),5.123,accuracy: 0.000001)
        XCTAssertEqual(draft.existingMarkerKey(at: 10),2)
        XCTAssertEqual(draft.existingMarkerKey(at: 13),8)
        XCTAssertNil(draft.existingMarkerKey(at: global+0.01))
        XCTAssertNil(draft.existingMarkerKey(at: 9))
        XCTAssertNil(draft.existingMarkerKey(at: .nan))
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.tracks,tracks)
    }

    func testDetailWorkspaceSelectedTimeAndDirectValueInput() throws {
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 3,range: 5...10),0)
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 7.5,range: 5...10),0.5)
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 12,range: 5...10),1)
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 5,range: 5...5),0)
        XCTAssertEqual(try XCTUnwrap(EditorDetailWorkspaceMath.number(" 150,5 ",range: 0.25...4,multiplier: 100)),1.505,accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(EditorDetailWorkspaceMath.number("-30",range: -360...360,multiplier: 1)),-30)
        XCTAssertNil(EditorDetailWorkspaceMath.number("NaN",range: 0...1,multiplier: 1))
        XCTAssertNil(EditorDetailWorkspaceMath.number("101",range: 0...1,multiplier: 100))
        XCTAssertNil(EditorDetailWorkspaceMath.number("abc",range: 0...1,multiplier: 1))
    }

    func testTimelineOverlayDraftCrossesFixedPlayheadWithoutChangingOriginal() {
        let playhead = 5.0
        let duration = 12.0
        let item = CanvasOverlay(text: "자막", x: 0.5, y: 0.5, visibleFrom: 1, visibleUntil: 3)
        let original = item.interval(duration: duration)
        for (delta, expectedVisible) in [(0.0, false), (2.5, true), (6.0, false), (2.5, true), (-10.0, false), (20.0, false)] {
            let range = TimelineMath.movedRange(start: original.lowerBound, end: original.upperBound,
                                                delta: delta, within: 0...duration)
            let preview = item.applyingTimelineRange(range, movingFrom: original.lowerBound)
            XCTAssertEqual(preview.interval(duration: duration), range)
            XCTAssertEqual(preview.interval(duration: duration).contains(playhead), expectedVisible)
            XCTAssertEqual(preview.id, item.id)
            XCTAssertEqual(preview.text, item.text)
            XCTAssertEqual(range.upperBound - range.lowerBound, 2, accuracy: 0.000001)
            XCTAssertGreaterThanOrEqual(range.lowerBound, 0)
            XCTAssertLessThanOrEqual(range.upperBound, duration)
            XCTAssertEqual(item.interval(duration: duration), 1...3)
        }
    }

    func testTimelineTrackOrderMovesAndPreservesProjectData() throws {
        let items = ["pip:1", "overlay:2", "music", "cue:3"]
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: ["music", "deleted", "music"], available: items),
                       ["music", "pip:1", "overlay:2", "cue:3"])
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: -22, rowPitch: 42, count: 4), 0)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: 90, rowPitch: 42, count: 4), 3)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 3, translation: 999, rowPitch: 42, count: 4), 3)
        let order = TimelineTrackOrder.moving("overlay:2", to: 3, in: items)
        XCTAssertEqual(order, ["pip:1", "music", "cue:3", "overlay:2"])
        XCTAssertEqual(TimelineTrackOrder.moving("missing", to: 0, in: items), items)
        var project = EditProject(name: "테스트", clips: [])
        project.overlays = [CanvasOverlay(text: "A", x: 0.3, y: 0.7), CanvasOverlay(text: "B", x: 0.5, y: 0.5)]
        let original = project.canvasOverlays
        XCTAssertNil(project.timelineTrackOrder)
        project.timelineTrackOrder = order
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.timelineTrackOrder, order)
        XCTAssertEqual(decoded.canvasOverlays, original)
        let snapshot = EditorSnapshot(clips: [], timelineTrackOrder: order, name: "테스트")
        XCTAssertEqual(try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(snapshot)).timelineTrackOrder, order)
    }

    func testPanelResizeUsesOriginalFractionForEveryCumulativeDragSample() {
        let samples: [CGFloat] = [-14, -28, -70, -35, 0]
        let expected: [CGFloat] = [0.67, 0.69, 0.75, 0.70, 0.65]
        for (movement, fraction) in zip(samples, expected) {
            XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: movement), fraction, accuracy: 0.0001)
        }
        let committed = StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -70)
        XCTAssertEqual(StickerPanelLayout.fraction(Double(committed), available: 700, landscape: false), committed, accuracy: 0.0001)
    }

    func testTimelineTrackOrderUsesVariableRowHeights() {
        let pitches: [CGFloat] = [42, 108, 54, 42]
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 0, translation: 30, rowPitches: pitches), 0)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 0, translation: 50, rowPitches: pitches), 1)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: 50, rowPitches: pitches), 2)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 2, translation: -90, rowPitches: pitches), 1)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 3, translation: -999, rowPitches: pitches), 0)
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

    func testAdvancedRetimeAndFreezePreserveTimelineIdentityAndShiftUnlockedTracks() {
        let clip = EditClip(fileName:"original.mp4",sourceDuration:8,start:2,end:6)
        let other = EditClip(fileName:"other.mp4",sourceDuration:3,end:3)
        var project = EditProject(name:"advanced",clips:[clip,other],
            cues:[AudioCue(file:"sound.m4a",label:"sound",start:4.5)])
        let updated = DerivedClipEdit.retimed(clip,file:"new.mp4",duration:2,label:"속도 곡선",
                                             timeMap:{ ($0-2)/2 })
        XCTAssertTrue(project.replaceRetime(original:clip,updated:updated))
        XCTAssertEqual(project.clips.map(\.id),[clip.id,other.id])
        XCTAssertEqual(project.duration,5,accuracy:0.000001)
        XCTAssertEqual(project.cues?.first?.start,2.5)
        XCTAssertFalse(project.replaceRetime(original:clip,updated:updated))
        let frozen = DerivedClipEdit.freeze(updated,file:"still.mp4",seconds:1,duration:2)
        XCTAssertTrue(project.insertFreeze(original:updated,frozen:frozen,at:1))
        XCTAssertEqual(project.clips.map(\.fileName),["new.mp4","still.mp4","new.mp4","other.mp4"])
        XCTAssertEqual(project.clips[0].end,1,accuracy:0.000001)
        XCTAssertEqual(project.clips[2].start,1,accuracy:0.000001)
        XCTAssertTrue(project.clips[1].originalAudioDetached == true)
        XCTAssertEqual(project.duration,7,accuracy:0.000001)
        XCTAssertEqual(project.cues?.first?.start,4.5)
    }

    func testBottomToolOffsetRestoresIndependentlyByModeAndSession() {
        let memory = EditorBrowseMemory()
        let viewCopy = memory
        XCTAssertEqual(memory.toolOffset(for: "easy"), 0)
        memory.rememberToolOffset(137.5, for: "easy")
        memory.rememberToolOffset(284.25, for: "pro")
        XCTAssertEqual(viewCopy.toolOffset(for: "easy"), 137.5)
        XCTAssertEqual(viewCopy.toolOffset(for: "pro"), 284.25)
        memory.rememberToolOffset(.nan, for: "easy")
        memory.rememberToolOffset(-4, for: "easy")
        XCTAssertEqual(memory.toolOffset(for: "easy"), 137.5)
        XCTAssertEqual(EditorBrowseMemory.clampedToolOffset(137.5, maximum: 90), 90)
        XCTAssertEqual(EditorBrowseMemory.clampedToolOffset(137.5, maximum: -10), 0)
        XCTAssertEqual(EditorBrowseMemory.clampedToolOffset(.infinity, maximum: 90), 0)
        XCTAssertEqual(EditorBrowseMemory().toolOffset(for: "easy"), 0)
        memory.rememberToolOffset(0, for: "easy")
        XCTAssertEqual(viewCopy.toolOffset(for: "easy"), 0)
    }

    func testBrowseMemoryIsolatedByPageCategorySearchAndSession() {
        let memory = EditorBrowseMemory()
        let effects = EditorBrowseKey(page: "effect.list", category: "빛", search: "")
        let searched = EditorBrowseKey(page: "effect.list", category: "search", search: "빛")
        let music = EditorBrowseKey(page: "audio:음악", category: "전체")
        let sound = EditorBrowseKey(page: "audio:효과음", category: "전체")
        memory.remember("e-17", for: effects)
        memory.remember("e-42", for: searched)
        memory.remember("music-3", for: music)
        memory.remember("sfx-19", for: sound)
        // 목록이 사라질 때 들어오는 nil, 더 이상 존재하지 않는 항목은 이전 상태를 덮지 않습니다.
        memory.remember(nil, for: effects)
        memory.remember("invalid", for: effects, validIDs: ["e-17"])
        XCTAssertEqual(memory.anchor(for: effects), "e-17")
        XCTAssertEqual(memory.anchor(for: searched), "e-42")
        XCTAssertEqual(memory.anchor(for: music), "music-3")
        XCTAssertEqual(memory.anchor(for: sound), "sfx-19")
        XCTAssertNil(memory.anchor(for: effects, validIDs: ["other"]))
        XCTAssertNil(EditorBrowseMemory().anchor(for: effects))
    }

    func testMainClipToolNavigationReturnsToImmediateParent() {
        XCTAssertNil(MainClipTool.actions.parent)
        XCTAssertEqual(MainClipTool.more.parent, .actions)
        XCTAssertEqual(MainClipTool.order.parent, .more)
        XCTAssertEqual(MainClipTool.speed.parent, .actions)
        XCTAssertEqual(MainClipTool.rotation.parent, .actions)
    }

    func testStreamlinedWorkspaceKeepsOneToolRowAndTrackSpace() {
        for height: CGFloat in [0, 100, 180, 260, 400, 720] {
            for landscape in [false, true] {
                for quick in [false, true] {
                    for transitions in [false, true] {
                        let base = EditorWorkspaceHeights.streamlined(available: height, landscape: landscape,
                            quick: quick, previewFraction: 0.4, workFraction: 0.28,
                            mainLaneHeight: 56, hasTransitions: transitions)
                        for delta: CGFloat in [-10000, 0, 10000] {
                            let value = base.movingUpper(by: delta).movingLower(by: quick ? 0 : delta)
                            XCTAssertEqual(value.preview + value.work + value.timeline, value.total, accuracy: 0.001)
                            XCTAssertGreaterThanOrEqual(value.timeline + 0.001, value.minTimeline)
                            XCTAssertGreaterThanOrEqual(value.preview + 0.001, value.minPreview)
                            XCTAssertGreaterThanOrEqual(value.work + 0.001, value.minWork)
                            if quick && value.total >= 133 { XCTAssertEqual(value.work, 52, accuracy: 0.001) }
                        }
                    }
                }
            }
        }
    }

    func testDynamicTimelineZoomFitsLongProjectsWithoutChangingPlayhead() {
        for duration: Double in [0.2, 1, 10, 60, 600, 3600, 86400] {
            for width: CGFloat in [100, 200, 300, 550, 1024] {
                let minimum = TimelineZoomLayout.minimum(duration: duration, width: width)
                let fit = TimelineZoomLayout.fit(duration: duration, width: width)
                XCTAssertGreaterThanOrEqual(fit, minimum)
                XCTAssertLessThanOrEqual(fit, TimelineZoomLayout.maximum)
                XCTAssertLessThanOrEqual(CGFloat(duration) * fit * 60, width + 0.001)
                for playhead in [0, duration / 3, duration] {
                    let center = TimelineZoomLayout.center(playhead: playhead, offset: 0, duration: duration, width: width, zoom: fit)
                    XCTAssertEqual(center, duration / 2, accuracy: 0.001)
                    let x = width / 2 + CGFloat(playhead - center) * 60 * fit
                    XCTAssertGreaterThanOrEqual(x, 0)
                    XCTAssertLessThanOrEqual(x, width)
                }
                let interval = TimelineZoomLayout.tickInterval(pps: fit * 60)
                XCTAssertGreaterThanOrEqual(CGFloat(interval) * fit * 60 + 0.001, 48)
            }
        }
        XCTAssertEqual(TimelineZoomLayout.maximum, 32)
    }

    func testFlatToolbarUsesSharedMetrics() {
        XCTAssertEqual(EditorToolbarMetrics.iconSize, 15)
        XCTAssertEqual(EditorToolbarMetrics.labelSize, 9)
        XCTAssertEqual(EditorToolbarMetrics.height, 44)
        XCTAssertEqual(EditorToolbarMetrics.width, 64)
    }

    func testCenteredTransportKeepsPlaybackAtExactCenter() {
        for precision in [false, true] {
            for width: CGFloat in [0, 80, 132, 240, 282, 308, 320, 440, 768] {
                let layout = EditorCenteredTransportLayout(width: width, precision: precision)
                XCTAssertEqual(layout.centerWidth + 2 * layout.sideWidth, width, accuracy: 0.001)
                XCTAssertEqual(layout.sideWidth + layout.centerWidth / 2, width / 2, accuracy: 0.001)
                XCTAssertLessThanOrEqual(layout.historyButtonWidth * 2, layout.sideWidth + 0.001)
                if width >= 308 {
                    XCTAssertEqual(layout.historyButtonWidth, 44, accuracy: 0.001)
                    XCTAssertEqual(layout.transportButtonWidth, 44, accuracy: 0.001)
                }
            }
        }
    }

    func testInlineBoundariesDoNotReserveAnExtraTimelineRow() {
        for landscape in [false, true] {
            let withStrip = EditorWorkspaceHeights.streamlined(available: 440, landscape: landscape, quick: true,
                previewFraction: 0.4, workFraction: 0.25, mainLaneHeight: 56, hasTransitions: true)
            let inline = EditorWorkspaceHeights.streamlined(available: 440, landscape: landscape, quick: true,
                previewFraction: 0.4, workFraction: 0.25, mainLaneHeight: 56, hasTransitions: false)
            XCTAssertEqual(withStrip.minTimeline - inline.minTimeline, 40, accuracy: 0.001)
            XCTAssertEqual(inline.work, 52, accuracy: 0.001)
        }
    }


}
