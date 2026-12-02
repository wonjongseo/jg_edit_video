import XCTest
import UIKit
import AVFoundation
@testable import VideoEditApp

final class EditorPerformanceTests: XCTestCase {
    private struct Span: Equatable {
        let id: Int
        let start: Double
        let end: Double
    }

    func testTenThousandIntervalsMatchReferenceAndPreserveLayerOrder() {
        // Deliberately unsorted and densely overlapping, including a long-lived layer.
        let spans = [Span(id:-1,start:0,end:7200)] + (0..<10_000).map { i in
            let start = Double((i*719)%7200)
            return Span(id:i,start:start,end:start+Double(1+i%50))
        }
        let index = FrameIntervalIndex(spans) { ($0.start,$0.end) }
        for time in stride(from:0.0,to:7205,by:17.0) {
            XCTAssertEqual(index.at(time),spans.filter { $0.start <= time && time < $0.end })
            XCTAssertEqual(index.overlapping(from:time,to:time+19),spans.filter { $0.start < time+19 && $0.end > time })
        }
        XCTAssertEqual(index.at(.nan),[])
        XCTAssertEqual(index.overlapping(from:2,to:2),[])
    }

    func testHalfOpenBoundaryAndInvalidRanges() {
        let spans = [Span(id:0,start:1,end:2),Span(id:1,start:2,end:3),Span(id:2,start:2,end:2),Span(id:3,start:.nan,end:3),
                     Span(id:4,start:0,end:3)]
        let index = FrameIntervalIndex(spans) { ($0.start,$0.end) }
        XCTAssertEqual(index.at(2).map(\.id),[1,4])
        XCTAssertEqual(index.at(3),[])
    }

    func testSequentialTenThousandClipsReuseSinglePhysicalTrack() {
        var slots = CompositionTrackSlots()
        for i in 0..<10_000 {
            XCTAssertEqual(slots.reserve(start:CMTime(value:Int64(i),timescale:1),end:CMTime(value:Int64(i+1),timescale:1)),0)
        }
        XCTAssertEqual(slots.ends.count,1)
    }

    func testFiftySimultaneousTracksNeverShareAndThenReuse() {
        var slots = CompositionTrackSlots()
        for time in stride(from:0,to:100,by:10) {
            let group = (0..<50).map { _ in
                slots.reserve(start:CMTime(value:Int64(time),timescale:1),end:CMTime(value:Int64(time+10),timescale:1))
            }
            XCTAssertEqual(Set(group).count,50)
        }
        XCTAssertEqual(slots.ends.count,50)
    }

    func testLongAnimationTimingLoopAndBoundaries() {
        let delays = Array(repeating:0.125,count:4000)
        let timing = FrameAnimationTiming(delays:delays)
        XCTAssertEqual(timing.index(at:0),0)
        XCTAssertEqual(timing.index(at:0.125),1)
        XCTAssertEqual(timing.index(at:499.875),3999)
        XCTAssertEqual(timing.index(at:500),0)
        XCTAssertEqual(timing.index(at:3600.125),801)
        XCTAssertNil(FrameAnimationTiming(delays:[]).index(at:0))
    }

    func testWaveformBlockPeaksMatchEveryReferenceRange() {
        let peaks = (0..<32_768).map { Float(($0*319)%1000)/1000 }
        let waveform = AudioWaveform(start:3600,duration:32768,peaks:peaks)
        for start in stride(from:0,to:32_768,by:97) {
            for length in [1,13,128,129,255,4096] {
                let end = min(peaks.count,start+length)
                XCTAssertEqual(waveform.peak(from:3600+Double(start),to:3600+Double(end)),peaks[start..<end].max() ?? 0)
            }
        }
        XCTAssertEqual(waveform.peak(from:0,to:12),0)
    }

    func testViewportWindowsCoverRequestedRangesWithoutLeavingClip() {
        let cells = TimelineThumbnailGrid.visible(start:3499,end:3515,width:1600,viewportStart:200,viewportWidth:900)
        XCTAssertGreaterThanOrEqual(cells.first!.start,3499)
        XCTAssertLessThanOrEqual(cells.last!.end,3515)
        XCTAssertLessThanOrEqual(cells.first!.start,3501)
        XCTAssertGreaterThanOrEqual(cells.last!.end,3510)
        let wave = TimelineWaveformWindow.visible(start:7199,length:30)
        XCTAssertNotNil(wave)
        XCTAssertLessThanOrEqual(wave!.start,7199)
        XCTAssertGreaterThanOrEqual(wave!.end,7229)
        XCTAssertNil(TimelineWaveformWindow.visible(start:0,length:7200))
    }

    func testThumbnailDensityAndStableScrollIdentity() {
        for pps in [5.0, 30, 120, 600] {
            let width = pps * 7200
            let a = TimelineThumbnailGrid.visible(start: 10, end: 7210, width: width,
                viewportStart: width / 2, viewportWidth: 400)
            let b = TimelineThumbnailGrid.visible(start: 10, end: 7210, width: width,
                viewportStart: width / 2 + 30, viewportWidth: 400)
            XCTAssertGreaterThan(a.count, 3)
            XCTAssertLessThan(a.count, 16)
            XCTAssertFalse(Set(a).intersection(Set(b)).isEmpty)
            for (first, second) in zip(a, a.dropFirst()) {
                XCTAssertEqual(first.end, second.start)
                XCTAssertTrue((40...86).contains((first.end-first.start)*pps))
            }
        }
        XCTAssertTrue(TimelineThumbnailGrid.visible(start:0,end:10,width:600,viewportStart:-500,viewportWidth:300).isEmpty)
        XCTAssertEqual(TimelineThumbnailGrid.visible(start:0,end:0.01,width:4,viewportStart:-2,viewportWidth:100).count,1)
    }

    func testKeyframeSnapHysteresisAndToggle() {
        var snap = TimelineKeyframeSnap(keys: [3, 1, 3, .nan])
        XCTAssertEqual(snap.resolve(1.07,pixelsPerSecond:100,enabled:true),1)
        XCTAssertEqual(snap.resolve(1.14,pixelsPerSecond:100,enabled:true),1)
        XCTAssertEqual(snap.resolve(1.17,pixelsPerSecond:100,enabled:true),1.17)
        XCTAssertEqual(snap.resolve(2.95,pixelsPerSecond:100,enabled:true),3)
        XCTAssertEqual(snap.resolve(2.95,pixelsPerSecond:100,enabled:false),2.95)
        XCTAssertNil(snap.latched)
        XCTAssertEqual(snap.resolve(1.02,pixelsPerSecond:600,enabled:true),1.02)
    }

    func testAudioSpanClampsNativeSampleRangeAndPreservesDelay() throws {
        let start = CMTime(value: 1024, timescale: 44100)
        let available = CMTimeRange(start:start,duration:CMTime(value:44100,timescale:44100))
        let span = try XCTUnwrap(AudioCompositionSpan.make(available:available,requestedStart:.zero,
            requestedEnd:nil,destination:.zero,speed:1,limit:CMTime(value:22050,timescale:44100)))
        XCTAssertEqual(span.source.start,start)
        XCTAssertEqual(span.destination,start)
        XCTAssertEqual(span.source.end,CMTime(value:22050,timescale:44100))
        XCTAssertEqual(span.destination + span.outputDuration,CMTime(value:22050,timescale:44100))
        let fast = try XCTUnwrap(AudioCompositionSpan.make(available:available,requestedStart:start,
            requestedEnd:nil,destination:.zero,speed:2,limit:CMTime(value:1,timescale:4)))
        XCTAssertEqual(fast.outputDuration.seconds,0.25,accuracy:0.0001)
        XCTAssertLessThanOrEqual(fast.source.end,available.end)
        XCTAssertNil(AudioCompositionSpan.make(available:available,requestedStart:available.end,
            requestedEnd:nil,destination:.zero,speed:1,limit:CMTime(value:2,timescale:1)))
        XCTAssertNil(AudioCompositionSpan.make(available:available,requestedStart:.zero,
            requestedEnd:nil,destination:.zero,speed:0,limit:CMTime(value:2,timescale:1)))
    }

    func testAudioTrackSlotsRequireCompatibleFormat() {
        var slots = CompositionTrackSlots()
        let one = CMTime(value:1,timescale:1)
        let two = CMTime(value:2,timescale:1)
        XCTAssertEqual(slots.reserve(start:.zero,end:one),0)
        XCTAssertEqual(slots.reserve(start:one,end:two,compatible:{ _ in false }),1)
        XCTAssertEqual(slots.reserve(start:two,end:two+one,compatible:{ $0 == 0 }),0)
    }

    func testAudioTimelineTogglePreservesOtherKeysAtSlowSpeed() {
        let range = AudioEditorRange(start:0,duration:4,sourceStart:0,sourceLength:1)
        var cue = AudioCue(file:"audio.m4a",label:"Audio",start:0)
        cue.setVolumePoint(at:0.5,value:0.6)
        cue.setBalancePoint(at:0.5,value:-0.2)
        cue.toggleTimelineKey(at:2.04,range:range,frameDuration:1.0/30)
        XCTAssertEqual(cue.volumePoints?.count,2)
        cue.toggleTimelineKey(at:2,range:range,frameDuration:1.0/30)
        XCTAssertEqual(cue.volumePoints?.count,1)
        XCTAssertNil(cue.balancePoints)
        XCTAssertEqual(cue.volumePoints!.first!.sourceTime,0.51,accuracy:0.00001)
    }

    @MainActor
    func testAudioCompositionMixedAACPCMAndFadesCanDecode() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"Audio regression",clips:[])
        func writeAudio(_ name: String, rate: Double, compressed: Bool) throws {
            let url = library.projectFile(name,projectID:project.id)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let settings: [String: Any]
            if compressed {
                settings = [AVFormatIDKey:kAudioFormatMPEG4AAC, AVSampleRateKey:rate, AVNumberOfChannelsKey:1]
            } else {
                settings = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)).settings
            }
            let file = try AVAudioFile(forWriting:url,settings:settings)
            let count = AVAudioFrameCount(rate)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:count))
            buffer.frameLength = count
            let samples = try XCTUnwrap(buffer.floatChannelData?[0])
            for frame in 0..<Int(count) { samples[frame] = Float(sin(Double(frame)*0.06)*0.2) }
            try file.write(from:buffer)
        }
        try writeAudio("voice.m4a",rate:44100,compressed:true)
        try writeAudio("music.caf",rate:48000,compressed:false)
        var voice = AudioCue(file:"voice.m4a",label:"내레이션",start:0.25,length:0.6,kind:"voice")
        voice.fadeInDuration = 0.1
        voice.fadeOutDuration = 0.15
        project.cues = [voice]
        var original = AudioCue(file:"music.caf",label:"원본 소리",start:0,length:0.8,kind:"original")
        original.fadeOutDuration = 0.25
        original.setVolumePoint(at:0.3,value:0.6)
        let composition = AVMutableComposition()
        let limit = CMTime(value:1,timescale:1)
        let mix = try await AudioCompositionBuilder.make(project:project,library:library,composition:composition,cursor:limit,
            videoAudio:[AudioCompositionInput(cue:original,destination:.zero,limit:limit)])
        let tracks = composition.tracks(withMediaType:.audio)
        XCTAssertEqual(tracks.count,2)
        XCTAssertEqual(mix.inputParameters.count,2)
        XCTAssertTrue(tracks.allSatisfy { !$0.segments.isEmpty })
        let reader = try AVAssetReader(asset:composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks:tracks,audioSettings:[AVFormatIDKey:kAudioFormatLinearPCM])
        output.audioMix = mix
        XCTAssertTrue(reader.canAdd(output))
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples = 0
        while let buffer = output.copyNextSampleBuffer() { samples += CMSampleBufferGetNumSamples(buffer) }
        XCTAssertGreaterThan(samples,0)
        XCTAssertEqual(reader.status,.completed)
    }

    @MainActor
    func testSilentCompositionDoesNotCreateEmptyAudioTrack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        let composition = AVMutableComposition()
        let project = EditProject(name:"Silent video",clips:[])
        let mix = try await AudioCompositionBuilder.make(project:project,library:library,composition:composition,
            cursor:CMTime(value:1,timescale:1),videoAudio:[])
        XCTAssertTrue(composition.tracks(withMediaType:.audio).isEmpty)
        XCTAssertTrue(mix.inputParameters.isEmpty)
    }

    @MainActor
    func testRasterStoreRoundTrip4KAndReloadAfterMemoryPressure() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false
        let image = UIGraphicsImageRenderer(size:CGSize(width:3840,height:2160),format:format).image { context in
            UIColor.red.withAlphaComponent(0.5).setFill()
            context.fill(CGRect(x:0,y:0,width:1920,height:2160))
        }
        let original = try XCTUnwrap(image.cgImage)
        let store = try FrameRasterStore()
        let raster = try await store.write(original)
        let first = try raster.image()
        XCTAssertEqual(first.width,3840)
        XCTAssertEqual(first.height,2160)
        FrameRasterStore.clearMemory()
        let second = try raster.image()
        XCTAssertEqual(first.width,second.width)
        XCTAssertEqual(first.height,second.height)
        XCTAssertNotEqual(second.alphaInfo,.none)
    }

    func testPanZoomKeepsKeysOutsideAppliedInterval() throws {
        var tracks = VisualMotionTracks()
        let before = MotionPoint(time:1,x:0.2,y:0.3,easing:"linear")
        let after = MotionPoint(time:9,x:0.7,y:0.8,easing:"linear")
        tracks[.position] = [before,MotionPoint(time:5,x:0.5,y:0.5),after]
        tracks.replacePan(start:3,end:7,first:VisualMotionValue(),last:VisualMotionValue(position:CGPoint(x:0.6,y:0.5),scale:2),in:0...10,preservingOutsideKeys:true)
        let result = try XCTUnwrap(tracks[.position])
        XCTAssertTrue(result.contains(before))
        XCTAssertTrue(result.contains(after))
        XCTAssertFalse(result.contains(where: { $0.time == 5 }))
        XCTAssertTrue(result.contains(where: { $0.time == 3 }))
        XCTAssertTrue(result.contains(where: { $0.time == 7 }))
    }

    @MainActor
    func testRasterStoreUsesMemoryBeforeDiskAndSpillsWhenBudgetExceeded() async throws {
        let image = UIGraphicsImageRenderer(size:CGSize(width:32,height:32)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x:0,y:0,width:32,height:32))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let store = try FrameRasterStore(memoryBudget:cg.bytesPerRow*cg.height)
        let first = try await store.write(cg)
        let second = try await store.write(cg)
        XCTAssertFalse(first.isDiskBacked)
        XCTAssertTrue(second.isDiskBacked)
        XCTAssertEqual(try first.image().width,try second.image().width)
    }

    func testLayoutSplitRatioUsesEntireCanvasWithoutOverlap() throws {
        for preset in [VideoLayoutPreset.sideBySide,.stacked] {
            let cells = preset.cells(splitRatio:0.35)
            XCTAssertEqual(cells.count,2)
            if preset == .sideBySide {
                XCTAssertEqual(cells[0].width,0.35,accuracy:0.0001)
                XCTAssertEqual(cells[0].x+cells[0].width/2,cells[1].x-cells[1].width/2,accuracy:0.0001)
                XCTAssertEqual(cells.map(\.width).reduce(0,+),1,accuracy:0.0001)
            } else {
                XCTAssertEqual(cells[0].height,0.35,accuracy:0.0001)
                XCTAssertEqual(cells[0].y+cells[0].height/2,cells[1].y-cells[1].height/2,accuracy:0.0001)
                XCTAssertEqual(cells.map(\.height).reduce(0,+),1,accuracy:0.0001)
            }
        }
    }

    func testStoragePreflightRejectsImpossibleCapacity() throws {
        let directory = FileManager.default.temporaryDirectory
        guard (try? directory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage != nil else {
            throw XCTSkip("Volume capacity not available on this environment")
        }
        XCTAssertThrowsError(try VideoExporter.checkAvailableSpace(directory,minimum:Int64.max))
    }
}
