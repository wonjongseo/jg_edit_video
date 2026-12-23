import SwiftUI
import AVFoundation
import CoreImage
import ImageIO

struct MosaicWorkspaceDraft: Identifiable {
    let id=UUID()
    let revision:EditorProjectState
    let clip:EditClip
    let url:URL
    let time:Double
    var compound:CompoundEditScope? = nil
    var sourceURLs:[UUID:URL] = [:]

    // Single-source mode keeps its original PTS coordinates; the collapsed group
    // uses elapsed playback time and maps to a source only at the decoder boundary.
    var segments:[CompoundEditScope.Segment] {
        compound?.segments ?? [.init(clip:clip,offset:clip.start)]
    }
    func segment(at time:Double)->CompoundEditScope.Segment? {
        compound?.segment(at:time) ?? (compound == nil ? segments.first : nil)
    }
    func sourceTime(_ time:Double,segment:CompoundEditScope.Segment)->Double {
        compound == nil ? time:segment.sourceTime(time)
    }
    func localTime(_ time:Double,segment:CompoundEditScope.Segment)->Double {
        compound == nil ? time:segment.localTime(time)
    }
    func sourceURL(_ segment:CompoundEditScope.Segment)->URL { sourceURLs[segment.clip.id] ?? url }
    func track(_ original:MosaicTrack,segment:CompoundEditScope.Segment,toSource:Bool)->MosaicTrack {
        let map:(Double)->Double = { toSource ? sourceTime($0,segment:segment):localTime($0,segment:segment) }
        var result=original
        result.start=map(original.start);result.end=map(original.end)
        result.anchors=original.anchors.map{.init(time:map($0.time),box:$0.box)}
        result.samples=original.samples.map{.init(time:map($0.time),box:$0.box,offscreen:$0.offscreen,recoverable:$0.recoverable,estimated:$0.estimated)}
        return result
    }
    func sourceSet(_ set:MosaicTrackSet,owners:[UUID:UUID],segment:CompoundEditScope.Segment)->MosaicTrackSet {
        guard compound != nil else{return set}
        var result=set
        result.tracks=set.tracks.filter{owners[$0.id]==segment.clip.id}.map{track($0,segment:segment,toSource:true)}
        result.automaticGaps=set.automaticGaps.compactMap{span in
            let a=max(span.start,segment.offset),b=min(span.end,segment.end)
            guard b>a else{return nil}
            return .init(start:sourceTime(a,segment:segment),end:sourceTime(b,segment:segment))
        }
        result.reviewedGaps=set.reviewedGaps?.compactMap{ span in
            let a=max(span.start,segment.offset),b=min(span.end,segment.end)
            guard b>a else{return nil}
            return .init(start:sourceTime(a,segment:segment),end:sourceTime(b,segment:segment))
        }
        result.frameRepairs=set.frameRepairs?.compactMap{ frame in
            if let owner=frame.sourceClipID,owner != segment.clip.id{return nil}
            let a=max(frame.start,segment.offset),b=min(frame.end,segment.end)
            guard a<b else{return nil}
            // 원본에 저장하는 시간은 실제 PTS 그대로이며 로컬 배속 역산으로 반올림하지 않습니다.
            if frame.sourceClipID==segment.clip.id,let exact=frame.sourceSpan {
                return .init(start:exact.start,end:exact.end,regions:frame.regions,
                    appearance:frame.appearance,confirmed:frame.confirmed)
            }
            return MosaicFrameRepair(start:sourceTime(a,segment:segment),
                end:b==segment.end ? segment.clip.end.nextUp:sourceTime(b,segment:segment),regions:frame.regions,
                appearance:frame.appearance,confirmed:frame.confirmed)
        }
        return result.clipped(to:segment.clip.start...segment.clip.end)
    }
    // 초안 프레임 보정의 미리보기만 교체합니다. 실제 분석/저장 상태는 호출자에게 남깁니다.
    func correctionPreviewSet(_ set:MosaicTrackSet, owners:[UUID:UUID], segment:CompoundEditScope.Segment,
                              repair:MosaicFrameRepair, savedConfirmed:Bool?, changed:Bool)->MosaicTrackSet {
        var result=sourceSet(set,owners:owners,segment:segment)
        var previewRepair=repair.mapped{sourceTime($0,segment:segment)}
        if let exact=repair.sourceSpan{previewRepair.start=exact.start;previewRepair.end=exact.end}
        else if compound != nil,repair.end==segment.end{previewRepair.end=segment.clip.end.nextUp}
        previewRepair.sourceClipID=nil;previewRepair.sourceSpan=nil
        // 초안은 가림만 미리 보이고 실제 미확인 해제는 저장할 때만 합니다.
        previewRepair.confirmed=changed ? false:savedConfirmed
        _=result.replaceFrameRepairs([previewRepair])
        return result
    }

    func append(_ source:MosaicTrackSet,segment:CompoundEditScope.Segment,to result:inout MosaicTrackSet,owners:inout [UUID:UUID]) {
        if compound==nil{result=source;return}
        result.automatic = result.automatic || source.automatic
        for item in source.tracks {
            var next=track(item,segment:segment,toSource:false)
            if owners[next.id] != nil {next.id=UUID()}
            // Preserve existing member-specific appearance until the user changes all styles.
            if source.appearance != result.appearance, next.appearance==nil {next.appearance=source.appearance}
            owners[next.id]=segment.clip.id;result.tracks.append(next)
        }
        result.automaticGaps += source.automaticGaps.map{.init(start:localTime($0.start,segment:segment),end:localTime($0.end,segment:segment))}
        if let frames=source.frameRepairs,!frames.isEmpty {
            let mapped=frames.compactMap{frame -> MosaicFrameRepair? in
                let a=max(segment.offset,localTime(frame.start,segment:segment))
                let b=min(segment.end,localTime(frame.end,segment:segment))
                return b>a ? .init(start:a,end:b,regions:frame.regions,
                    appearance:frame.appearance ?? (source.appearance != result.appearance ? source.appearance.manualSelection():nil),
                    confirmed:frame.confirmed,sourceClipID:segment.clip.id,sourceSpan:.init(start:frame.start,end:frame.end)):nil
            }
            _=result.replaceFrameRepairs(mapped)
        }
        if let reviewed=source.reviewedGaps,!reviewed.isEmpty {
            result.reviewedGaps=(result.reviewedGaps ?? [])+reviewed.map{.init(start:localTime($0.start,segment:segment),end:localTime($0.end,segment:segment))}
        }
    }
}

private struct MosaicFrameKey:Equatable {
    let time:Double
    let version:Int
    let original:Bool
    let exact:Bool
    var sourcePTS:CMTime? = nil
}

struct MosaicDisplayedFrame: @unchecked Sendable {
    let image:CGImage
    let requested:Double
    let exact:Bool
    let original:Bool
    let actual:Double
    let sourcePTS:Double
    let size:CGSize
    let transform:CGAffineTransform
    let coverage:MosaicCoverage
}

// Explicit viewport budget: the timeline transport stays outside every scrolling settings region.
struct MosaicWorkspaceLayout {
    let wide:Bool
    let previewWidth:CGFloat
    let previewHeight:CGFloat
    init(size:CGSize) {
        let width=max(0,size.width-16),height=max(0,size.height-16)
        wide=width>=550 && width>height
        previewWidth=wide ? max(0,(width-12)*0.53):width
        let stacked=max(0,height-12)
        previewHeight=wide ? height:min(stacked,max(150,min(stacked*0.5,stacked-100)))
    }
}

// 같은 시간의 스타일 수정은 디코더를 다시 요청하지 않습니다.
actor MosaicFramePreview {
    var url:URL
    let context=CIContext(options:[.cacheIntermediates:false])
    private var generator:AVAssetImageGenerator?
    private var raw:CGImage?
    private var lastRequested:Double?
    private var lastExact=false
    private var lastTimestamp:CMTime?
    private var actual=0.0
    private var size=CGSize.zero
    private var transform=CGAffineTransform.identity
    init(url:URL){self.url=url}

    func frame(time:Double,set:MosaicTrackSet,pendingAnchors:Set<UUID>,original:Bool,sourceURL:URL,sourceDomain:ClosedRange<Double>,exact:Bool=true,sourceTimestamp:CMTime?=nil) async throws -> MosaicDisplayedFrame {
        if url != sourceURL { url=sourceURL;generator=nil;raw=nil;lastRequested=nil;lastTimestamp=nil }
        if generator==nil {
            let asset=AVURLAsset(url:sourceURL)
            guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw AdvancedMediaError.unavailable}
            let loadedSize=try await track.load(.naturalSize),loadedTransform=try await track.load(.preferredTransform)
            try Task.checkCancellation()
            guard url==sourceURL else{throw CancellationError()}
            size=loadedSize;transform=loadedTransform
            let g=AVAssetImageGenerator(asset:asset);g.appliesPreferredTrackTransform=false
            g.maximumSize=CGSize(width:960,height:960)
            g.requestedTimeToleranceBefore = .zero;g.requestedTimeToleranceAfter = .zero
            generator=g
        }
        guard let generator,let orientation=FaceMosaicSampling.orientation(transform) else{throw AdvancedMediaError.unavailable}
        let frame:CGImage,pts:Double
        if let raw,lastRequested==time,(!exact || lastExact),lastTimestamp==sourceTimestamp {frame=raw;pts=actual}
        else {
            let tolerance=exact ? CMTime.zero:CMTime(seconds:0.1,preferredTimescale:60000)
            generator.requestedTimeToleranceBefore=tolerance;generator.requestedTimeToleranceAfter=tolerance
            let result=try await generator.image(at:sourceTimestamp ?? CMTime(seconds:time,preferredTimescale:60000))
            try Task.checkCancellation()
            guard url==sourceURL else{throw CancellationError()}
            guard !exact || result.1.seconds.isFinite else{throw AdvancedMediaError.unavailable}
            frame=result.0;pts=result.1.seconds.isFinite ? result.1.seconds:time
            raw=frame;lastRequested=time;lastExact=exact;lastTimestamp=sourceTimestamp;actual=pts
        }
        try Task.checkCancellation()
        let input=CIImage(cgImage:frame)
        let effectivePTS=min(sourceDomain.upperBound-min(0.000001,(sourceDomain.upperBound-sourceDomain.lowerBound)/2),max(sourceDomain.lowerBound,pts))
        let coverage=set.coverage(at:effectivePTS,pendingAnchors:pendingAnchors)
        let rendered=original ? input:FrameRenderPipeline.renderMosaic(input,coverage:coverage,protectUncertain:false)
        let output=rendered.oriented(orientation)
        guard let image=context.createCGImage(output,from:output.extent.integral) else{throw AdvancedMediaError.unavailable}
        return MosaicDisplayedFrame(image:image,requested:time,exact:exact,original:original,actual:effectivePTS,sourcePTS:pts,size:size,transform:transform,coverage:coverage)
    }
}

// 디코딩한 실제 표시 PTS를 읽습니다. 명목 FPS로 건너뛰지 않아 VFR/재정렬 프레임도 탐색할 수 있습니다.
struct MosaicCorrectionTiming: Equatable, Sendable {
    let timestamp:CMTime
    var pts:Double{timestamp.seconds}
    let start:Double
    let end:Double
    var sourceSpan:MosaicTimeSpan? = nil

    static func index(url:URL,domain:ClosedRange<Double>,gap:MosaicTimeSpan) async throws -> [Self] {
        let asset=AVURLAsset(url:url)
        guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw AdvancedMediaError.unavailable}
        let duration=try await asset.load(.duration).seconds
        guard duration.isFinite,duration>0 else{throw AdvancedMediaError.unavailable}
        let lower=max(0,gap.start-2),upper=min(duration,gap.end+2)
        guard upper>lower else{throw AdvancedMediaError.unavailable}
        let trackEnd=try await track.load(.timeRange).end.seconds
        // 전체 소스 읽기에서는 불필요한 timeRange 절단 없이 마지막 표시 프레임까지 디코딩합니다.
        let timeRange:CMTimeRange? = lower==0 && upper>=duration ? nil :
            CMTimeRange(start:CMTime(seconds:lower,preferredTimescale:60000),
                end:CMTime(seconds:upper,preferredTimescale:60000))
        // 압축 샘플 시간은 B-frame/edit list가 존재할 때 미디어 타임라인으로 반환될 수 있습니다.
        // 미리보기와 같은 표현 타임라인의 실제 디코딩 PTS를 사용합니다. 픽셀은 보관하지 않습니다.
        let samples:[Double:(timestamp:CMTime,duration:Double)]
        do {
            samples=try await presentationSamples(asset:asset,track:track,range:timeRange,
                pixelFormat:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        }catch is CancellationError{throw CancellationError()}
        catch{
            try Task.checkCancellation()
            samples=try await presentationSamples(asset:asset,track:track,range:timeRange,
                pixelFormat:kCVPixelFormatType_32BGRA)
        }
        let ordered=samples.keys.sorted()
        var result:[Self]=[]
        for (i,pts) in ordered.enumerated() {
            let next=i+1<ordered.count ? ordered[i+1]:nil
            guard let sample=samples[pts] else{continue}
            let d=sample.duration
            // 마지막 샘플 길이가 누락되더라도 실제 트랙 끝까지 디코딩한 경우에는
            // 확인된 마지막 표시 PTS와 트랙의 실제 끝으로 범위를 닫을 수 있습니다.
            let boundary:Double
            if let next {
                boundary=d>0 && next-(pts+d)>0.000001 ? pts+d:next
            }else if d>0 {boundary=pts+d}
            else if trackEnd.isFinite,upper>=trackEnd,trackEnd>pts {boundary=trackEnd}
            else{continue}
            let a=max(domain.lowerBound,pts),b=min(domain.upperBound,boundary)
            guard b>a,a<=gap.end,b>gap.start || (b==domain.upperBound && b==gap.start) else{continue}
            result.append(.init(timestamp:sample.timestamp,start:a,end:b==domain.upperBound ? b.nextUp:b))
        }
        guard !result.isEmpty else{throw AdvancedMediaError.unavailable}
        return result
    }

    private static func presentationSamples(asset:AVAsset,track:AVAssetTrack,range:CMTimeRange?,
                                            pixelFormat:OSType) async throws -> [Double:(timestamp:CMTime,duration:Double)] {
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:track,
            outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:pixelFormat])
        output.alwaysCopiesSampleData=false
        guard reader.canAdd(output) else{throw AdvancedMediaError.unavailable}
        reader.add(output)
        if let range{reader.timeRange=range}
        guard reader.startReading() else{throw reader.error ?? AdvancedMediaError.unavailable}
        defer{if reader.status == .reading{reader.cancelReading()}}
        return try await withTaskCancellationHandler {
            var values:[Double:(timestamp:CMTime,duration:Double)]=[:]
            while true {
                try Task.checkCancellation()
                let found=autoreleasepool{() -> Bool in
                    guard let sample=output.copyNextSampleBuffer() else{return false}
                    // 디코딩 성공한 표시 샘플만 포함하고, 명목 FPS로 없는 프레임을 생성하지 않습니다.
                    guard CMSampleBufferGetImageBuffer(sample) != nil else{return true}
                    for i in 0..<CMSampleBufferGetNumSamples(sample) {
                        var timing=CMSampleTimingInfo(duration:.invalid,presentationTimeStamp:.invalid,decodeTimeStamp:.invalid)
                        guard CMSampleBufferGetSampleTimingInfo(sample,at:i,timingInfoOut:&timing)==0 else{continue}
                        let timestamp=CMSampleBufferGetNumSamples(sample)==1 ? CMSampleBufferGetPresentationTimeStamp(sample):timing.presentationTimeStamp
                        let pts=timestamp.seconds
                        let d=timing.duration.seconds.isFinite && timing.duration.seconds>0 ? timing.duration.seconds :
                            (CMSampleBufferGetNumSamples(sample)==1 ? CMSampleBufferGetDuration(sample).seconds : 0)
                        if pts.isFinite {
                            values[pts]=(timestamp,d.isFinite && d>0 ? max(values[pts]?.duration ?? 0,d):(values[pts]?.duration ?? 0))
                        }
                    }
                    return true
                }
                if !found{break}
            }
            try Task.checkCancellation()
            guard reader.status == .completed,!values.isEmpty else{throw reader.error ?? AdvancedMediaError.unavailable}
            return values
        } onCancel: {reader.cancelReading()}
    }
}

// 직접 보정은 긴 영상 전체를 미리 디코딩하지 않고 현재 원본의 제한된 PTS 창을 사용합니다.
enum MosaicCorrectionNavigation {
    static func window(at time:Double,domain:ClosedRange<Double>)->MosaicTimeSpan {
        let center=min(domain.upperBound,max(domain.lowerBound,time))
        return .init(start:max(domain.lowerBound,center-2),end:min(domain.upperBound,center+2))
    }

    static func containing(_ frames:[MosaicCorrectionTiming],at time:Double)->Int? {
        var lo=0,hi=frames.count
        while lo<hi {
            let mid=(lo+hi)/2
            if frames[mid].start<=time{lo=mid+1}else{hi=mid}
        }
        guard lo>0,time<frames[lo-1].end else{return nil}
        return lo-1
    }

    // 구간 이동으로 확인한 실제 표시 프레임을 먼저 유지합니다. 구간 밖에서만 시작점으로 이동합니다.
    static func entryTime(playhead:Double,displayed:Double?,gap:MosaicTimeSpan?)->Double {
        if let gap {
            if let displayed,gap.contains(displayed){return displayed}
            return gap.contains(playhead) ? playhead:gap.start
        }
        return displayed ?? playhead
    }

    static func entryIndex(_ frames:[MosaicCorrectionTiming],at time:Double,gap:MosaicTimeSpan?,preferredPTS:Double?)->Int? {
        let eligible=frames.indices.filter{index in
            guard let gap else{return true}
            return frames[index].end>gap.start && frames[index].start<=gap.end
        }
        if let preferredPTS {
            // 이미 확인한 프레임을 인덱스에서 찾지 못하면 다른 장면으로 몰래 이동하지 않습니다.
            return eligible.first{abs(frames[$0].pts-preferredPTS)<0.000001}
        }
        if let index=containing(frames,at:time),eligible.contains(index){return index}
        return eligible.first{frames[$0].start>=time} ?? eligible.last
    }

    static func initialIndex(_ frames:[MosaicCorrectionTiming],at time:Double,direction:Int=0,anchor:Double?=nil)->Int? {
        if let anchor,direction>0{return frames.firstIndex{$0.start>anchor}}
        if let anchor,direction<0{return frames.lastIndex{$0.start<anchor}}
        // 실재하지 않는 프레임을 만들지 않고 가장 가까운 실제 프레임만 선택합니다.
        return containing(frames,at:time) ?? frames.firstIndex{$0.start>=time} ?? frames.indices.last
    }
}

private struct MosaicCorrectionSession {
    let gap:MosaicTimeSpan
    let frames:[MosaicCorrectionTiming] // 작업 영역 시간, pts만 실제 원본 시간
    var direct=false
    var sourceClipID:UUID? = nil
    var index=0
    var regions:[MosaicRepairRegion]=[]
    var saved:[MosaicRepairRegion]=[]
    var appearance:MosaicAppearance?
    var savedAppearance:MosaicAppearance?
    var selected:UUID?
    var frame:MosaicCorrectionTiming{frames[index]}
    var changed:Bool{regions != saved || appearance != savedAppearance}
    var repair:MosaicFrameRepair{.init(start:frame.start,end:frame.end,regions:regions,appearance:appearance,
        sourceClipID:sourceClipID,sourceSpan:frame.sourceSpan)}
}

private struct MosaicDraftSnapshot:Equatable {
    var set:MosaicTrackSet
    var dirty:Set<UUID>
    var owners:[UUID:UUID]=[:]
}

private struct MosaicGapReview:Equatable {
    let span:MosaicTimeSpan
    let target:UUID? // nil: 현재 결과로 명시적 승인, 값 있음: 특정 수동 대상의 실제 부재 확인
}

// 상세 도구와 기본 도구 모두 FRAME 공통 타일을 사용합니다.
struct MosaicWorkspaceTool: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: AppString
    var fullTitle: AppString? = nil
    let icon: String
    var toolbar = false
    var emphasized = false
    var destructive = false
    var action: () -> Void

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            EditorActionTile(title: title.rawValue, icon: icon, emphasized: emphasized,
                             destructive: destructive, toolbar: toolbar, multilineTitle: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel((fullTitle ?? title).localized)
        .editorPointerHelp((fullTitle ?? title).rawValue)
    }
}

// 한 구간은 시간과 관련 동작을 한 행에 묶습니다. 시간 자체는 중복 이동 버튼이 아닙니다.
struct MosaicReviewCard<Actions: View>: View {
    let title: String
    var selected = false
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .accessibilityHidden(true)
                Text(verbatim: title).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "location.fill").accessibilityHidden(true)
                }
            }
            .font(.system(size: EditorPlatformUI.label(12), weight: .semibold))
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .frame(height: EditorPlatformUI.control(18, 22))
            HStack(spacing: EditorActionLayout.spacing, content: actions)
                .frame(height: EditorActionLayout.tileHeight)
        }
        .padding(8)
        // 스크롤 컨테이너의 남는 세로 공간을 카드가 흡수하지 않도록 내용 높이를 유지합니다.
        .fixedSize(horizontal: false, vertical: true)
        .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? AppTheme.accent : AppTheme.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

// 표시 상태만 결정합니다. 분석·저장 가능 여부는 기존 ApplyPolicy가 계속 소유합니다.
enum MosaicAnalysisSummaryState: Equatable {
    case idle, pending, needsReview, complete

    static func resolve(hasTargets: Bool, dirty: Bool, hasGaps: Bool, needsAnalysis: Bool) -> Self {
        if dirty { return .pending }
        if hasGaps { return .needsReview }
        if !hasTargets { return .idle }
        return needsAnalysis ? .pending : .complete
    }
}

struct MosaicAnalysisSummaryCard: View {
    let status: MosaicAnalysisSummaryState
    let targetCount: Int
    let scope: String
    let gapSummary: String

    private var title: AppString {
        switch status {
        case .idle: return .analysisResults
        case .pending: return .startAnalysis
        case .needsReview: return .mosaicReviewRequired
        case .complete: return .mosaicAnalysisComplete
        }
    }
    private var symbol: String {
        switch status {
        case .idle: return "scope"
        case .pending: return "clock.arrow.circlepath"
        case .needsReview: return "exclamationmark.shield"
        case .complete: return "checkmark.circle"
        }
    }
    private var tint: Color { status == .needsReview || status == .pending ? .orange : AppTheme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title.localized, systemImage: symbol)
                .font(.headline).foregroundStyle(tint)
                .accessibilityAddTraits(.isHeader)
            if status == .needsReview || (status == .pending && !gapSummary.isEmpty) {
                Text(verbatim: gapSummary)
                    .font(.subheadline.weight(.medium)).foregroundStyle(tint)
            }
            Divider()
            HStack {
                Text(AppString.mosaicTargets.format(Int64(targetCount)))
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(AppString.mosaicReviewScope.localized)
                    .foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 4)
                Text(verbatim: scope).monospacedDigit()
            }.font(.caption)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(status == .needsReview ? Color.orange.opacity(0.45) : AppTheme.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("editor.mosaic.analysisSummary")
    }
}

private struct MosaicReviewRowID:Hashable { let span:MosaicTimeSpan }

enum MosaicReviewTimeLabel {
    // 1초 이내 미확인 구간도 서로 구분할 수 있도록 원본 기준 밀리초를 표시합니다.
    static func timestamp(_ time: Double) -> String {
        let ms = Int((max(0, time) * 1000).rounded(.down))
        return String(format: "%02d:%02d.%03d", ms / 60_000, (ms / 1000) % 60, ms % 1000)
    }
}

// 현재 프레임 저장은 스크롤과 무관하게 항상 첫 슬롯에 유지합니다.
// 다른 보정 명령은 기본 편집 도구와 동일한 단일 가로 스크롤 타일입니다.
struct MosaicCorrectionToolBar<Primary: View, Secondary: View>: View {
    @ViewBuilder var primary: () -> Primary
    @ViewBuilder var secondary: () -> Secondary

    var body: some View {
        HStack(spacing: 4) {
            primary()
            Rectangle().fill(AppTheme.line).frame(width: 1, height: EditorToolbarMetrics.height - 8)
                .accessibilityHidden(true)
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: EditorToolbarMetrics.spacing, content: secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.trailing, 8)
            }
            .accessibilityIdentifier("editor.mosaic.frameSecondaryTools")
        }
        .padding(.leading, 4)
        .frame(height: EditorToolbarMetrics.rowHeight)
        .background(AppTheme.background)
        .accessibilityIdentifier("editor.mosaic.frameTools")
    }
}

struct MosaicWorkspace:View {
    let draft:MosaicWorkspaceDraft
    let onCancel:()->Void
    let onApply:(MosaicTrackSet?)->Bool
    let onReview:()->Void
    let onApplyGroup:(([UUID:MosaicTrackSet])->Bool)?
    let tutorialStep: TutorialStep?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var initialState:MosaicDraftSnapshot
    @State private var state:MosaicDraftSnapshot
    @State private var undo:[MosaicDraftSnapshot]=[]
    @State private var redo:[MosaicDraftSnapshot]=[]
    @State private var sliderStart:MosaicDraftSnapshot?
    @State private var cachedGaps:[MosaicTimeSpan]
    @State private var cachedManualGaps:[UUID:[MosaicTimeSpan]]
    @State private var selected:UUID?
    @State private var correcting:UUID?
    @State private var time:Double
    private enum WorkspaceStep: Int, CaseIterable { case target, analysis, review }
    @State private var workspaceStep: WorkspaceStep = .target
    @State private var autoMode=false
    @State private var original=true
    @State private var allStyle=true
    @State private var answer:MosaicDisplayedFrame?
    @State private var presentedFrameKey:MosaicFrameKey?
    @State private var previewError=false
    @State private var version=0
    @State private var playing=false
    @State private var scrubbing=false
    @State private var pendingFrameKey:MosaicFrameKey?
    @State private var previewWorker:Task<Void,Never>?
    @State private var previewGeneration=UUID()
    @State private var task:Task<Void,Never>?
    @State private var analysisBackgroundWork: FrameContinuedWork?
    @State private var progress:FaceMosaicAnalysisProgress?
    @State private var generation=UUID()
    @State private var error:String?
    @State private var confirmReset=false
    @State private var confirmAuto=false
    @State private var gapToClear:MosaicGapReview?
    @State private var reviewSelection:MosaicGapReview?
    @State private var reviewFocus:MosaicTimeSpan?
    @State private var reviewScrollRequest:UUID?
    @State private var reviewReturnSpan:MosaicTimeSpan?
    @State private var loader:MosaicFramePreview
    @State private var correction:MosaicCorrectionSession?
    @State private var correctionSeekTime:Double?
    @State private var restoreMosaicTools=false
    @State private var correctionLoading:Task<Void,Never>?
    @State private var correctionGeneration=UUID()
    @State private var confirmEmptyFrame=false
    @State private var confirmInterpolation=false
    @State private var confirmDiscardFrame=false

    init(draft:MosaicWorkspaceDraft,onCancel:@escaping()->Void,onApply:@escaping(MosaicTrackSet?)->Bool,onReview:@escaping()->Void,onApplyGroup:(([UUID:MosaicTrackSet])->Bool)?=nil,tutorialStep:TutorialStep?=nil) {
        self.draft=draft;self.onCancel=onCancel;self.onApply=onApply;self.onReview=onReview;self.onApplyGroup=onApplyGroup
        self.tutorialStep=tutorialStep
        _loader=State(initialValue:MosaicFramePreview(url:draft.url))
        var set=MosaicTrackSet(appearance:MosaicTrackSet.forClip(draft.clip).appearance)
        var owners:[UUID:UUID]=[:]
        for segment in draft.segments {
            draft.append(.forClip(segment.clip),segment:segment,to:&set,owners:&owners)
        }
        if draft.segments.allSatisfy({$0.clip.subjectMosaic==nil}) { set.appearance = .manualDefaults }
        let initial=MosaicDraftSnapshot(set:set,dirty:[],owners:owners)
        _initialState=State(initialValue:initial)
        _state=State(initialValue:initial)
        _cachedGaps=State(initialValue:Self.reviewGaps(draft,set:set,owners:owners))
        _cachedManualGaps=State(initialValue:Self.manualReviewGaps(draft,set:set,owners:owners))
        _time=State(initialValue:min(draft.clip.end-0.002,max(draft.clip.start,draft.time)))
        _original=State(initialValue:draft.segments.allSatisfy{$0.clip.subjectMosaic==nil})
        _selected=State(initialValue:set.tracks.first?.id)
        _autoMode=State(initialValue:set.automatic && set.tracks.allSatisfy{$0.automatic})
    }
    private var selectedIndex:Int?{state.set.tracks.firstIndex{$0.id==selected}}
    private var current:MosaicTrack?{selectedIndex.map{state.set.tracks[$0]}}
    private func range(for track:MosaicTrack)->ClosedRange<Double> {
        if draft.compound != nil,let segment=draft.segments.first(where:{$0.clip.id==state.owners[track.id]}){
            return segment.offset...segment.end
        }
        return draft.clip.start...draft.clip.end
    }
    private func editableBox(_ track:MosaicTrack,at time:Double)->CGRect? {
        guard draft.compound != nil else{return track.editableBox(at:time)}
        guard let segment=draft.segments.first(where:{$0.clip.id==state.owners[track.id]}),
              time>=segment.offset,time<segment.end else{return nil}
        return draft.track(track,segment:segment,toSource:true).editableBox(at:draft.sourceTime(time,segment:segment))
    }
    private var frameRequest:MosaicFrameKey{.init(time:time,version:version,original:original,exact:!scrubbing,sourcePTS:correction?.frame.timestamp)}
    private var frameValid:Bool{!scrubbing && answer?.exact == true && answer?.requested==time}
    private var correctionFrameReady:Bool {
        guard let session=correction,correctionLoading==nil,let answer,frameValid,answer.original==original else{return false}
        return abs(answer.sourcePTS-session.frame.pts)<0.000001
    }
    private var correctionPreviewCurrent:Bool {
        correctionFrameReady && presentedFrameKey==frameRequest
    }
    private var canApply:Bool{
        MosaicWorkspaceApplyPolicy.canApply(hasChanges:state != initialState,dirty:!state.dirty.isEmpty,gaps:cachedGaps)
    }
    private var confirmation:MosaicWorkspaceApplyPolicy.Confirmation {
        MosaicWorkspaceApplyPolicy.confirmation(autoMode:autoMode,
            automaticResult:state.set.automatic && state.set.tracks.allSatisfy{$0.automatic},
            hasManualWork:!analysisTargets.isEmpty,canAnalyze:canAnalyze,
            hasChanges:state != initialState,dirty:!state.dirty.isEmpty,gaps:cachedGaps)
    }
    private var summaryStatus: MosaicAnalysisSummaryState {
        MosaicAnalysisSummaryState.resolve(hasTargets: state.set.hasTargets,
            dirty: !state.dirty.isEmpty, hasGaps: !cachedGaps.isEmpty,
            needsAnalysis: confirmation == .automatic || confirmation == .manual)
    }
    private var actualTime:Double{min(draft.clip.end-0.0000001,max(draft.clip.start,(frameValid ? answer?.actual : nil) ?? time))}
    private var busy:Bool{task != nil}
    private var manualCount:Int{
        let owner=draft.segment(at:actualTime)?.clip.id
        return state.set.tracks.filter{!$0.automatic && (draft.compound==nil || state.owners[$0.id]==owner)}.count
    }
    private static func reviewGaps(_ draft:MosaicWorkspaceDraft,set:MosaicTrackSet,owners:[UUID:UUID])->[MosaicTimeSpan] {
        guard draft.compound != nil else{return set.unreviewedGaps}
        return draft.segments.flatMap{ segment in
            draft.sourceSet(set,owners:owners,segment:segment).unreviewedGaps.map{
                .init(start:draft.localTime($0.start,segment:segment),end:draft.localTime($0.end,segment:segment))
            }
        }
    }
    private static func manualReviewGaps(_ draft:MosaicWorkspaceDraft,set:MosaicTrackSet,owners:[UUID:UUID])->[UUID:[MosaicTimeSpan]] {
        var result:[UUID:[MosaicTimeSpan]]=[:]
        for track in set.tracks where !track.automatic && !track.anchors.isEmpty {
            let gaps:[MosaicTimeSpan]
            if draft.compound != nil,let segment=draft.segments.first(where:{$0.clip.id==owners[track.id]}){
                gaps=draft.track(track,segment:segment,toSource:true).gaps.map{
                    .init(start:draft.localTime($0.lowerBound,segment:segment),end:draft.localTime($0.upperBound,segment:segment))
                }
            }else{gaps=track.gaps.map{.init(start:$0.lowerBound,end:$0.upperBound)}}
            let remaining=set.excludingRepairs(gaps)
            if !remaining.isEmpty{result[track.id]=remaining}
        }
        return result
    }
    private var analysisTargets:Set<UUID> {
        // 예전에 저장된 미확인 수동 추적도 불필요한 영역 수정 없이 재분석할 수 있습니다.
        state.dirty.union(cachedManualGaps.filter{_,gaps in gaps.contains{gap in cachedGaps.contains{$0.intersects(gap)}}}.keys)
    }
    private var canAnalyze:Bool {
        let ids=analysisTargets
        let pending=state.set.tracks.filter{ids.contains($0.id)}
        return !pending.isEmpty && pending.allSatisfy{!$0.anchors.isEmpty && $0.end>$0.start}
    }
    var body:some View {
        VStack(spacing:0) {
            header()
            GeometryReader{geo in
                let layout=MosaicWorkspaceLayout(size:geo.size)
                workspace(layout)
                    .padding(8).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            }
        }
        .background(AppTheme.background).foregroundStyle(AppTheme.primaryText)
        .accessibilityIdentifier("editor.mosaic.workspace")
        .onChange(of:frameRequest,initial:true){_,key in requestPreview(key)}
        .task(id:playing){await reviewPlayback()}
        .onDisappear{cancelAnalysis();cancelPreview();cancelCorrectionLoading();playing=false}
        .onChange(of:scenePhase){_,phase in
            if phase != .active {playing=false;scrubbing=false;correctionSeekTime=nil;if analysisBackgroundWork?.isProtected != true {cancelAnalysis()};cancelPreview();cancelCorrectionLoading()}
            else {requestPreview(frameRequest)}
        }
        .alert(AppString.mosaicFrameAbsent.localized,isPresented:$confirmEmptyFrame){
            Button(AppString.cancel.localized,role:.cancel){}
            Button(AppString.apply.localized,role:.destructive){saveCorrection(empty:true)}
        }message:{Text(AppString.mosaicFrameAbsentHint.localized)}
        .alert(AppString.mosaicFrameInterpolate.localized,isPresented:$confirmInterpolation){
            Button(AppString.cancel.localized,role:.cancel){}
            Button(AppString.apply.localized){interpolateCorrection()}
        }message:{Text(AppString.mosaicFrameInterpolateHint.localized)}
        .alert(AppString.discardChangesReset.localized,isPresented:$confirmDiscardFrame){
            Button(AppString.cancel.localized,role:.cancel){}
            Button(AppString.close.localized,role:.destructive){closeCorrection()}
        }message:{Text(AppString.mosaicFrameDiscardHint.localized)}
        .alert(AppString.reset.localized,isPresented:$confirmReset){
            Button(AppString.cancel.localized,role:.cancel){}
            Button(AppString.reset.localized,role:.destructive){modify{ $0.set=MosaicTrackSet(appearance:.manualDefaults);$0.dirty=[];$0.owners=[:] };selected=nil;allStyle=true;autoMode=false}
        } message:{Text(AppString.mosaicResetHint.localized)}
        .alert(AppString.mosaicAutoDetect.localized,isPresented:$confirmAuto){
            Button(AppString.cancel.localized,role:.cancel){}
            Button(AppString.apply.localized){analyze(automatic:true)}
        } message:{Text(AppString.mosaicAutoReplace.localized)}
        .alert((gapToClear?.target == nil ? AppString.mosaicApproveReview:AppString.mosaicMarkOffscreen).localized,
               isPresented:Binding(get:{gapToClear != nil},set:{if !$0{gapToClear=nil}}),presenting:gapToClear){review in
            Button(AppString.cancel.localized,role:.cancel){}
            Button((review.target == nil ? AppString.mosaicApproveReview:AppString.mosaicMarkOffscreen).localized,role:.destructive){
                let gap=review.span
                guard frameValid,original,answer?.original == true,gap.contains(actualTime),!playing,!busy,
                      reviewSelection==review,reviewAction(review) == .approve else {gapToClear=nil;return}
                if let target=review.target {
                    guard let index=state.set.tracks.firstIndex(where:{$0.id==target}),
                          !state.dirty.contains(target),cachedManualGaps[target]?.contains(gap)==true,
                          draft.compound==nil || state.owners[target]==draft.segment(at:actualTime)?.clip.id else{gapToClear=nil;return}
                    modify{_ = $0.set.tracks[index].markReviewedOffscreen(in:gap.start...gap.end)}
                    error=cachedGaps.isEmpty ? nil:AppString.mosaicAnalysisNeedsReview.localized
                }else{
                    guard state.dirty.isEmpty,cachedGaps.contains(gap) else{gapToClear=nil;return}
                    modify(invalidateReviews:false){value in
                        if draft.compound==nil {_ = value.set.approveReview(gap)}
                        else {value.set.reviewedGaps=(value.set.reviewedGaps ?? [])+[gap]}
                    }
                    error=cachedGaps.isEmpty ? nil:AppString.mosaicAnalysisNeedsReview.localized
                }
                gapToClear=nil;onReview()
            }
        } message:{review in Text((review.target == nil ? AppString.mosaicApproveReviewHint:AppString.mosaicMarkOffscreenHint).localized)}

    }

    @inline(never) private func header()->some View {
        EditorWorkspaceHeader(title:(correction == nil ? AppString.p1AutoMosaic:AppString.mosaicFrameCorrection).rawValue){
            if correction != nil {
                EditorBackButton(label:AppString.back_2df068.rawValue){
                    if correction?.changed==true{confirmDiscardFrame=true}else{closeCorrection()}
                }
            }else{
                EditorHeaderActionButton(.cancel,label:AppString.cancel.rawValue){playing=false;cancelAnalysis();cancelCorrectionLoading();onCancel()}
            }
        } trailing:{
            EditorHeaderActionButton(.confirm,label:(correction != nil ? AppString.done : workspaceStep == .review ? AppString.apply : AppString.review).rawValue){
                if correction != nil{closeCorrection()}else if workspaceStep == .target{workspaceStep = .analysis}else{confirmChanges()}
            }.disabled(busy || correctionLoading != nil || correction?.changed==true)
                .tutorialHighlight(tutorialStep == .mosaic && correction == nil && correctionLoading == nil && !busy && (autoMode || !state.set.tracks.isEmpty), priority: 10)
        }
    }

    @inline(never) private func workspace(_ layout:MosaicWorkspaceLayout)->AnyView {
        let preview=preview()
        let settings=AnyView(VStack(spacing:0){
            if correction == nil && correctionLoading == nil {
                HStack(spacing: 6) {
                    EditorControlTab(title:AppString.uxTargetSettings.rawValue,icon:"scope",selected:workspaceStep == .target){workspaceStep = .target}.disabled(busy)
                    EditorControlTab(title:AppString.uxAnalysis.rawValue,icon:"waveform.path",selected:workspaceStep == .analysis){workspaceStep = .analysis}.disabled(busy)
                    EditorControlTab(title:AppString.review.rawValue,icon:"checkmark.shield",selected:workspaceStep == .review){workspaceStep = .review}.disabled(busy)
                }.padding(8)
            }
            ScrollViewReader { proxy in
            ScrollView(.vertical) { controls().padding(10).id("editor.mosaic.controlsTop") }
                .tutorialTargetViewport().scrollIndicators(.visible)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(AppTheme.surface,in:RoundedRectangle(cornerRadius:12))
                .accessibilityIdentifier("editor.mosaic.settingsScroll")
                .onChange(of: workspaceStep) { _, _ in
                    proxy.scrollTo("editor.mosaic.controlsTop", anchor: .top)
                }
                .task(id:correction != nil){
                    guard correction != nil || restoreMosaicTools else{return}
                    try? await Task.sleep(for:.milliseconds(80))
                    guard !Task.isCancelled,correction != nil || restoreMosaicTools else{return}
                    proxy.scrollTo("editor.mosaic.controlsTop",anchor:.top)
                    restoreMosaicTools=false
                }
                .task(id:reviewScrollRequest) {
                    guard let request=reviewScrollRequest,!busy,correction==nil,correctionLoading==nil,!cachedGaps.isEmpty else{return}
                    // 보정에서 돌아온 구간을 먼저 표시한 뒤 실제 원본 검토 선택과 구분합니다.
                    if let previous=reviewReturnSpan {
                        reviewFocus=cachedGaps.first(where:{$0.intersects(previous)})
                    }
                    // 진행 표시가 검토 목록으로 교체되고 레이아웃이 갱신된 뒤 한 번만 이동합니다.
                    try? await Task.sleep(for:.milliseconds(80))
                    guard !Task.isCancelled,reviewScrollRequest==request,!busy,correction==nil,correctionLoading==nil,!cachedGaps.isEmpty else{return}
                    withAnimation(reduceMotion ? nil:.easeInOut(duration:0.25)){
                        if let previous=reviewReturnSpan,
                           let remaining=cachedGaps.first(where:{$0.intersects(previous)}) {
                            proxy.scrollTo(MosaicReviewRowID(span:remaining),anchor:.top)
                        }else{
                            proxy.scrollTo("editor.mosaic.reviewSection",anchor:.top)
                        }
                    }
                    reviewScrollRequest=nil;reviewReturnSpan=nil
                }
            }
            if correction != nil {
                Divider()
                correctionToolBar()
            }
        }.background(AppTheme.surface,in:RoundedRectangle(cornerRadius:12))
            .clipShape(RoundedRectangle(cornerRadius:12)))
        if layout.wide {
            return AnyView(HStack(alignment:.top,spacing:12) {
                preview.frame(width:layout.previewWidth,height:layout.previewHeight)
                settings
            })
        }
        return AnyView(VStack(spacing:12) {
            preview.frame(height:layout.previewHeight)
            settings
        })
    }

    @inline(never) private func preview()->AnyView {
        AnyView(VStack(spacing:4){
            if let answer, answer.original == original, correction == nil || correctionFrameReady || scrubbing,
               let segment=draft.segment(at:answer.requested) {
                MosaicSelectionSurface(frame:answer,tracks:correction.map{ session in
                    session.regions.map{region in
                        MosaicTrack(id:region.id,start:segment.clip.start,end:segment.clip.end,
                            samples:[.init(time:draft.sourceTime(answer.actual,segment:segment),box:region.box)],
                            appearance:session.appearance ?? state.set.appearance.manualSelection())
                    }
                } ?? draft.sourceSet(state.set,owners:state.owners,segment:segment).tracks,selected:correction != nil ? correction?.selected:selected,correcting:correction != nil ? nil:correcting,
                    time:draft.sourceTime(answer.actual,segment:segment),
                    enabled:correction != nil ? correctionFrameReady:frameValid && !busy && !playing && correctionLoading==nil,
                    showMarkers:correction != nil ? correctionFrameReady:frameValid && !playing,
                    repairEditing:correction != nil,
                    repairIndexOffset:correction != nil ? answer.coverage.trackedRegions(in:state.set.tracks).count:0,
                    onSelect:{id in
                        if correction != nil{correction?.selected=id}else{selected=id;correcting=nil}
                    },onPlace:{id,box in
                        if correction != nil{placeCorrection(id:id,display:box)}else{place(id:id,display:box)}
                    })
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(Color.black)
                    .clipped()
            } else if previewError {
                Text(AppString.cannotReadOriginalVideoTrack.localized).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)}
            transport().padding(.bottom,12)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .background(AppTheme.surface,in:RoundedRectangle(cornerRadius:12))
            .accessibilityIdentifier("editor.mosaic.previewPane"))
    }

    @inline(never) private func transport()->AnyView {
        AnyView(VStack(spacing:0) {
            if let session=correction {
                HStack(spacing:4){
                    correctionStepButton(-1, title:.previousFrame, icon:"backward.frame",
                        enabled:canStepCorrection(-1))
                    VStack(spacing:2){
                        if session.direct {
                            // 전체 클립 탐색은 손을 놓을 때만 실제 프레임 창을 준비합니다.
                            Slider(value:Binding(get:{correctionSeekTime ?? time},set:{value in
                                if scrubbing{correctionSeekTime=value}else{seekDirectCorrection(to:value)}
                            }),in:draft.clip.start...draft.clip.end,onEditingChanged:{editing in
                                if editing{scrubbing=true;correctionSeekTime=time}
                                else{
                                    let requested=correctionSeekTime ?? time
                                    scrubbing=false;correctionSeekTime=nil
                                    seekDirectCorrection(to:requested)
                                }
                            }).tint(AppTheme.accent)
                                .disabled(session.changed || correctionLoading != nil)
                                .accessibilityLabel(AppString.mosaicDirectFrameTimeline.localized)
                                .accessibilityIdentifier("editor.mosaic.directFrameTimeline")
                            HStack{
                                Text(verbatim:AppString.mosaicFrameTime.format((correctionSeekTime ?? time)-draft.clip.start))
                                Spacer(minLength:0)
                                Text(verbatim:(draft.clip.end-draft.clip.start).timeLabel)
                            }.font(.caption2).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                        }else{
                            Text(verbatim:reviewTimeLabel(session.gap))
                                .font(.caption2).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .accessibilityIdentifier("editor.mosaic.correctionRange")
                            if session.frames.count>1 {
                                Slider(value:Binding(get:{Double(correction?.index ?? session.index)},set:{value in
                                    let index=Int(value.rounded())
                                    if correction?.index != index{showCorrectionFrame(index)}
                                }),in:0...Double(session.frames.count-1),step:1,onEditingChanged:{scrubbing=$0})
                                    .tint(AppTheme.accent).disabled(session.changed || correctionLoading != nil)
                                    .accessibilityLabel(AppString.mosaicFramePosition.format(Int64(session.index+1),Int64(session.frames.count)))
                                    .accessibilityIdentifier("editor.mosaic.frameSlider")
                            }
                            ViewThatFits(in:.horizontal) {
                                HStack(spacing:6){
                                    Text(AppString.mosaicFramePosition.format(Int64(session.index+1),Int64(session.frames.count)))
                                    Text(verbatim:AppString.mosaicFrameTime.format(session.frame.start-draft.clip.start)).monospacedDigit()
                                }.fixedSize(horizontal:true,vertical:false)
                                VStack(spacing:2){
                                    Text(AppString.mosaicFramePosition.format(Int64(session.index+1),Int64(session.frames.count)))
                                    Text(verbatim:AppString.mosaicFrameTime.format(session.frame.start-draft.clip.start)).monospacedDigit()
                                }
                            }
                            .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                            .lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }.frame(maxWidth:.infinity)
                    correctionStepButton(1, title:.nextFrame, icon:"forward.frame",
                        enabled:canStepCorrection(1))
                }
            }else{
            HStack(spacing:8) {
                Button{playing.toggle();if playing{original=false;correcting=nil;onReview()}}label:{
                    Image(systemName:playing ? "pause.fill":"play.fill").frame(width:44,height:44)
                }.buttonStyle(.plain).disabled(busy || answer==nil || correctionLoading != nil)
                    .accessibilityLabel(AppString.mosaicReviewPlay.localized)
                    .tutorialHighlight(tutorialStep == .mosaicReview && !busy && !playing && answer != nil, priority: 10)
                VStack(spacing:0) {
                    Slider(value:Binding(get:{time},set:{playing=false;time=$0;correcting=nil}),
                           in:draft.clip.start...max(draft.clip.start+0.001,draft.clip.end-0.002),
                           onEditingChanged:{scrubbing=$0;if $0{playing=false;correcting=nil}})
                        .tint(AppTheme.accent).disabled(busy || correctionLoading != nil)
                        .accessibilityIdentifier("editor.mosaic.timeSlider")
                    HStack {
                        Text(verbatim:(time-draft.clip.start).timeLabel)
                        Spacer()
                        Text(verbatim:(draft.clip.end-draft.clip.start).timeLabel)
                    }.font(.caption2).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                }
            }
            }
            HStack(spacing:8) {
                Toggle(AppString.mosaicShowOriginal.localized,isOn:$original)
                    .font(.caption).toggleStyle(.switch).disabled(busy || correctionLoading != nil)
                if !original,answer?.original == false,answer?.coverage.uncertain == true {
                    Image(systemName:"exclamationmark.shield.fill").foregroundStyle(.orange)
                        .accessibilityLabel(AppString.mosaicUncertainPreview.localized)
                }
            }.padding(.top,8)
        }.padding(.horizontal,8))
    }

    private func correctionStepButton(_ direction:Int,title:AppString,icon:String,enabled:Bool)->some View {
        Button{stepCorrection(direction)}label:{
            Image(systemName:icon)
                .font(.system(size:EditorPlatformUI.label(18),weight:.semibold))
                .foregroundStyle(AppTheme.secondaryText)
                .opacity(enabled ? 1:0.4)
                .frame(width:44,height:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(title.localized).editorPointerHelp(title.rawValue)
    }

    @inline(never) private func controls()->AnyView {
        if correctionLoading != nil{return AnyView(VStack(alignment:.leading,spacing:12){
            HStack(spacing:8){
                ProgressView()
                Text(AppString.loadingVideoFrame.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength:0)
                MosaicWorkspaceTool(title:.cancel,icon:"xmark",toolbar:true){cancelCorrectionLoading()}
            }
        }.frame(maxWidth:.infinity,alignment:.leading))}
        if correction != nil{return AnyView(correctionControls())}
        return AnyView(VStack(alignment:.leading,spacing:12){
            if busy {progressControls}
            else {
                if workspaceStep == .target && !state.dirty.isEmpty {
                    Text(AppString.mosaicPending.localized).font(.caption).foregroundStyle(.orange)
                }
                if !original,answer?.original == false,answer?.coverage.uncertain == true {
                    Label(AppString.mosaicUncertainPreview.localized,systemImage:"exclamationmark.shield")
                        .font(.caption).foregroundStyle(.orange)
                }
                switch workspaceStep {
                case .target:
                    Picker(AppString.p1AutoMosaic.localized,selection:$autoMode){
                        Text(AppString.mosaicManual.localized).tag(false)
                        Text(AppString.mosaicAutoDetect.localized).tag(true)
                    }.pickerStyle(.segmented).disabled(busy)
                        .tutorialHighlight(tutorialStep == .mosaic && !busy && state.set.tracks.isEmpty)
                    Text((autoMode ? AppString.mosaicAutoHint:AppString.mosaicManualHint).localized)
                        .font(.footnote).foregroundStyle(AppTheme.secondaryText)
                    targetControls()
                    appearanceControls()
                    directCorrectionEntry()
                    Button { workspaceStep = .analysis } label: {
                        Label(AppString.uxAnalysis.localized,systemImage:"chevron.right").frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                case .analysis:
                    analysisSummary()
                    if summaryStatus == .complete || summaryStatus == .needsReview {
                        Button { workspaceStep = .review } label: {
                            Label(AppString.review.localized,systemImage:"chevron.right")
                                .frame(maxWidth:.infinity,minHeight:44)
                        }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                        if summaryStatus == .complete { appearanceControls() }
                        if summaryStatus == .needsReview {
                            Button(AppString.startAnalysis.localized){confirmChanges()}
                                .buttonStyle(.bordered)
                        }
                    } else {
                        Text((autoMode ? AppString.mosaicAutoHint:AppString.mosaicManualHint).localized)
                            .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        Button {
                            switch confirmation {
                            case .apply: workspaceStep = .review
                            default: confirmChanges()
                            }
                        } label: {
                            Label((confirmation == .apply ? AppString.review : AppString.startAnalysis).localized,systemImage:"scope")
                                .frame(maxWidth:.infinity,minHeight:44)
                        }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    }
                case .review:
                    reviewControls().id("editor.mosaic.reviewSection")
                    if summaryStatus == .complete { appearanceControls() }
                    directCorrectionEntry()
                }
            }
            if let error,cachedGaps.isEmpty || error != AppString.mosaicAnalysisNeedsReview.localized {
                Text(verbatim:error).font(.footnote).foregroundStyle(.orange)
            }
        }.frame(maxWidth:.infinity,alignment:.leading))
    }

    @inline(never) private func analysisSummary()->AnyView {
        let duration=cachedGaps.reduce(0.0){$0+max(0,$1.end-$1.start)}
        return AnyView(VStack(alignment:.leading,spacing:8){
            MosaicAnalysisSummaryCard(status:summaryStatus,targetCount:state.set.tracks.count,
                scope:MosaicReviewTimeLabel.timestamp(0)+" – "+MosaicReviewTimeLabel.timestamp(draft.clip.end-draft.clip.start),
                gapSummary:cachedGaps.isEmpty ? "" : AppString.mosaicGapSummary.format(Int64(cachedGaps.count),MosaicReviewTimeLabel.timestamp(duration)))
            if summaryStatus == .pending {
                Text(AppString.mosaicPending.localized).font(.caption).foregroundStyle(.orange)
            }
            if summaryStatus == .complete || summaryStatus == .needsReview {
                Text(AppString.p1ReviewMosaic.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        })
    }

    private func directCorrectionEntry()->some View {
        HStack(spacing:8){
            MosaicWorkspaceTool(title:.mosaicFrameCorrectionShort,fullTitle:.mosaicFrameCorrection,
                icon:"square.and.pencil"){openCorrectionAtPlayhead()}
                .disabled(!state.dirty.isEmpty)
                .accessibilityIdentifier("editor.mosaic.directFrameCorrection")
            Text(AppString.mosaicDirectFrameHint.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var progressControls:some View {
        VStack(alignment:.leading,spacing:8){
            Label(AppString.uxAnalysis.localized,systemImage:"waveform.path")
                .font(.headline).foregroundStyle(AppTheme.accent)
            if let progress{
                HStack {
                    ProgressView(value:progress.fraction).tint(AppTheme.accent)
                    Text(verbatim:progress.fraction.formatted(.percent.precision(.fractionLength(0))))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(AppTheme.accent)
                }
                let phase:AppString = {
                    switch progress.phase{case .resuming:return .p1MosaicResume;case .analyzing:return .p1MosaicAnalyzing
                    case .retrying:return .p1MosaicRetrying;case .finishing:return .p1MosaicFinishing}
                }()
                Text(phase.localized)
                if let remaining=progress.remaining{Text(AppString.p1MosaicTiming.format(progress.elapsed.timeLabel,remaining.timeLabel)).font(.caption)}
                else{Text(AppString.p1MosaicElapsed.format(progress.elapsed.timeLabel)).font(.caption)}
            }else{ProgressView()}
            Text(AppString.p1MosaicResumeHint.localized).font(.caption)
            Button(AppString.cancel.localized){cancelAnalysis()}
                .buttonStyle(.bordered).frame(maxWidth:.infinity,alignment:.trailing)
        }.padding(12)
            .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:10))
    }
    @inline(never) private func targetControls()->AnyView {
        AnyView(VStack(alignment:.leading,spacing:8){
            HStack{
                Text(AppString.mosaicTargets.format(Int64(state.set.tracks.count))).font(.subheadline.weight(.semibold))
                Spacer()
                Button{restore(undoing:true)}label:{Image(systemName:"arrow.uturn.backward").frame(width:44,height:44)}
                    .disabled(undo.isEmpty).accessibilityLabel(AppString.undo_ce7064.localized)
                Button{restore(undoing:false)}label:{Image(systemName:"arrow.uturn.forward").frame(width:44,height:44)}
                    .disabled(redo.isEmpty).accessibilityLabel(AppString.redo_078c44.localized)
                Button(AppString.reset.localized){confirmReset=true}.disabled(!state.set.hasContent)
            }
            if state.set.tracks.isEmpty{Text((autoMode ? AppString.mosaicAutoHint:AppString.mosaicManualHint).localized).font(.caption)}
            // 장시간 자동 분석은 LazyVStack으로 표시합니다.
            LazyVStack(spacing:5){
                ForEach(Array(state.set.tracks.enumerated()),id:\.element.id){index,track in
                    HStack{
                        Button{
                            selected=track.id;correcting=nil;playing=false
                            if !track.active(at:time) || (track.automatic && editableBox(track,at:time)==nil) || (draft.compound != nil && state.owners[track.id] != draft.segment(at:time)?.clip.id){time=min(draft.clip.end-0.002,track.samples.first(where:{$0.box != nil})?.time ?? track.start)}
                        }label:{
                            HStack{
                                Image(systemName:selected==track.id ? "checkmark.circle.fill":"circle")
                                VStack(alignment:.leading){
                                    Text(AppString.mosaicTarget.format(Int64(index+1)))
                                    Text(verbatim:(track.start-draft.clip.start).timeLabel+" – "+(track.end-draft.clip.start).timeLabel).font(.caption)
                                }
                                Spacer()
                                if state.dirty.contains(track.id){Image(systemName:"clock.badge.exclamationmark").foregroundStyle(.orange)}
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button{remove(track.id)}label:{Image(systemName:"trash").frame(width:44,height:44)}.buttonStyle(.plain)
                            .accessibilityLabel(AppString.delete.localized)
                    }.padding(.horizontal,6).background(selected==track.id ? AppTheme.accent.opacity(0.13):AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                }
            }
            if let current{
                Button{
                    playing=false;original=true
                    if !current.active(at:actualTime) || (current.automatic && editableBox(current,at:actualTime)==nil) || (draft.compound != nil && state.owners[current.id] != draft.segment(at:actualTime)?.clip.id){time=min(draft.clip.end-0.002,current.samples.first(where:{$0.box != nil})?.time ?? current.start)}
                    correcting=current.id
                }label:{Label(AppString.mosaicCorrect.localized,systemImage:"scope").frame(minHeight:44)}
                .buttonStyle(.bordered)
                if correcting != nil {Text(AppString.mosaicCorrectionHint.localized).font(.caption)}
                if let answer,frameValid,let raw=editableBox(current,at:actualTime),
                   let box=MosaicGeometry.display(raw,size:answer.size,transform:answer.transform){
                    DisclosureGroup(AppString.scaleAndPosition.localized){
                        geometrySlider(.positionX,value:box.minX,range:0...max(0.001,1-box.width),id:current.id,box:box,field:0)
                        geometrySlider(.positionY,value:1-box.maxY,range:0...max(0.001,1-box.height),id:current.id,box:box,field:1)
                        geometrySlider(.width,value:box.width,range:0.025...max(0.025,1-box.minX),id:current.id,box:box,field:2)
                        geometrySlider(.height,value:box.height,range:0.025...max(0.025,box.maxY),id:current.id,box:box,field:3)
                    }
                }
                let bounds=range(for:current)
                let lower=bounds.lowerBound-draft.clip.start,upper=bounds.upperBound-draft.clip.start
                EditorLayerValueSlider(title:AppString.mosaicRangeStart.rawValue,value:current.start-draft.clip.start,
                    range:lower...max(lower,current.end-draft.clip.start-0.001),step:0.001,format:"%.3f",resetValue:lower,onEditingChanged:sliderEditing){
                    changeRange(current.id,start:draft.clip.start+$0,end:current.end)
                }
                EditorLayerValueSlider(title:AppString.mosaicRangeEnd.rawValue,value:current.end-draft.clip.start,
                    range:(current.start-draft.clip.start+0.001)...max(current.start-draft.clip.start+0.001,upper),
                    step:0.001,format:"%.3f",resetValue:upper,onEditingChanged:sliderEditing){
                    changeRange(current.id,start:current.start,end:draft.clip.start+$0)
                }
            }
        })
    }
    private func geometrySlider(_ label:AppString,value:CGFloat,range:ClosedRange<CGFloat>,id:UUID,box:CGRect,field:Int)->some View{
        EditorLayerValueSlider(title:label.rawValue,value:Double(value),range:Double(range.lowerBound)...Double(range.upperBound),
            step:0.001,format:"%.1f%%",multiplier:100,resetValue:Double(value),onEditingChanged:sliderEditing){value in
            var next=box;let v=CGFloat(value)
            switch field{
            case 0:next.origin.x=min(1-box.width,v)
            case 1:next.origin.y=max(0,1-v-box.height)
            case 2:next.size.width=min(1-box.minX,v)
            default:next.origin.y=max(0,box.maxY-v);next.size.height=min(v,box.maxY)
            }
            place(id:id,display:next)
        }
    }
    private var style:MosaicAppearance{allStyle ? state.set.appearance:current?.appearance ?? state.set.appearance}
    private var isBoundedStyle:Bool {
        allStyle ? state.set.tracks.allSatisfy{!$0.automatic || ($0.appearance ?? state.set.appearance).boundedSelection == true}:
            (current?.automatic == false || style.boundedSelection == true)
    }
    @inline(never) private func appearanceControls()->AnyView {
        AnyView(VStack(alignment:.leading,spacing:8){
            Text(AppString.p1MosaicSettings.localized).font(.subheadline.weight(.semibold))
            Picker(AppString.p1MosaicSettings.localized,selection:$allStyle){
                Text(AppString.mosaicAllTargets.localized).tag(true)
                Text(AppString.mosaicSelectedTarget.localized).tag(false)
            }.pickerStyle(.segmented).disabled(current==nil)
            Text((allStyle ? AppString.mosaicAllStyleHint:AppString.mosaicSelectedStyleHint).localized).font(.caption)
            Text(AppString.mosaicActualBoundary.localized).font(.caption2).foregroundStyle(AppTheme.secondaryText)
            Picker(AppString.p1AutoMosaic.localized,selection:Binding(get:{style.blur},set:{v in changeStyle{$0.blur=v}})){
                Text(AppString.p1MosaicPixels.localized).tag(false);Text(AppString.p1MosaicBlur.localized).tag(true)
            }.pickerStyle(.segmented)
            Picker(AppString.mosaicShape.localized,selection:Binding(get:{style.ellipse},set:{v in changeStyle{$0.ellipse=v}})){
                Text(AppString.mosaicRectangle.localized).tag(false);Text(AppString.mosaicEllipse.localized).tag(true)
            }.pickerStyle(.segmented)
            EditorLayerValueSlider(title:AppString.p1MosaicStrength.rawValue,value:style.strength,range:0.3...1,
                step:0.01,format:"%.0f%%",multiplier:100,resetValue:0.9,onEditingChanged:sliderEditing){v in changeStyle{$0.strength=v}}
            EditorLayerValueSlider(title:AppString.p1MosaicPadding.rawValue,value:style.effectivePadding,range:(isBoundedStyle ? 0.0:0.2)...1,
                step:0.01,format:"%.0f%%",multiplier:100,resetValue:isBoundedStyle ? 0:0.35,onEditingChanged:sliderEditing){v in
                    changeStyle{value in
                        value.padding=v
                        if isBoundedStyle { value.boundedSelection=true }
                    }
                }
        }.disabled(!allStyle && current==nil))
    }
    @inline(never) private func reviewControls()->AnyView {
        let gaps=cachedGaps.filter{$0.end>=draft.clip.start && $0.start<=draft.clip.end}
        let focusIndex=reviewFocus.flatMap{gaps.firstIndex(of:$0)} ?? 0
        return AnyView(VStack(alignment:.leading,spacing:10){
            analysisSummary()
            if !gaps.isEmpty {
                DisclosureGroup(AppString.p1ReviewGaps.localized) {
                    Text(AppString.mosaicAnalysisNeedsReview.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        .fixedSize(horizontal:false,vertical:true)
                }.font(.caption).foregroundStyle(.orange)
            }
            if let reviewed=state.set.reviewedGaps,!reviewed.isEmpty {
                HStack(spacing:8){
                    Text(AppString.mosaicApprovedSummary.format(Int64(reviewed.count))).font(.caption).foregroundStyle(AppTheme.secondaryText)
                    Spacer(minLength:0)
                    MosaicWorkspaceTool(title:.mosaicRevokeShort,fullTitle:.mosaicRevokeReviews,icon:"arrow.uturn.backward",toolbar:true){
                        modify(invalidateReviews:false){$0.set.reviewedGaps=nil}
                    }
                }
            }
            Canvas{ctx,size in
                let length=max(0.001,draft.clip.end-draft.clip.start)
                for gap in gaps{
                    let x=(max(gap.start,draft.clip.start)-draft.clip.start)/length*size.width
                    let w=max(2,(min(gap.end,draft.clip.end)-max(gap.start,draft.clip.start))/length*size.width)
                    ctx.fill(Path(CGRect(x:x,y:0,width:w,height:size.height)),with:.color(.orange))
                }
                let x=(time-draft.clip.start)/length*size.width
                ctx.fill(Path(CGRect(x:x,y:0,width:2,height:size.height)),with:.color(AppTheme.accent))
            }.frame(height:16).background(AppTheme.elevated)
            if gaps.isEmpty {
                if summaryStatus == .complete {
                    Text(AppString.p1NoGaps.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            } else {
                HStack(spacing:8) {
                    Button { navigateReview(.init(span:gaps[max(0,focusIndex-1)],target:nil)) } label: {
                        Image(systemName:"chevron.left").frame(width:44,height:44)
                    }.buttonStyle(.plain).disabled(focusIndex == 0)
                        .accessibilityLabel(AppString.uxPreviousRange.localized)
                        .editorPointerHelp(AppString.uxPreviousRange.rawValue)
                    Menu {
                        ForEach(Array(gaps.enumerated()),id:\.offset){index,gap in
                            Button { navigateReview(.init(span:gap,target:nil)) } label: {
                                if index == focusIndex {
                                    Label(reviewTimeLabel(gap),systemImage:"checkmark")
                                } else { Text(verbatim:reviewTimeLabel(gap)) }
                            }
                        }
                    } label: {
                        HStack(spacing:6) {
                            Text(AppString.mosaicReviewPosition.format(Int64(focusIndex+1),Int64(gaps.count)))
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Image(systemName:"chevron.down").font(.caption2)
                        }.frame(maxWidth:.infinity,minHeight:44)
                    }
                    Button { navigateReview(.init(span:gaps[min(gaps.count-1,focusIndex+1)],target:nil)) } label: {
                        Image(systemName:"chevron.right").frame(width:44,height:44)
                    }.buttonStyle(.plain).disabled(focusIndex == gaps.count-1)
                        .accessibilityLabel(AppString.uxNextRange.localized)
                        .editorPointerHelp(AppString.uxNextRange.rawValue)
                }.background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                .disabled(!state.dirty.isEmpty)
            }
            if !savedRepairRanges.isEmpty {
                DisclosureGroup(AppString.mosaicFrameSavedRanges.localized){
                    ForEach(Array(savedRepairRanges.enumerated()),id:\.element){
                        _,span in
                        Button{openCorrection(span)}label:{
                            HStack(spacing:8){
                                Image(systemName:"checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                                Text(verbatim:reviewTimeLabel(span)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.75)
                                Spacer(minLength:0)
                                Image(systemName:"chevron.right").foregroundStyle(AppTheme.secondaryText)
                            }
                            .font(.subheadline).padding(.horizontal,8).frame(minHeight:44)
                            .contentShape(Rectangle())
                            .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                        }.buttonStyle(.plain).disabled(!state.dirty.isEmpty)
                    }
                }
            }
            LazyVStack(alignment:.leading,spacing:8){
                if gaps.indices.contains(focusIndex) {
                    let index=focusIndex
                    let gap=gaps[index]
                    let review=MosaicGapReview(span:gap,target:nil)
                    MosaicReviewCard(title:reviewTimeLabel(gap),selected:reviewSelection==review){
                        MosaicWorkspaceTool(title:.mosaicRetryShort,fullTitle:.mosaicRetryGap,icon:"arrow.clockwise"){retryGaps([gap])}
                        reviewButton(review)
                            .accessibilityIdentifier("editor.mosaic.reviewAction.\(index)")
                        MosaicWorkspaceTool(title:.mosaicFrameCorrectionShort,fullTitle:.mosaicFrameCorrection,icon:"square.and.pencil"){openCorrection(gap)}
                            .accessibilityIdentifier("editor.mosaic.repairGap.\(index)")
                    }
                    .disabled(!state.dirty.isEmpty)
                    .id(MosaicReviewRowID(span:gap))
                }
                // 수동 대상 화면 밖 판정도 동일한 행·타일과 탐색/승인 흐름을 사용합니다.
                if let selected,!state.dirty.contains(selected),let ownGaps=cachedManualGaps[selected],
                   let targetIndex=state.set.tracks.firstIndex(where:{$0.id==selected}) {
                    let remaining=ownGaps.filter{gap in cachedGaps.contains{$0.intersects(gap)}}
                    if !remaining.isEmpty {
                        Text(AppString.mosaicTarget.format(Int64(targetIndex+1)))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.secondaryText)
                    }
                    ForEach(remaining,id:\.self){gap in
                        let review=MosaicGapReview(span:gap,target:selected)
                        MosaicReviewCard(title:reviewTimeLabel(gap),selected:reviewSelection==review){
                            reviewButton(review)
                                .accessibilityIdentifier("editor.mosaic.markOffscreen")
                        }
                    }
                }
            }
        })
    }

    private func reviewTimeLabel(_ span:MosaicTimeSpan)->String {
        MosaicReviewTimeLabel.timestamp(span.start-draft.clip.start) + " – " +
            MosaicReviewTimeLabel.timestamp(span.end-draft.clip.start)
    }

    // 보정된 구간을 다시 열어 수정/철회할 수 있습니다. 병합 원본 경계를 넘지 않습니다.
    private var savedRepairRanges:[MosaicTimeSpan] {
        guard draft.compound != nil else{return state.set.repairRanges.map{.init(start:$0.start,end:$0.end.nextDown)}}
        return draft.segments.flatMap{segment in
            state.set.repairRanges.compactMap{span in
                let a=max(span.start,segment.offset),b=min(span.end,segment.end)
                return a<b ? .init(start:a,end:b.nextDown):nil
            }
        }
    }

    private func cancelCorrectionLoading(){
        let loading=correctionLoading != nil
        correctionGeneration=UUID();correctionLoading?.cancel();correctionLoading=nil
        if loading,correction==nil,reviewReturnSpan != nil,!cachedGaps.isEmpty{reviewScrollRequest=UUID()}
    }

    private func openCorrection(_ gap:MosaicTimeSpan){
        enterCorrection(reviewGap:gap)
    }

    private func openCorrectionAtPlayhead(){
        enterCorrection(reviewGap:nil)
    }

    private func enterCorrection(reviewGap:MosaicTimeSpan?){
        // 요청 시각과 디코더가 실제 표시한 PTS를 구분합니다(VFR/트림/병합 포함).
        let displayed=frameValid && presentedFrameKey==frameRequest ? answer:nil
        let target=MosaicCorrectionNavigation.entryTime(playhead:time,displayed:displayed?.actual,gap:reviewGap)
        let requested=min(draft.clip.end.nextDown,max(draft.clip.start,target))
        let sameFrame=displayed.map{frame in
            (reviewGap?.contains(frame.actual) ?? true) &&
            draft.segment(at:frame.requested)?.clip.id==draft.segment(at:requested)?.clip.id
        } ?? false
        prepareCorrection(at:requested,reviewGap:reviewGap,
            preferredPTS:sameFrame ? displayed?.sourcePTS:nil,
            retainOriginal:reviewGap != nil && sameFrame && original)
    }

    private func seekDirectCorrection(to requested:Double,direction:Int=0){
        guard !busy,correctionLoading==nil,state.dirty.isEmpty,
              correction==nil || (correction?.direct==true && correction?.changed==false) else{return}
        let target=min(draft.clip.end.nextDown,max(draft.clip.start,requested))
        if direction==0,let session=correction,
           let index=MosaicCorrectionNavigation.containing(session.frames,at:target){
            if index != session.index{showCorrectionFrame(index)}
            return
        }
        prepareCorrection(at:target,reviewGap:nil,direction:direction)
    }

    private func prepareCorrection(at requested:Double,reviewGap:MosaicTimeSpan?,direction:Int=0,
                                   preferredPTS:Double?=nil,retainOriginal:Bool=false){
        guard !busy,correctionLoading==nil,state.dirty.isEmpty,
              correction==nil || (reviewGap==nil && correction?.direct==true && correction?.changed==false),
              let segment=draft.segment(at:requested) else{return}
        let entering=correction==nil
        let anchor=correction?.frame.start
        if entering {
            playing=false;scrubbing=false;correcting=nil;reviewSelection=nil;reviewScrollRequest=nil;error=nil
            reviewReturnSpan=reviewGap
        }
        let sourceGap:MosaicTimeSpan
        if let gap=reviewGap {
            let segmentLower=draft.compound == nil ? segment.clip.start:segment.offset
            let prior=state.set.previousFrameRepair(before:gap.start)
            let contextStart:Double
            if let prior,prior.start>=segmentLower,prior.end>=gap.start-0.000001,prior.confirmed != false,
               !prior.regions.isEmpty {contextStart=prior.start}
            else{contextStart=gap.start}
            sourceGap=MosaicTimeSpan(start:max(segment.clip.start,draft.sourceTime(contextStart,segment:segment)),
                end:min(segment.clip.end,draft.sourceTime(gap.end,segment:segment)))
        }else{
            sourceGap=MosaicCorrectionNavigation.window(at:draft.sourceTime(requested,segment:segment),
                domain:segment.clip.start...segment.clip.end)
        }
        let url=draft.sourceURL(segment),token=UUID()
        correctionGeneration=token
        correctionLoading=Task{@MainActor in
            defer{if correctionGeneration==token{correctionLoading=nil}}
            do {
                let source=try await MosaicCorrectionTiming.index(url:url,domain:segment.clip.start...segment.clip.end,gap:sourceGap)
                try Task.checkCancellation()
                guard correctionGeneration==token else{return}
                let frames=correctionFrames(source,segment:segment)
                let initial:Int?
                if entering {
                    initial=MosaicCorrectionNavigation.entryIndex(frames,at:requested,gap:reviewGap,preferredPTS:preferredPTS)
                }else{
                    initial=MosaicCorrectionNavigation.initialIndex(frames,at:requested,direction:direction,anchor:anchor)
                }
                guard let initial else{throw AdvancedMediaError.unavailable}
                let range=reviewGap ?? .init(start:frames[0].start,end:frames[frames.count-1].end.nextDown)
                correction=MosaicCorrectionSession(gap:range,frames:frames,direct:reviewGap==nil,
                    sourceClipID:draft.compound != nil ? segment.clip.id:nil)
                if entering{original=retainOriginal}
                showCorrectionFrame(initial)
            }catch is CancellationError{}
            catch{if correctionGeneration==token{
                self.error=error.localizedDescription
                if reviewGap != nil,!cachedGaps.isEmpty{reviewScrollRequest=UUID()}
            }}
        }
    }

    private func correctionFrames(_ source:[MosaicCorrectionTiming],segment:CompoundEditScope.Segment)->[MosaicCorrectionTiming] {
        source.compactMap{frame in
            let start=draft.localTime(frame.start,segment:segment)
            let end=draft.compound == nil ? frame.end:min(segment.end,draft.localTime(frame.end,segment:segment))
            return end>start ? .init(timestamp:frame.timestamp,start:start,end:end,
                sourceSpan:draft.compound != nil ? .init(start:frame.start,end:frame.end):nil):nil
        }
    }

    private func closeCorrection(){
        let direct=correction?.direct==true
        if direct{reviewReturnSpan=nil;reviewScrollRequest=nil;restoreMosaicTools=true}
        else{reviewReturnSpan=correction?.gap}
        cancelCorrectionLoading()
        correction=nil;correctionSeekTime=nil;scrubbing=false
        confirmEmptyFrame=false;confirmInterpolation=false;confirmDiscardFrame=false
        original=false;version+=1
        if !direct,!cachedGaps.isEmpty{showReviewNeeded()}else{reviewReturnSpan=nil;error=nil}
    }

    private func showCorrectionFrame(_ index:Int){
        guard var session=correction,session.frames.indices.contains(index) else{return}
        session.index=index
        let existing=state.set.frameRepair(at:session.frame.start)
        let regions=existing?.regions ?? []
        session.regions=regions;session.saved=regions;session.selected=regions.first?.id
        session.appearance=existing?.appearance;session.savedAppearance=existing?.appearance
        correction=session
        time=session.frame.start;version+=1
        error=nil
    }

    private func canStepCorrection(_ direction:Int)->Bool {
        guard let session=correction,!session.changed,correctionLoading==nil,!scrubbing else{return false}
        if session.frames.indices.contains(session.index+direction){return true}
        guard session.direct else{return false}
        return direction<0 ? session.frame.start>draft.clip.start : session.frame.end<draft.clip.end
    }

    private func stepCorrection(_ direction:Int){
        guard let session=correction,!session.changed,canStepCorrection(direction) else{return}
        if session.frames.indices.contains(session.index+direction){
            showCorrectionFrame(session.index+direction)
        }else{
            let target=direction<0 ? session.frame.start.nextDown:session.frame.end
            seekDirectCorrection(to:target,direction:direction)
        }
    }

    private var previousCorrection:(index:Int,repair:MosaicFrameRepair)? {
        guard let session=correction,session.index>0,
              let repair=state.set.previousFrameRepair(before:session.frame.start),
              repair.start>=session.frames[0].start,repair.confirmed != false,!repair.regions.isEmpty else{return nil}
        var lo=0,hi=session.index
        while lo<hi {
            let mid=(lo+hi)/2
            if session.frames[mid].start<repair.start{lo=mid+1}else{hi=mid}
        }
        guard lo<session.index,session.frames[lo].start==repair.start else{return nil}
        return (lo,repair)
    }

    private var previousRepairForCopy:MosaicFrameRepair? {
        guard let session=correction else{return nil}
        if !session.direct{return previousCorrection?.repair}
        guard let segment=draft.segment(at:session.frame.start),
              let repair=state.set.previousFrameRepair(before:session.frame.start),
              repair.start >= (draft.compound==nil ? segment.clip.start:segment.offset),
              repair.confirmed != false,!repair.regions.isEmpty else{return nil}
        if let owner=repair.sourceClipID,owner != segment.clip.id{return nil}
        return repair
    }

    private func placeCorrection(id:UUID?,display:CGRect){
        guard var session=correction,correctionFrameReady,let answer,
              let box=MosaicGeometry.raw(display,size:answer.size,transform:answer.transform) else{return}
        if let id,let index=session.regions.firstIndex(where:{$0.id==id}){
            session.regions[index].box=box;session.selected=id
        }else{
            guard session.regions.count<8 else{error=AppString.mosaicTargetLimit.localized;return}
            let region=MosaicRepairRegion(box:box)
            session.regions.append(region);session.selected=region.id
        }
        // 원본 보기 상태에서 지정했더라도 곧바로 실제 가림 결과를 보여줍니다.
        correction=session;original=false;version+=1;error=nil
    }

    private func saveCorrection(empty:Bool=false){
        guard var session=correction,correctionPreviewCurrent,state.dirty.isEmpty,
              empty ? original:!session.regions.isEmpty else{return}
        if empty{session.regions=[];session.selected=nil}
        let repair=session.repair
        guard repair.valid else{return}
        var next=state.set
        guard next.replaceFrameRepairs([repair]) else{return}
        next.reviewedGaps?.removeAll{$0.intersects(.init(start:repair.start,end:repair.end.nextDown))}
        modify{$0.set=next}
        session.saved=session.regions;session.savedAppearance=session.appearance;correction=session
        if session.direct{autoMode=false}
        error=nil;onReview()
    }

    private func interpolationFrames(_ frames:[MosaicCorrectionTiming],previous:MosaicFrameRepair,
                                     current:MosaicFrameRepair)->[MosaicCorrectionTiming]? {
        guard let first=frames.firstIndex(where:{$0.start==previous.start}),
              let last=frames.firstIndex(where:{$0.start==current.start}),last>first+1 else{return nil}
        // 실제 PTS 사이 공백 및 개별 저장 프레임은 덮어쓰지 않습니다.
        for i in first..<last {
            if frames[i].end<frames[i+1].start{return nil}
            if i>first,state.set.frameRepair(at:frames[i].start) != nil{return nil}
        }
        return Array(frames[(first+1)...last])
    }

    private var canInterpolateCorrection:Bool {
        guard let session=correction,let previous=previousRepairForCopy,
              correctionPreviewCurrent,!session.regions.isEmpty,
              previous.regions.map(\.id)==session.regions.map(\.id) else{return false}
        if previousCorrection != nil{
            return interpolationFrames(session.frames,previous:previous,current:session.repair) != nil
        }
        // 직접 보정에서 이전 보정점이 창 바깥에 있으면 보간을 누를 때만 해당 구간을 읽습니다.
        return session.direct && previous.end<session.frame.start
    }

    private func interpolateCorrection(){
        guard canInterpolateCorrection,let session=correction,let previous=previousRepairForCopy else{return}
        if let frames=interpolationFrames(session.frames,previous:previous,current:session.repair){
            applyInterpolation(session,previous:previous,frames:frames)
            return
        }
        guard session.direct,let segment=draft.segment(at:session.frame.start) else{return}
        let snapshot=state,token=UUID()
        let lower=draft.sourceTime(previous.start,segment:segment)
        let upper=draft.sourceTime(session.frame.start,segment:segment)
        let sourceRange=MosaicTimeSpan(start:max(segment.clip.start,lower),end:min(segment.clip.end,upper))
        let url=draft.sourceURL(segment)
        correctionGeneration=token
        correctionLoading=Task{@MainActor in
            defer{if correctionGeneration==token{correctionLoading=nil}}
            do{
                let source=try await MosaicCorrectionTiming.index(url:url,domain:segment.clip.start...segment.clip.end,gap:sourceRange)
                try Task.checkCancellation()
                guard correctionGeneration==token,state==snapshot,correction?.repair==session.repair else{return}
                let local=correctionFrames(source,segment:segment)
                guard let frames=interpolationFrames(local,previous:previous,current:session.repair) else{
                    throw AdvancedMediaError.unavailable
                }
                applyInterpolation(session,previous:previous,frames:frames)
            }catch is CancellationError{}
            catch{if correctionGeneration==token{self.error=error.localizedDescription}}
        }
    }

    private func applyInterpolation(_ snapshot:MosaicCorrectionSession,previous:MosaicFrameRepair,frames:[MosaicCorrectionTiming]){
        var session=snapshot
        let end=session.repair
        let repairs=frames.compactMap{frame -> MosaicFrameRepair? in
            guard var repair=MosaicFrameRepair.interpolate(previous,end,at:frame.start,end:frame.end) else{return nil}
            repair.sourceClipID=session.sourceClipID;repair.sourceSpan=frame.sourceSpan
            return repair
        }
        guard repairs.count==frames.count else{return}
        var next=state.set
        guard next.replaceFrameRepairs(repairs),let first=repairs.first,let last=repairs.last else{return}
        next.reviewedGaps?.removeAll{$0.intersects(.init(start:first.start,end:last.end.nextDown))}
        modify{$0.set=next}
        session.saved=session.regions;session.savedAppearance=session.appearance;correction=session
        if session.direct{autoMode=false}
        error=nil;onReview()
    }

    @inline(never) private func correctionControls()->AnyView {
        guard let session=correction else{return AnyView(EmptyView())}
        let saved=state.set.frameRepair(at:session.frame.start)
        // 표시된 정확한 프레임의 추적 결과와 편집 가능한 추가 가림을 따로 유지합니다.
        let existingRegions = correctionFrameReady ? (answer?.coverage.trackedRegions(in:state.set.tracks) ?? []) : []
        return AnyView(VStack(alignment:.leading,spacing:10){
            // 제목과 프레임 이동은 각각 공통 헤더와 미리보기 재생 영역에서 담당합니다.
            if !correctionFrameReady {
                HStack(spacing:8){
                    if previewError {
                        MosaicWorkspaceTool(title:.retry,icon:"arrow.clockwise",toolbar:true){requestPreview(frameRequest)}
                    }else{
                        ProgressView()
                        Text(AppString.loadingVideoFrame.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }
            }else if session.changed {
                Label(AppString.mosaicFrameUnsaved.localized,systemImage:"pencil.circle")
                    .font(.caption).foregroundStyle(.orange)
            }else if let saved {
                Label((saved.confirmed == false ? AppString.mosaicFrameRecheck:AppString.mosaicFrameSaved).localized,
                      systemImage:saved.confirmed == false ? "exclamationmark.circle":"checkmark.circle.fill")
                    .font(.caption).foregroundStyle(saved.confirmed == false ? Color.orange:AppTheme.accent)
            }
            Text(AppString.mosaicFrameCorrectionHint.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                .fixedSize(horizontal:false,vertical:true)
            Divider()
            if correctionFrameReady {
                Text(AppString.mosaicTargets.format(Int64(existingRegions.count + session.regions.count)))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("editor.mosaic.frameTargetCount")
                ForEach(Array(existingRegions.enumerated()),id:\.offset){index,_ in
                    HStack(spacing:8){
                        Image(systemName:"checkmark.shield").foregroundStyle(AppTheme.accent)
                        VStack(alignment:.leading,spacing:3){
                            Text(AppString.mosaicTarget.format(Int64(index+1)))
                            Text(AppString.mosaicExistingCoverage.localized).font(.caption)
                                .foregroundStyle(AppTheme.secondaryText)
                        }
                        Spacer(minLength:0)
                    }.frame(minHeight:44).padding(.horizontal,6)
                        .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                }
            }
            ForEach(Array(session.regions.enumerated()),id:\.element.id){index,region in
                let active=session.selected==region.id
                HStack(spacing:4){
                    Button{correction?.selected=region.id}label:{
                        HStack(spacing:8){
                            Image(systemName:active ? "checkmark.circle.fill":"circle")
                                .foregroundStyle(active ? AppTheme.accent:AppTheme.secondaryText)
                            Text(AppString.mosaicTarget.format(Int64(existingRegions.count+index+1)))
                            Spacer(minLength:0)
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
                    Button{
                        correction?.regions.removeAll{$0.id==region.id}
                        if correction?.selected==region.id{correction?.selected=nil}
                        original=false;version+=1
                    }label:{
                        Image(systemName:"trash").font(.system(size:EditorPlatformUI.label(15),weight:.semibold))
                            .foregroundStyle(AppTheme.secondaryText).frame(width:44,height:44)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(AppString.delete.localized+" "+AppString.mosaicTarget.format(Int64(existingRegions.count+index+1)))
                        .editorPointerHelp(AppString.delete.rawValue)
                }.padding(.horizontal,6)
                    .background(active ? AppTheme.accent.opacity(0.13):AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
            }
            if let error{Text(verbatim:error).font(.caption).foregroundStyle(.orange)}
        }.frame(maxWidth:.infinity,alignment:.leading))
    }

    @inline(never) private func correctionToolBar()->AnyView {
        guard let session=correction else{return AnyView(EmptyView())}
        let saved=state.set.frameRepair(at:session.frame.start)
        return AnyView(MosaicCorrectionToolBar {
            MosaicWorkspaceTool(title:.mosaicFrameSaveShort,fullTitle:.mosaicFrameSave,icon:"checkmark.circle",
                toolbar:true,emphasized:true){saveCorrection()}
                .disabled(!correctionPreviewCurrent || session.regions.isEmpty)
                .accessibilityIdentifier("editor.mosaic.saveRepairFrame")
        } secondary:{
            MosaicWorkspaceTool(title:.mosaicFrameCopyShort,fullTitle:.mosaicFrameCopyPrevious,icon:"doc.on.doc",toolbar:true){
                if let prior=previousRepairForCopy {
                    correction?.regions=prior.regions;correction?.selected=prior.regions.first?.id
                    correction?.appearance=prior.appearance
                    original=false;version+=1
                }
            }.disabled(previousRepairForCopy==nil || !correctionFrameReady)
                .accessibilityIdentifier("editor.mosaic.copyRepairFrame")
            MosaicWorkspaceTool(title:.mosaicFrameInterpolateShort,fullTitle:.mosaicFrameInterpolate,
                icon:"point.topleft.down.to.point.bottomright.curvepath",toolbar:true){confirmInterpolation=true}
                .disabled(!canInterpolateCorrection)
                .accessibilityIdentifier("editor.mosaic.interpolateRepairFrame")
            MosaicWorkspaceTool(title:.mosaicFrameAbsentShort,fullTitle:.mosaicFrameAbsent,
                icon:"person.crop.rectangle.badge.minus",toolbar:true){confirmEmptyFrame=true}
                .disabled(!correctionPreviewCurrent || !original)
                .accessibilityIdentifier("editor.mosaic.emptyRepairFrame")
            MosaicWorkspaceTool(title:.cancel,fullTitle:.cancelChanges,icon:"arrow.uturn.backward",toolbar:true){
                correction?.regions=session.saved;correction?.selected=session.saved.first?.id
                correction?.appearance=session.savedAppearance;version+=1
            }.disabled(!session.changed || correctionLoading != nil)
                .accessibilityIdentifier("editor.mosaic.discardRepairFrame")
            MosaicWorkspaceTool(title:.mosaicFrameRemoveShort,fullTitle:.mosaicFrameRemove,icon:"trash",toolbar:true,destructive:true){
                guard let saved else{return}
                modify(invalidateReviews:false){
                    $0.set.removeFrameRepair(saved)
                    $0.set.reviewedGaps?.removeAll{$0.intersects(.init(start:saved.start,end:saved.end.nextDown))}
                }
                showCorrectionFrame(session.index)
            }.disabled(saved==nil || correctionLoading != nil)
                .accessibilityIdentifier("editor.mosaic.removeRepairFrame")
        })
    }

    private func reviewAction(_ review:MosaicGapReview)->MosaicReviewNavigationAction {
        MosaicReviewNavigationAction.resolve(selected:reviewSelection==review,original:original,
            playing:playing,scrubbing:scrubbing,requestedInside:review.span.contains(time),
            frameReady:frameValid && answer?.original==true,actualInside:review.span.contains(actualTime),
            previewFailed:previewError)
    }

    private func navigateReview(_ review:MosaicGapReview){
        let oldRequest=frameRequest
        reviewSelection=review
        reviewFocus=review.target == nil ? review.span : cachedGaps.first(where:{$0.intersects(review.span)})
        playing=false;scrubbing=false;original=true;correcting=nil
        let gap=review.span
        time=min(draft.clip.end-0.002,max(draft.clip.start,(gap.start+gap.end)/2))
        if let target=review.target {selected=target}
        else {
            selected=state.set.tracks.first(where:{
                $0.active(at:time) && $0.observation(at:time) == .uncertain &&
                (draft.compound==nil || state.owners[$0.id]==draft.segment(at:time)?.clip.id)
            })?.id ?? selected
        }
        if oldRequest==frameRequest && (previewError || !frameValid || answer?.original != true) {
            requestPreview(frameRequest)
        }
        onReview()
    }

    private func reviewButton(_ review:MosaicGapReview)->some View {
        let action=reviewAction(review)
        let title:AppString = action == .approve
            ? (review.target==nil ? .mosaicApproveReview:.mosaicMarkOffscreen)
            : (action == .waiting ? .loadingVideoFrame:(review.target==nil ? .mosaicNavigateGap:.mosaicReviewAbsence))
        let symbol=action == .approve
            ? (review.target==nil ? "checkmark.shield":"person.crop.rectangle.badge.minus")
            : (action == .waiting ? "hourglass":"location")
        let shortTitle:AppString
        switch action {
        case .waiting:shortTitle = .mosaicFrameLoadingShort
        case .navigate:shortTitle = review.target==nil ? .mosaicNavigateShort:.mosaicReviewAbsence
        case .approve:shortTitle = review.target==nil ? .mosaicApproveShort:.mosaicMarkOffscreen
        }
        return MosaicWorkspaceTool(title:shortTitle,fullTitle:title,icon:symbol,emphasized:action == .approve){
            // 실제 클릭 시에도 다시 확인하여 이전 프레임/다른 구간 승인을 차단합니다.
            switch reviewAction(review){
            case .navigate:navigateReview(review)
            case .waiting:break
            case .approve:gapToClear=review
            }
        }.disabled(action == .waiting)
    }

    private func showReviewNeeded(){
        workspaceStep = .review
        error=AppString.mosaicAnalysisNeedsReview.localized
        if !cachedGaps.isEmpty {
            reviewSelection=nil
            reviewFocus=nil
            reviewScrollRequest=UUID()
        }
    }

    private func modify(recomputeGaps:Bool=true,invalidateReviews:Bool=true,_ change:(inout MosaicDraftSnapshot)->Void){
        var next=state;change(&next)
        if invalidateReviews && recomputeGaps &&
            (next.set.tracks != state.set.tracks || next.set.automaticGaps != state.set.automaticGaps || next.dirty != state.dirty) {
            next.set.reviewedGaps=nil
        }
        guard next != state else{return}
        if sliderStart==nil{undo.append(state);if undo.count>30{undo.removeFirst()}}
        redo=[];state=next
        if recomputeGaps{reviewSelection=nil;cachedGaps=Self.reviewGaps(draft,set:next.set,owners:next.owners);cachedManualGaps=Self.manualReviewGaps(draft,set:next.set,owners:next.owners)}
        version+=1
    }
    private func sliderEditing(_ editing:Bool){
        if editing{if sliderStart==nil{sliderStart=state}}
        else if let start=sliderStart{
            if start != state{undo.append(start);if undo.count>30{undo.removeFirst()}}
            sliderStart=nil
        }
    }
    private func restore(undoing:Bool){
        if undoing,let prior=undo.popLast(){redo.append(state);state=prior}
        else if !undoing,let next=redo.popLast(){undo.append(state);state=next}
        else{return}
        if selectedIndex==nil{selected=state.set.tracks.first?.id}
        autoMode=state.set.automatic && state.set.tracks.allSatisfy{$0.automatic} && state.dirty.isEmpty
        correcting=nil;reviewSelection=nil;cachedGaps=Self.reviewGaps(draft,set:state.set,owners:state.owners);cachedManualGaps=Self.manualReviewGaps(draft,set:state.set,owners:state.owners);version+=1
    }
    private func remove(_ id:UUID){
        modify{value in
            if let existing=value.set.tracks.first(where:{$0.id==id}){
                value.set.invalidateFrameRepairs(in:existing.start...existing.end)
            }
            value.set.tracks.removeAll{$0.id==id};value.dirty.remove(id);value.owners.removeValue(forKey:id)
        }
        if selected==id{selected=state.set.tracks.first?.id};correcting=nil
        if state.set.tracks.isEmpty{allStyle=true}
    }
    private func place(id:UUID?,display:CGRect){
        guard frameValid,let answer,let box=MosaicGeometry.raw(display,size:answer.size,transform:answer.transform) else{return}
        let t=actualTime
        let target=correcting ?? id
        if let target,let index=state.set.tracks.firstIndex(where:{$0.id==target}){
            modify{value in
                var track=value.set.tracks[index]
                guard track.active(at:t),draft.compound==nil || value.owners[target]==draft.segment(at:t)?.clip.id else{return}
                if track.anchors.isEmpty,let first=track.samples.first(where:{$0.box != nil}),let box=first.box{
                    track.anchors=[.init(time:first.time,box:box)]
                }
                track.place(box,at:t);value.set.tracks[index]=track;value.dirty.insert(target)
                value.set.invalidateFrameRepairs(in:track.start...track.end)
            }
            selected=target
        }else{
            guard let segment=draft.segment(at:t) else{return}
            let end=draft.compound==nil ? draft.clip.end:segment.end
            guard manualCount<8,t<end-0.04 else{error=AppString.mosaicTargetLimit.localized;return}
            let empty=state.set.tracks.isEmpty
            // New manual regions default to exactly the drawn box; an existing automatic/legacy
            // appearance is not silently inherited. Preserve all earlier targets' settings.
            let manual=empty && style.boundedSelection == true ? style:style.manualSelection()
            let track=MosaicTrack(start:t,end:end,anchors:[.init(time:t,box:box)],appearance:empty ? nil:manual)
            modify{
                if empty{$0.set.appearance=manual}
                $0.set.tracks.append(track);$0.dirty.insert(track.id);$0.owners[track.id]=segment.clip.id
                $0.set.invalidateFrameRepairs(in:track.start...track.end)
            }
            allStyle=empty;selected=track.id
        }
        correcting=nil;error=nil;original=false
        autoMode=false
    }
    private func changeRange(_ id:UUID,start:Double,end:Double){
        guard let index=state.set.tracks.firstIndex(where:{$0.id==id}) else{return}
        let owner=draft.segments.first{$0.clip.id==state.owners[id]}
        let lower=draft.compound==nil ? draft.clip.start:(owner?.offset ?? draft.clip.start)
        let upper=draft.compound==nil ? draft.clip.end:(owner?.end ?? draft.clip.end)
        let a=max(lower,min(start,upper-0.001)),b=min(upper,max(a+0.001,end))
        modify{value in
            var track=value.set.tracks[index]
            if a==track.start && b==track.end{return}
            let seed=editableBox(track,at:a)
            value.set.invalidateFrameRepairs(in:min(track.start,a)...max(track.end,b))
            track.start=a;track.end=b
            track.anchors.removeAll{$0.time<a || $0.time>b}
            if let seed, !track.automatic || a<state.set.tracks[index].start || b>state.set.tracks[index].end {track.place(seed,at:a)}
            value.set.tracks[index]=track
            // 기존 분석 범위 안을 줄이는 것만으로 재분석하지 않습니다.
            if a<state.set.tracks[index].start || b>state.set.tracks[index].end || value.dirty.contains(id){
                value.dirty.insert(id)
            }
        }
        if state.dirty.contains(id){autoMode=false}
        original=false
    }
    private func changeStyle(_ edit:(inout MosaicAppearance)->Void){
        modify(recomputeGaps:false){value in
            var next=style;edit(&next)
            if allStyle {
                let previous=value.set.appearance
                value.set.appearance=next
                if var repairs=value.set.frameRepairs {
                    for i in repairs.indices {
                        var target=repairs[i].appearance ?? previous.manualSelection()
                        edit(&target);target.boundedSelection=true
                        repairs[i].appearance=target
                    }
                    value.set.frameRepairs=repairs
                }
                for i in value.set.tracks.indices {
                    // Change only the requested property; do not replace a target's safety margin
                    // or explicit bounds when its strength/shape is edited in the all-target mode.
                    var target=value.set.tracks[i].appearance ?? previous
                    edit(&target)
                    if value.set.tracks[i].automatic && target.boundedSelection != true { target=target.automaticSelection() }
                    value.set.tracks[i].appearance=target == next ? nil:target
                }
            }
            else if let i=selectedIndex{value.set.tracks[i].appearance=next}
        }
        original=false
    }

    private func confirmChanges(){
        error=nil
        if workspaceStep == .review && state.dirty.isEmpty && !cachedGaps.isEmpty { showReviewNeeded(); return }
        // 기존 분석에서 실패한 부분만 다시 시도합니다. 수동→자동 모드 교체는 기존 확인을 유지합니다.
        if state.dirty.isEmpty,!cachedGaps.isEmpty,
           !autoMode || (state.set.automatic && state.set.tracks.allSatisfy{$0.automatic}) {
            retryGaps(cachedGaps);return
        }
        switch confirmation {
        case .apply:
            if workspaceStep == .review { applyChanges() } else { workspaceStep = .review }
        case .manual:analyze(automatic:false)
        case .automatic:
            if state.set.tracks.contains(where:{!$0.automatic}) || !(state.set.frameRepairs?.isEmpty ?? true) {confirmAuto=true}
            else {analyze(automatic:true)}
        case .review:showReviewNeeded()
        }
    }

    // 분석 및 재분석은 초안에만 반영하고, 검토 단계의 명시적 확정만 저장합니다.
    private func applyChanges(){
        guard !busy,canApply else{return}
        playing=false
        if state==initialState{onCancel();return}
        let clear = !state.set.hasContent
        let applied:Bool
        if let onApplyGroup {
            let sets=Dictionary(uniqueKeysWithValues:draft.segments.map{($0.clip.id,draft.sourceSet(state.set,owners:state.owners,segment:$0))})
            applied=onApplyGroup(sets)
        }else{applied=onApply(clear ? nil:state.set)}
        if !applied{error=AppString.projectChangedDuringAnalysisAnalyzeAgain.localized}
    }

    // 각 선택 구간을 원본 PTS로 변환하고 해당 대상만 재분석합니다.
    // 실패/취소 시에는 원래 확인 좌표·다른 구간·프로젝트를 건드리지 않습니다.
    private func recoverGaps(_ snapshot:MosaicDraftSnapshot,requested:[MosaicTimeSpan],
                             token:UUID) async throws -> MosaicDraftSnapshot {
        var aggregate=MosaicTrackSet(appearance:snapshot.set.appearance)
        var owners:[UUID:UUID]=draft.compound==nil ? snapshot.owners:[:]
        let segments=draft.segments
        let recoveryStarted=ProcessInfo.processInfo.systemUptime
        for (segmentIndex,segment) in segments.enumerated() {
            try Task.checkCancellation()
            var set=draft.sourceSet(snapshot.set,owners:snapshot.owners,segment:segment)
            let sourceRequested=requested.compactMap{ span -> MosaicTimeSpan? in
                let lower=draft.compound==nil ? segment.clip.start:segment.offset
                let upper=draft.compound==nil ? segment.clip.end:segment.end
                let a=max(span.start,lower),b=min(span.end,upper)
                guard a<=b else{return nil}
                return .init(start:draft.sourceTime(a,segment:segment),end:draft.sourceTime(b,segment:segment))
            }
            let clip=segment.clip,url=draft.sourceURL(segment)
            let initialManualTracks=Dictionary(set.tracks.filter{!$0.automatic}.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
            // 한 원본 안에서 겹치는 정밀 검출 컨텍스트를 합칩니다. 실제 교체 범위는 각각 유지.
            let autoOnly=MosaicTrackSet(tracks:set.tracks.filter{$0.automatic},appearance:set.appearance,
                                        automaticGaps:set.automaticGaps,automatic:set.automatic,
                                        reviewedGaps:set.reviewedGaps,frameRepairs:set.frameRepairs)
            let autoGaps=autoOnly.unreviewedGaps.filter{gap in sourceRequested.contains{$0.intersects(gap)}}
            let autoBatches=MosaicRetryBatch.make(autoGaps,padding:0.3,domain:0...max(clip.end,clip.sourceDuration))
            struct ManualPlan {
                let index:Int
                var window:MosaicTrack
                var gaps:[MosaicTimeSpan]
                var dense:Bool{window.end-window.start<=2}
            }
            var plans:[ManualPlan]=[]
            for i in set.tracks.indices where !set.tracks[i].automatic {
                let track=set.tracks[i]
                let localGaps=set.excludingRepairs(track.gaps.map{.init(start:$0.lowerBound,end:$0.upperBound)})
                var own:[ManualPlan]=[]
                for gap in localGaps where sourceRequested.contains(where:{$0.intersects(gap)}) {
                    guard !(set.reviewedGaps?.contains{$0.covers(gap)} ?? false),
                          let window=track.retryWindow(for:gap) else{continue}
                    if let previous=own.last,window.start<=previous.window.end,
                       var union=track.retryWindow(for:.init(start:previous.gaps[0].start,end:gap.end)),
                       (union.end-union.start<=2)==previous.dense,previous.dense==(window.end-window.start<=2) {
                        // 각 종전 단독 재시도의 원래 관측 시드를 보존합니다.
                        for anchor in previous.window.anchors+window.anchors where !union.anchors.contains(where:{abs($0.time-anchor.time)<0.000001}){
                            union.anchors.append(anchor)
                        }
                        union.anchors.sort{$0.time<$1.time}
                        own[own.count-1].window=union;own[own.count-1].gaps.append(gap)
                    }else{own.append(.init(index:i,window:window,gaps:[gap]))}
                }
                plans += own
            }
            // 같은 시간대의 서로 다른 수동 대상은 한 디코더/프레임 패치를 공유합니다.
            // 정밀 샘플링 그룹을 섞지 않고 동일 ID는 한 묶음에 중복하지 않습니다.
            var manualBatches:[[ManualPlan]]=[]
            for plan in plans.sorted(by:{$0.window.start<$1.window.start}) {
                if let last=manualBatches.last,last.count<8,last[0].dense==plan.dense,
                   !last.contains(where:{$0.index==plan.index}),
                   plan.window.start <= (last.map{ $0.window.end }.max() ?? 0) {
                    manualBatches[manualBatches.count-1].append(plan)
                }else{manualBatches.append([plan])}
            }
            func weight(_ batch:[ManualPlan])->Double{
                max(0.001,(batch.map{$0.window.end}.max() ?? 0)-(batch.map{$0.window.start}.min() ?? 0))
            }
            let automaticWeight=autoBatches.reduce(0.0){$0+$1.window.end-$1.window.start}
            let total=max(0.001,automaticWeight + manualBatches.reduce(0.0){$0+weight($1)})
            var completed=0.0
            func report(_ prefix:Double,_ cost:Double)->@Sendable (FaceMosaicAnalysisProgress) async -> Void {
                return {status in
                    let fraction=(Double(segmentIndex)+min(1,(prefix+cost*status.fraction)/total))/Double(segments.count)
                    let elapsed=ProcessInfo.processInfo.systemUptime-recoveryStarted
                    await MainActor.run{if generation==token {
                        let shown=max(progress?.phase == .retrying ? (progress?.fraction ?? 0):0,fraction)
                        progress = .init(phase:.retrying,fraction:shown,elapsed:elapsed,
                            remaining:fraction>0.02 ? elapsed*(1-fraction)/fraction:nil)
                    }}
                }
            }
            for batch in autoBatches {
                try Task.checkCancellation()
                var window=clip;window.start=batch.window.start;window.end=batch.window.end
                let cost=window.end-window.start
                do {
                    let raw=try await AdvancedSubjectAnalyzer.shared.subjects(url:url,clip:window,facesOnly:true,
                        blur:set.appearance.blur,progress:{_ in},detail:report(completed,cost),retryUnresolved:true,detailed:true)
                    let detected=MosaicTrackSet.fromDetectedFaces(raw,range:window.start...window.end,appearance:set.appearance)
                    for gap in batch.gaps {_=set.replaceAutomaticGap(gap,with:detected)}
                }catch is CancellationError{throw CancellationError()}
                catch{/* 실패 구간은 보존하고 다음 구간을 검사합니다. */}
                completed+=cost
            }
            for batch in manualBatches {
                try Task.checkCancellation()
                let cost=weight(batch)
                do {
                    let detail=report(completed,cost)
                    let output=try await ManualMosaicAnalyzer.shared.analyze(url:url,clip:clip,tracks:batch.map(\.window),
                        retryUnresolved:true,dense:batch[0].dense){status in await detail(status)}
                    for plan in batch {
                        if let recovered=output.first(where:{$0.id==plan.window.id}),
                           let index=set.tracks.firstIndex(where:{$0.id==plan.window.id}) {
                            for gap in plan.gaps{set.tracks[index].mergeRetry(recovered,in:gap)}
                        }
                    }
                }catch is CancellationError{throw CancellationError()}
                catch{/* 실제 분석 실패는 미확인 그대로 둡니다. */}
                // 합친 작업에서만 실패했다면 기존의 개별 창으로 한 번 재시도합니다.
                // 다른 대상과의 모호한 일치 때문에 기존보다 추적을 덜 확인하는 상황을 방지합니다.
                for plan in batch where batch.count>1 || plan.gaps.count>1 {
                    guard let index=set.tracks.firstIndex(where:{$0.id==plan.window.id}) else{continue}
                    for gap in plan.gaps {
                        try Task.checkCancellation()
                        let unresolved=set.excludingRepairs(set.tracks[index].gaps.map{.init(start:$0.lowerBound,end:$0.upperBound)})
                        guard unresolved.contains(where:{$0.intersects(gap)}),
                              let original=initialManualTracks[plan.window.id]?.retryWindow(for:gap) else{continue}
                        do{
                            let detail=report(completed,cost)
                            let isolated=try await ManualMosaicAnalyzer.shared.analyze(url:url,clip:clip,tracks:[original],
                                retryUnresolved:true,dense:original.end-original.start<=2){status in await detail(status)}
                            if let recovered=isolated.first{set.tracks[index].mergeRetry(recovered,in:gap)}
                        }catch is CancellationError{throw CancellationError()}
                        catch{/* 미확인 보존 */}
                    }
                }
                completed+=cost
            }
            draft.append(set,segment:segment,to:&aggregate,owners:&owners)
        }
        return MosaicDraftSnapshot(set:aggregate,dirty:snapshot.dirty,owners:owners)
    }

    private func retryGaps(_ gaps:[MosaicTimeSpan]){
        guard !busy,state.dirty.isEmpty,!gaps.isEmpty,gaps.allSatisfy({cachedGaps.contains($0)}) else{return}
        playing=false;correcting=nil;reviewSelection=nil;reviewScrollRequest=nil;error=nil;progress=nil
        let token=UUID();generation=token
        let snapshot=state
        let background = FrameContinuedWork(title: AppString.p1MosaicRetrying.localized, gpu: true,
            progress: { progress?.fraction }, cancel: { if generation == token { task?.cancel() } })
        analysisBackgroundWork = background
        task=Task{@MainActor in
            defer{background.finish();if generation==token{analysisBackgroundWork=nil;task=nil;progress=nil}}
            do {
                let next=try await recoverGaps(snapshot,requested:gaps,token:token)
                try Task.checkCancellation()
                guard generation==token,state==snapshot else{return}
                modify(invalidateReviews:false){$0=next};original=false
                background.succeed()
                if selectedIndex==nil{selected=state.set.tracks.first?.id}
                if MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:next.set.hasTargets,dirty:false,gaps:cachedGaps){
                    task=nil;progress=nil;workspaceStep = .review
                } else if cachedGaps.isEmpty {error=AppString.p1NoSubject.localized}
                else{task=nil;progress=nil;showReviewNeeded()}
            }catch is CancellationError{}
            catch{if generation==token{self.error=error.localizedDescription}}
        }
    }

    private func cancelAnalysis(){generation=UUID();task?.cancel();task=nil;analysisBackgroundWork=nil;progress=nil;reviewScrollRequest=nil}
    private func analyze(automatic:Bool){
        guard !busy,automatic || canAnalyze else{return}
        workspaceStep = .analysis
        playing=false;correcting=nil;reviewSelection=nil;reviewScrollRequest=nil;error=nil;progress=nil
        let token=UUID();generation=token
        let snapshot=state,requestedIDs=analysisTargets
        let background = FrameContinuedWork(title: AppString.p1AutoMosaic.localized, gpu: true,
            progress: { progress?.fraction }, cancel: { if generation == token { task?.cancel() } })
        analysisBackgroundWork = background
        task=Task{@MainActor in
            defer{background.finish();if generation==token{analysisBackgroundWork=nil;task=nil;progress=nil}}
            do {
                var next=snapshot
                if automatic {
                    next.set=MosaicTrackSet(appearance:snapshot.set.appearance.detectedFaceSelection());next.owners=[:];next.dirty=[]
                }
                let segments=draft.segments
                for (index,segment) in segments.enumerated() {
                    try Task.checkCancellation()
                    let clip=segment.clip,url=draft.sourceURL(segment)
                    let detail: @Sendable (FaceMosaicAnalysisProgress) async -> Void={status in
                        let fraction=(Double(index)+status.fraction)/Double(segments.count)
                        await MainActor.run{if generation==token{
                            progress = .init(phase:status.phase,fraction:fraction,elapsed:status.elapsed,remaining:status.remaining)
                        }}
                    }
                    if automatic {
                        let analysis=try await AdvancedSubjectAnalyzer.shared.subjects(url:url,clip:clip,facesOnly:true,
                            blur:snapshot.set.appearance.blur,progress:{_ in},detail:detail,retryUnresolved:snapshot.set.automatic && !cachedGaps.isEmpty)
                        let set=MosaicTrackSet.fromDetectedFaces(analysis,range:clip.start...clip.end,
                            appearance:snapshot.set.appearance.detectedFaceSelection())
                        var aggregate=next.set,owners=next.owners
                        draft.append(set,segment:segment,to:&aggregate,owners:&owners)
                        next.set=aggregate;next.owners=owners
                    }else{
                        let dirty=snapshot.set.tracks.filter{requestedIDs.contains($0.id) && (draft.compound==nil || snapshot.owners[$0.id]==clip.id)}
                        var replacements:[UUID:MosaicTrack]=[:]
                        for start in stride(from:0,to:dirty.count,by:8){
                            let batch=Array(dirty[start..<min(dirty.count,start+8)]).map{draft.track($0,segment:segment,toSource:true)}
                            let analyzed=try await ManualMosaicAnalyzer.shared.analyze(url:url,clip:clip,tracks:batch,retryUnresolved:batch.contains{!$0.samples.isEmpty && !$0.gaps.isEmpty}){status in
                                let fraction=(Double(start)+status.fraction*Double(batch.count))/Double(dirty.count)
                                await detail(.init(phase:status.phase,fraction:fraction,elapsed:status.elapsed,remaining:status.remaining))
                            }
                            for track in analyzed{replacements[track.id]=draft.track(track,segment:segment,toSource:false)}
                        }
                        next.set.tracks=next.set.tracks.map{replacements[$0.id] ?? $0}
                        next.dirty.subtract(replacements.keys)
                    }
                }
                try Task.checkCancellation()
                // 일반 분석 후 짧고 제한된 실패만 자동으로 한 번 더 실제 프레임 검출.
                // 긴 미확인 구간은 구간별 재시도 버튼으로 선택할 수 있습니다.
                let firstGaps=Self.reviewGaps(draft,set:next.set,owners:next.owners)
                var budget=12.0,short:[MosaicTimeSpan]=[]
                for gap in firstGaps where gap.end-gap.start<=0.5 && short.count<16 {
                    let cost=gap.end-gap.start+0.6
                    if cost<=budget {short.append(gap);budget-=cost}
                }
                if !short.isEmpty,next.dirty.isEmpty {
                    next=try await recoverGaps(next,requested:short,token:token)
                }
                try Task.checkCancellation()
                guard generation==token,state==snapshot else{return}
                let gaps=Self.reviewGaps(draft,set:next.set,owners:next.owners)
                if automatic && next.set.tracks.isEmpty && gaps.isEmpty {
                    error=AppString.p1NoSubject.localized;return
                }
                modify{$0=next};original=false
                background.succeed()
                if selectedIndex==nil{selected=state.set.tracks.first?.id}
                if MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:next.set.hasTargets,dirty:!next.dirty.isEmpty,gaps:gaps){
                    task=nil;progress=nil
                    workspaceStep = .review
                }else if next.set.tracks.isEmpty && gaps.isEmpty{
                    error=AppString.p1NoSubject.localized
                }else{
                    task=nil;progress=nil;showReviewNeeded()
                }
            }catch is CancellationError{}
            catch{if generation==token{self.error=error.localizedDescription}}
        }
    }
    // 진행 중인 디코딩은 취소하지 않고, 대기 요청만 최신 값으로 교체합니다.
    // 조작 중에도 완료된 프레임을 표시하며 손을 놓으면 정확한 PTS로 다시 디코딩합니다.
    private func requestPreview(_ key:MosaicFrameKey){
        guard scenePhase == .active else{return}
        pendingFrameKey=key
        guard previewWorker==nil else{return}
        let token=UUID();previewGeneration=token
        previewWorker=Task{@MainActor in
            defer{if previewGeneration==token{previewWorker=nil}}
            while !Task.isCancelled,previewGeneration==token,pendingFrameKey != nil{
                let request=frameRequest
                pendingFrameKey=nil
                await loadFrame(request,token:token)
            }
        }
    }
    private func cancelPreview(){
        previewGeneration=UUID();previewWorker?.cancel();previewWorker=nil;pendingFrameKey=nil
    }
    private func loadFrame(_ request:MosaicFrameKey,token:UUID) async {
        let requested=request.time,raw=request.original
        guard let segment=draft.segment(at:requested) else{return}
        let set:MosaicTrackSet
        if let session=correction,request.sourcePTS==session.frame.timestamp,!raw {
            let saved=state.set.frameRepair(at:session.frame.start)
            set=draft.correctionPreviewSet(state.set,owners:state.owners,segment:segment,repair:session.repair,
                savedConfirmed:saved?.confirmed,changed:session.changed || saved==nil)
        }else{
            set=draft.sourceSet(state.set,owners:state.owners,segment:segment)
        }
        let pending=state.dirty
        do{
            let source=request.sourcePTS?.seconds ?? min(segment.clip.end-0.002,max(segment.clip.start,draft.sourceTime(requested,segment:segment)))
            let frame=try await loader.frame(time:source,set:set,pendingAnchors:pending,original:raw,sourceURL:draft.sourceURL(segment),sourceDomain:segment.clip.start...segment.clip.end,exact:request.exact,sourceTimestamp:request.sourcePTS)
            let image=MosaicDisplayedFrame(image:frame.image,requested:requested,exact:frame.exact,original:frame.original,
                actual:draft.localTime(frame.actual,segment:segment),sourcePTS:frame.sourcePTS,size:frame.size,transform:frame.transform,coverage:frame.coverage)
            try Task.checkCancellation()
            if request.exact,let expected=request.sourcePTS,abs(frame.sourcePTS-expected.seconds)>=0.000001{throw AdvancedMediaError.unavailable}
            guard previewGeneration==token,original==raw else{return}
            if request.sourcePTS != nil,!scrubbing,request != frameRequest{return}
            answer=image;presentedFrameKey=request;previewError=false
        }catch is CancellationError{}
        catch{if !Task.isCancelled,previewGeneration==token,frameRequest==request{answer=nil;presentedFrameKey=nil;previewError=true}}
    }
    private func reviewPlayback() async {
        guard playing else{return}
        if time>=draft.clip.end-0.05{time=draft.clip.start}
        while playing && !Task.isCancelled{
            try? await Task.sleep(for:.milliseconds(100))
            guard playing,!Task.isCancelled else{return}
            // 느린 원본에서 프레임 요청을 폭주시켜 이전 결과를 계속 취소하지 않습니다.
            if answer?.requested != time{if previewError{playing=false};continue}
            let next=min(draft.clip.end-0.002,time+0.1)
            if next<=time+0.0001{playing=false;return}
            time=next
        }
    }
}

// 선택·이동·모서리 조절·추가를 하나의 제스처 소유자로 처리합니다.
private struct MosaicSelectionSurface:View {
    let frame:MosaicDisplayedFrame
    let tracks:[MosaicTrack]
    let selected:UUID?
    let correcting:UUID?
    let time:Double
    let enabled:Bool
    let showMarkers:Bool
    var repairEditing=false
    var repairIndexOffset=0
    let onSelect:(UUID?)->Void
    let onPlace:(UUID?,CGRect)->Void
    @State private var gesture:GestureState?
    @State private var draftBox:CGRect?
    private struct GestureState {
        var id:UUID?
        var original:CGRect?
        var corner:Int?
        var start:CGPoint
    }
    private func display(_ track:MosaicTrack)->CGRect? {
        track.editableBox(at:time).flatMap{MosaicGeometry.display($0,size:frame.size,transform:frame.transform)}
    }
    private func applied(_ track:MosaicTrack)->MosaicRenderRegion? {
        guard track.automatic,!frame.original else{return nil}
        return frame.coverage.regions.first{$0.trackID==track.id}
    }
    private func shown(_ track:MosaicTrack)->CGRect? {
        if track.automatic && !frame.original {
            return applied(track)?.footprint.flatMap{MosaicGeometry.display($0,size:frame.size,transform:frame.transform,clipped:false)}
        }
        return display(track)
    }
    var body:some View {
        GeometryReader{geo in
            let factor=min(geo.size.width/CGFloat(frame.image.width),geo.size.height/CGFloat(frame.image.height))
            let size=CGSize(width:CGFloat(frame.image.width)*factor,height:CGFloat(frame.image.height)*factor)
            ZStack(alignment:.topLeading){
                Image(decorative:frame.image,scale:1).resizable().frame(width:size.width,height:size.height)
                if showMarkers && !frame.original {
                    ForEach(Array(frame.coverage.regions.enumerated()),id:\.offset){index,region in
                        if !tracks.contains(where:{$0.id==region.trackID && ($0.automatic ||
                            (repairEditing && region.footprint==region.box))}),
                           let footprint=region.footprint,
                           let box=MosaicGeometry.display(footprint,size:frame.size,transform:frame.transform,clipped:false) {
                            coverageMarker(box,ellipse:region.appearance.ellipse,size:size,
                                index:repairEditing && index<repairIndexOffset ? index+1:nil)
                        }
                    }
                }
                ForEach(Array(tracks.enumerated().filter{$0.element.active(at:time)}),id:\.element.id){index,track in
                    if showMarkers,let box=(gesture?.id==track.id ? draftBox:nil) ?? shown(track){
                        let region=applied(track)
                        marker(box,active:selected==track.id,index:repairIndexOffset+index+1,size:size,
                               ellipse:(region?.appearance.ellipse == true || (repairEditing && track.appearance?.ellipse==true)) && gesture?.id != track.id,
                               handles:region==nil)
                    }
                }
                if gesture?.id==nil,let draftBox{marker(draftBox,active:true,index:nil,size:size)}
            }.frame(width:size.width,height:size.height).clipped().contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged{value in
                    guard enabled,size.width>0,size.height>0 else{return}
                    let p=point(value.startLocation,size)
                    if gesture==nil{
                        if let correcting {
                            gesture = .init(id:correcting,original:nil,corner:nil,start:p)
                        }else{
                            let selectedBox=tracks.first(where:{$0.id==selected}).flatMap(display)
                            if let selected,let track=tracks.first(where:{$0.id==selected}),applied(track)==nil,
                               let box=selectedBox,let corner=corner(at:value.startLocation,box:box,size:size){
                                gesture = .init(id:selected,original:box,corner:corner,start:p)
                            }else if let hit=tracks.reversed().first(where:{shown($0)?.contains(p)==true}),let box=display(hit){
                                gesture = .init(id:hit.id,original:box,corner:nil,start:p)
                            }else{gesture = .init(id:nil,original:nil,corner:nil,start:p)}
                        }
                    }
                    guard let gesture else{return}
                    let q=point(value.location,size)
                    if let box=gesture.original,let c=gesture.corner{
                        let other=CGPoint(x:c==0 || c==2 ? box.maxX:box.minX,y:c<2 ? box.minY:box.maxY)
                        draftBox=rect(other,q)
                    }else if let box=gesture.original{
                        draftBox=CGRect(x:min(1-box.width,max(0,box.minX+q.x-gesture.start.x)),
                            y:min(1-box.height,max(0,box.minY+q.y-gesture.start.y)),width:box.width,height:box.height)
                    }else{draftBox=rect(gesture.start,q)}
                }.onEnded{value in
                    defer{gesture=nil;draftBox=nil}
                    guard enabled,let gesture,let box=draftBox else{return}
                    let distance=hypot(value.translation.width,value.translation.height)
                    if distance<5,let id=gesture.id,gesture.original != nil{onSelect(id);return}
                    if distance<5,gesture.id==nil{onSelect(nil);return}
                    onPlace(gesture.id,box)
                })
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private func point(_ value:CGPoint,_ size:CGSize)->CGPoint{
        CGPoint(x:min(1,max(0,value.x/size.width)),y:min(1,max(0,1-value.y/size.height)))
    }
    private func rect(_ a:CGPoint,_ b:CGPoint)->CGRect{
        let w=max(0.025,abs(a.x-b.x)),h=max(0.025,abs(a.y-b.y))
        return CGRect(x:min(1-w,max(0,(a.x+b.x-w)/2)),y:min(1-h,max(0,(a.y+b.y-h)/2)),width:w,height:h)
    }
    private func corner(at point:CGPoint,box:CGRect,size:CGSize)->Int?{
        let positions=[CGPoint(x:box.minX,y:box.maxY),CGPoint(x:box.maxX,y:box.maxY),
                       CGPoint(x:box.minX,y:box.minY),CGPoint(x:box.maxX,y:box.minY)]
        return positions.indices.first{let p=positions[$0];return hypot(p.x*size.width-point.x,(1-p.y)*size.height-point.y)<22}
    }
    private func coverageMarker(_ box:CGRect,ellipse:Bool,size:CGSize,index:Int?=nil)->some View {
        let rect=CGRect(x:box.minX*size.width,y:(1-box.maxY)*size.height,width:box.width*size.width,height:box.height*size.height)
        return Path{path in
            if ellipse {path.addEllipse(in:rect)}
            else {path.addRect(rect)}
        }.stroke(Color.orange,style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
            .frame(width:size.width,height:size.height)
            .overlay(alignment:.topLeading) {
                if let index {
                    Text(verbatim:String(index)).font(.caption2.bold()).padding(3)
                        .background(AppTheme.elevated).foregroundStyle(.orange)
                        .position(x:min(size.width-10,max(10,rect.minX+10)),y:min(size.height-10,max(10,rect.minY+10)))
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func marker(_ box:CGRect,active:Bool,index:Int?,size:CGSize,ellipse:Bool=false,handles:Bool=true)->some View{
        let w=box.width*size.width,h=box.height*size.height
        return ZStack(alignment:.topLeading){
            if ellipse {Ellipse().strokeBorder(active ? AppTheme.accent:Color.white,lineWidth:active ? 2:1)}
            else {Rectangle().strokeBorder(active ? AppTheme.accent:Color.white,lineWidth:active ? 2:1)}
            if let index{Text(verbatim:String(index)).font(.caption2.bold()).padding(3).background(AppTheme.accent).foregroundStyle(.white)}
            if active && handles{
                ForEach([0,1,2,3],id:\.self){i in
                    Rectangle().fill(Color.white).frame(width:10,height:10)
                        .position(x:i%2==0 ? 0:w,y:i<2 ? 0:h)
                }
            }
        }.frame(width:w,height:h).position(x:box.midX*size.width,y:(1-box.midY)*size.height).allowsHitTesting(false)
    }
}
