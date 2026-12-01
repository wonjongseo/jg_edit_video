import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class TransitionTests: XCTestCase {
    func testAllClipsScopeToggleAloneDoesNotEraseTransitions() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        let third = EditClip(fileName: "third.mov", sourceDuration: 4, end: 4)
        second.transitionOut = "dissolve"; second.transitionTarget = third.id
        second.transitionBefore = 0.2; second.transitionAfter = 0.2
        let clips = [first, second, third]
        var draft = TransitionEditDraft(left: first, right: second, existing: nil)
        XCTAssertFalse(draft.allBoundaries)
        draft.allBoundaries = true
        XCTAssertEqual(draft.applying(to: clips), clips)
        draft.kind = "slide_left"
        let applied = draft.applying(to: clips)
        XCTAssertEqual(applied[0].transitionOut, "slide_left")
        XCTAssertEqual(applied[1].transitionOut, "slide_left")
        XCTAssertNil(applied[2].transitionOut)
        XCTAssertEqual(applied.map(\.duration), clips.map(\.duration))
    }

    func testTransitionCatalogAndDraftPreserveTimeline() throws {
        XCTAssertEqual(TransitionCatalog.entries.count, 48)
        XCTAssertEqual(Set(TransitionCatalog.entries.map(\.id)).count, 48)
        let legacy = ["fade_black","fade_white","slide_left","slide_right","slide_up","slide_down","zoom","blur","spin","wipe"]
        XCTAssertTrue(legacy.allSatisfy { TransitionCatalog.byID[$0] != nil })
        XCTAssertTrue(TransitionCatalog.filtered(category:"전체",search:"디졸브",favorites:[]).contains { $0.id == "dissolve" })
        XCTAssertEqual(TransitionCatalog.filtered(category:"즐겨찾기",search:"",favorites:["glitch"]).map(\.id), ["glitch"])

        var a = EditClip(fileName:"a",sourceDuration:5,start:1,end:4)
        let b = EditClip(fileName:"b",sourceDuration:4,end:4)
        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
        a.tintFilter = "warm"
        a.transitionOut = "fade_black"; a.transitionTarget = b.id; a.transitionDuration = 0.6
        let source = [a,b,c]
        let existing = try XCTUnwrap(TransitionTiming.resolved(source)[0])
        var draft = TransitionEditDraft(left:a,right:b,existing:existing)
        XCTAssertEqual(draft.applying(to:source),source)
        draft.kind = "slide_left"; draft.before = 0.7; draft.after = 0.25
        let edited = draft.applying(to:source)
        XCTAssertEqual(edited[0].transitionTarget,b.id)
        XCTAssertEqual(edited[0].transitionBefore,0.7)
        XCTAssertEqual(edited[0].transitionAfter,0.25)
        XCTAssertEqual(edited[0].tintFilter,"warm")
        XCTAssertEqual(edited[0].start,a.start)
        XCTAssertEqual(edited[0].end,a.end)
        XCTAssertEqual(edited[1],b)
        XCTAssertEqual(edited[2],c)
        XCTAssertEqual(edited.map(\.duration),source.map(\.duration))
        XCTAssertEqual(try JSONDecoder().decode([EditClip].self,from:JSONEncoder().encode(edited)), edited)
        XCTAssertEqual(draft.applying(to:[b,a,c]), [b,a,c])
        draft.allBoundaries = true
        let all = draft.applying(to:source)
        XCTAssertEqual(all[1].transitionTarget,c.id)
        XCTAssertNil(all[2].transitionTarget)
        draft.kind = nil
        XCTAssertTrue(draft.applying(to:all).allSatisfy { $0.transitionOut == nil })
    }

    func testTransitionTimingClampsAndAvoidsAdjacentOverlap() throws {
        var a = EditClip(fileName:"a",sourceDuration:3,end:3)
        var b = EditClip(fileName:"b",sourceDuration:1,end:1)
        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
        a.transitionOut = "dissolve"; a.transitionTarget = b.id
        a.transitionBefore = 8; a.transitionAfter = 1
        b.transitionOut = "zoom"; b.transitionTarget = c.id
        b.transitionBefore = 1; b.transitionAfter = 0
        let timings = TransitionTiming.resolved([a,b,c])
        let first = try XCTUnwrap(timings[0]), second = try XCTUnwrap(timings[1])
        XCTAssertEqual(first.before,3,accuracy:0.001)
        XCTAssertEqual(first.after+second.before,1,accuracy:0.001)
        XCTAssertEqual(second.after,0)
        a.transitionBefore = .nan
        XCTAssertEqual(TransitionTiming.raw(left:a,right:b)?.before,0)
        a.transitionTarget = c.id
        XCTAssertNil(TransitionTiming.raw(left:a,right:b))
    }

    func testAllTransitionRenderersPreserveEndpointsAndOpaqueFrames() throws {
        let bounds = CGRect(x:0,y:0,width:64,height:36)
        let a = CIImage(color:CIColor(red:1,green:0.1,blue:0.2)).cropped(to:bounds)
        let b = CIImage(color:CIColor(red:0.2,green:0.8,blue:1)).cropped(to:bounds)
        let context = CIContext(options:[.useSoftwareRenderer:true])
        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        func pixels(_ image: CIImage) -> [UInt8] {
            var data = [UInt8](repeating:0,count:64*36*4)
            data.withUnsafeMutableBytes { bytes in
                if let buffer = bytes.baseAddress {
                    context.render(image,toBitmap:buffer,rowBytes:64*4,bounds:bounds,format:.RGBA8,colorSpace:space)
                }
            }
            return data
        }
        let original = pixels(a), destination = pixels(b)
        for entry in TransitionCatalog.entries {
            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:0)),original,entry.id)
            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:1)),destination,entry.id)
            for progress in [0.15,0.5,0.85] {
                let data = pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:progress))
                let opaque = stride(from:3,to:data.count,by:4).filter { data[$0] >= 250 }.count
                XCTAssertGreaterThan(opaque,Int(64*36*0.98),entry.id)
                if entry.id != "fade_black" {
                    let nonBlack = stride(from:0,to:data.count,by:4).filter { max(data[$0],max(data[$0+1],data[$0+2])) > 20 }.count
                    XCTAssertGreaterThan(nonBlack,Int(64*36*0.98),entry.id)
                }
            }
        }
    }

    func testPreviewOptimizerPreservesIncomingTransitionDuration() {
        var before = EditClip(fileName: "before.mov", sourceDuration: 5, end: 5)
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 0.2)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 0.2, end: 10)
        before.transitionOut = "fade_black"
        before.transitionTarget = first.id
        XCTAssertEqual(PreviewClipOptimizer.coalesced([before, first, second]).count, 3)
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

    func testDuplicateMaintainsActualTransitionBoundaryAndUniqueEffects() throws {
        var first = EditClip(fileName: "a.mp4", sourceDuration: 5, start: 1, end: 4)
        let second = EditClip(fileName: "b.mp4", sourceDuration: 3, end: 3)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionBefore = 0.2; first.transitionAfter = 0.3
        first.additionalEffects = [ClipEffect(kind: "invert", end: 1)]
        var project = EditProject(name: "duplicate", clips: [first, second])
        project.cues = [AudioCue(file: "music.m4a", label: "music", start: 3)]
        let copy = try XCTUnwrap(project.duplicateMainClip(id: first.id))
        XCTAssertEqual(project.clips.map(\.id), [first.id, copy.id, second.id])
        XCTAssertEqual(copy.fileName, first.fileName)
        XCTAssertEqual(copy.start, first.start)
        XCTAssertEqual(copy.duration, first.duration)
        XCTAssertNil(project.clips[0].transitionOut)
        XCTAssertNil(project.clips[0].transitionTarget)
        XCTAssertEqual(copy.transitionTarget, second.id)
        XCTAssertEqual(copy.transitionOut, "dissolve")
        XCTAssertNotEqual(copy.additionalEffects?.first?.id, first.additionalEffects?.first?.id)
        XCTAssertEqual(project.cues?.first?.start, 6)
        XCTAssertEqual(project.duration, 9, accuracy: 0.001)
        XCTAssertTrue(CompositionBuilder.requiresAlternatingMainVideoTracks(project.clips))
        XCTAssertEqual(PreviewFrameTime.repeatedSourceBoundary(3, clips: project.clips, frameDuration: 1.0 / 30), 3 + 1.0 / 60, accuracy: 0.000001)
        XCTAssertEqual(PreviewFrameTime.repeatedSourceBoundary(2.9, clips: project.clips, frameDuration: 1.0 / 30), 2.9)
        let contiguous = EditClip(fileName: first.fileName, sourceDuration: 5, start: 4, end: 5)
        XCTAssertFalse(CompositionBuilder.requiresAlternatingMainVideoTracks([first, contiguous]))
    }

    func testMediaBoundaryGroupsKeepEndpointsAndTransitionsAccessible() {
        var first = EditClip(fileName: "a.mp4", sourceDuration: 1, end: 1)
        let second = EditClip(fileName: "b.mp4", sourceDuration: 1, end: 1)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionBefore = 0.2; first.transitionAfter = 0.2
        let clips = [first, second]
        for scale: CGFloat in [5, 10, 40, 80] {
            let groups = TimelineMediaBoundary.groups(in: clips, center: 1, width: 240, pixelsPerSecond: scale)
            let boundaries = groups.flatMap(\.boundaries)
            XCTAssertEqual(boundaries.map(\.id), [0, 1, 2])
            XCTAssertNil(boundaries[0].leftID)
            XCTAssertEqual(boundaries[0].rightID, first.id)
            XCTAssertTrue(boundaries[1].isInterior)
            XCTAssertTrue(boundaries[1].hasTransition)
            XCTAssertEqual(boundaries[1].rightID, second.id)
            XCTAssertNil(boundaries[2].rightID)
            for (a, b) in zip(groups, groups.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.x - a.x, 40)
            }
        }
        let single = TimelineMediaBoundary.groups(in: [second], center: 0.5, width: 240, pixelsPerSecond: 60)
        XCTAssertEqual(single.flatMap(\.boundaries).map(\.id), [0, 1])
        XCTAssertTrue(TimelineMediaBoundary.groups(in: [], center: 0, width: 240, pixelsPerSecond: 60).isEmpty)
    }

    func testTransitionButtonsKeepSeparateTouchTargetsAtSmallZoom() {
        let clips = (0..<4).map { index in
            EditClip(fileName: "\(index).mp4", sourceDuration: 1, end: 1)
        }
        let compact = TimelineTransitionBoundary.visible(in: clips, center: 2, width: 220, pixelsPerSecond: 10)
        XCTAssertEqual(compact.map(\.x), [100, 110, 120])
        let chosen = TimelineTransitionBoundary.buttonIDs(compact, selected: clips[0].id, width: 220)
        XCTAssertEqual(chosen, Set([clips[0].id]))
        let expanded = TimelineTransitionBoundary.visible(in: clips, center: 2, width: 220, pixelsPerSecond: 60)
        XCTAssertEqual(TimelineTransitionBoundary.buttonIDs(expanded, selected: clips[0].id, width: 220).count, 3)
    }


}
