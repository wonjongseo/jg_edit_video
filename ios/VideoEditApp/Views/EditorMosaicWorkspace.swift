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
        return result.clipped(to:segment.clip.start...segment.clip.end)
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
}

struct MosaicDisplayedFrame: @unchecked Sendable {
    let image:CGImage
    let requested:Double
    let exact:Bool
    let original:Bool
    let actual:Double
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
    private var actual=0.0
    private var size=CGSize.zero
    private var transform=CGAffineTransform.identity
    init(url:URL){self.url=url}

    func frame(time:Double,set:MosaicTrackSet,pendingAnchors:Set<UUID>,original:Bool,sourceURL:URL,sourceDomain:ClosedRange<Double>,exact:Bool=true) async throws -> MosaicDisplayedFrame {
        if url != sourceURL { url=sourceURL;generator=nil;raw=nil;lastRequested=nil }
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
        if let raw,lastRequested==time,(!exact || lastExact) {frame=raw;pts=actual}
        else {
            let tolerance=exact ? CMTime.zero:CMTime(seconds:0.1,preferredTimescale:60000)
            generator.requestedTimeToleranceBefore=tolerance;generator.requestedTimeToleranceAfter=tolerance
            let result=try await generator.image(at:CMTime(seconds:time,preferredTimescale:60000))
            try Task.checkCancellation()
            guard url==sourceURL else{throw CancellationError()}
            frame=result.0;pts=result.1.seconds.isFinite ? result.1.seconds:time
            raw=frame;lastRequested=time;lastExact=exact;actual=pts
        }
        try Task.checkCancellation()
        let input=CIImage(cgImage:frame)
        let effectivePTS=min(sourceDomain.upperBound-min(0.000001,(sourceDomain.upperBound-sourceDomain.lowerBound)/2),max(sourceDomain.lowerBound,pts))
        let coverage=set.coverage(at:effectivePTS,pendingAnchors:pendingAnchors)
        let rendered=original ? input:FrameRenderPipeline.renderMosaic(input,coverage:coverage,protectUncertain:false)
        let output=rendered.oriented(orientation)
        guard let image=context.createCGImage(output,from:output.extent.integral) else{throw AdvancedMediaError.unavailable}
        return MosaicDisplayedFrame(image:image,requested:time,exact:exact,original:original,actual:effectivePTS,size:size,transform:transform,coverage:coverage)
    }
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
    @State private var autoMode=false
    @State private var original=true
    @State private var allStyle=true
    @State private var answer:MosaicDisplayedFrame?
    @State private var previewError=false
    @State private var version=0
    @State private var playing=false
    @State private var scrubbing=false
    @State private var pendingFrameKey:MosaicFrameKey?
    @State private var previewWorker:Task<Void,Never>?
    @State private var previewGeneration=UUID()
    @State private var task:Task<Void,Never>?
    @State private var progress:FaceMosaicAnalysisProgress?
    @State private var generation=UUID()
    @State private var error:String?
    @State private var confirmReset=false
    @State private var confirmAuto=false
    @State private var gapToClear:MosaicGapReview?
    @State private var reviewSelection:MosaicGapReview?
    @State private var reviewScrollRequest:UUID?
    @State private var loader:MosaicFramePreview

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
    private var frameRequest:MosaicFrameKey{.init(time:time,version:version,original:original,exact:!scrubbing)}
    private var frameValid:Bool{!scrubbing && answer?.exact == true && answer?.requested==time}
    private var canApply:Bool{
        MosaicWorkspaceApplyPolicy.canApply(hasChanges:state != initialState,dirty:!state.dirty.isEmpty,gaps:cachedGaps)
    }
    private var confirmation:MosaicWorkspaceApplyPolicy.Confirmation {
        MosaicWorkspaceApplyPolicy.confirmation(autoMode:autoMode,
            automaticResult:state.set.automatic && state.set.tracks.allSatisfy{$0.automatic},
            hasManualWork:!analysisTargets.isEmpty,canAnalyze:canAnalyze,
            hasChanges:state != initialState,dirty:!state.dirty.isEmpty,gaps:cachedGaps)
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
            if !gaps.isEmpty{result[track.id]=gaps}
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
        .onDisappear{cancelAnalysis();cancelPreview();playing=false}
        .onChange(of:scenePhase){_,phase in
            if phase != .active {playing=false;scrubbing=false;cancelAnalysis();cancelPreview()}
            else {requestPreview(frameRequest)}
        }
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
        EditorWorkspaceHeader(title:AppString.p1AutoMosaic.rawValue){
            EditorHeaderActionButton(.cancel,label:AppString.cancel.rawValue){playing=false;cancelAnalysis();onCancel()}
        } trailing:{
            EditorHeaderActionButton(.confirm,label:AppString.apply.rawValue){
                confirmChanges()
            }.disabled(busy)
                .tutorialHighlight(tutorialStep == .mosaic && !busy && (autoMode || !state.set.tracks.isEmpty), priority: 10)
        }
    }

    @inline(never) private func workspace(_ layout:MosaicWorkspaceLayout)->AnyView {
        let preview=preview()
        let settings=AnyView(ScrollViewReader { proxy in
            ScrollView(.vertical) { controls().padding(10) }
                .tutorialTargetViewport().scrollIndicators(.visible)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(AppTheme.surface,in:RoundedRectangle(cornerRadius:12))
                .accessibilityIdentifier("editor.mosaic.settingsScroll")
                .task(id:reviewScrollRequest) {
                    guard let request=reviewScrollRequest,!busy,!cachedGaps.isEmpty else{return}
                    // 진행 표시가 검토 목록으로 교체되고 레이아웃이 갱신된 뒤 한 번만 이동합니다.
                    try? await Task.sleep(for:.milliseconds(80))
                    guard !Task.isCancelled,reviewScrollRequest==request,!busy,!cachedGaps.isEmpty else{return}
                    withAnimation(reduceMotion ? nil:.easeInOut(duration:0.25)){
                        proxy.scrollTo("editor.mosaic.reviewSection",anchor:.top)
                    }
                    reviewScrollRequest=nil
                }
        })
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
            if let answer, answer.original == original, let segment=draft.segment(at:answer.requested) {
                let local=draft.sourceSet(state.set,owners:state.owners,segment:segment)
                MosaicSelectionSurface(frame:answer,tracks:local.tracks,selected:selected,correcting:correcting,
                    time:draft.sourceTime(answer.actual,segment:segment),enabled:frameValid && !busy && !playing,showMarkers:frameValid && !playing,
                    onSelect:{selected=$0;correcting=nil},onPlace:{id,box in place(id:id,display:box)})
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
            HStack(spacing:8) {
                Button{playing.toggle();if playing{original=false;correcting=nil;onReview()}}label:{
                    Image(systemName:playing ? "pause.fill":"play.fill").frame(width:44,height:44)
                }.buttonStyle(.plain).disabled(busy || answer==nil)
                    .accessibilityLabel(AppString.mosaicReviewPlay.localized)
                    .tutorialHighlight(tutorialStep == .mosaicReview && !busy && !playing && answer != nil, priority: 10)
                VStack(spacing:0) {
                    Slider(value:Binding(get:{time},set:{playing=false;time=$0;correcting=nil}),
                           in:draft.clip.start...max(draft.clip.start+0.001,draft.clip.end-0.002),
                           onEditingChanged:{scrubbing=$0;if $0{playing=false;correcting=nil}})
                        .tint(AppTheme.accent).disabled(busy)
                        .accessibilityIdentifier("editor.mosaic.timeSlider")
                    HStack {
                        Text(verbatim:(time-draft.clip.start).timeLabel)
                        Spacer()
                        Text(verbatim:(draft.clip.end-draft.clip.start).timeLabel)
                    }.font(.caption2).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                }
            }
            HStack(spacing:8) {
                Toggle(AppString.mosaicShowOriginal.localized,isOn:$original)
                    .font(.caption).toggleStyle(.switch).disabled(busy)
                if !original,answer?.original == false,answer?.coverage.uncertain == true {
                    Image(systemName:"exclamationmark.shield.fill").foregroundStyle(.orange)
                        .accessibilityLabel(AppString.mosaicUncertainPreview.localized)
                }
            }.padding(.top,8)
        }.padding(.horizontal,8))
    }

    @inline(never) private func controls()->AnyView {
        AnyView(VStack(alignment:.leading,spacing:12){
            Picker(AppString.p1AutoMosaic.localized,selection:$autoMode){
                Text(AppString.mosaicManual.localized).tag(false)
                Text(AppString.mosaicAutoDetect.localized).tag(true)
            }.pickerStyle(.segmented).disabled(busy)
                .tutorialHighlight(tutorialStep == .mosaic && !busy && state.set.tracks.isEmpty)
            Text((autoMode ? AppString.mosaicAutoHint:AppString.mosaicManualHint).localized)
                .font(.footnote).foregroundStyle(AppTheme.secondaryText)
            if busy {progressControls}
            else {
                if !state.dirty.isEmpty{Text(AppString.mosaicPending.localized).font(.caption).foregroundStyle(.orange)}
                else if !cachedGaps.isEmpty{Text(AppString.mosaicAnalysisNeedsReview.localized).font(.caption).foregroundStyle(.orange)}
                if !original,answer?.original == false,answer?.coverage.uncertain == true {
                    Label(AppString.mosaicUncertainPreview.localized,systemImage:"exclamationmark.shield")
                        .font(.caption).foregroundStyle(.orange)
                }
                appearanceControls()
                Divider()
                targetControls()
                Divider()
                reviewControls().id("editor.mosaic.reviewSection")
            }
            if let error,cachedGaps.isEmpty || error != AppString.mosaicAnalysisNeedsReview.localized {
                Text(verbatim:error).font(.footnote).foregroundStyle(.orange)
            }
        }.frame(maxWidth:.infinity,alignment:.leading))
    }
    private var progressControls:some View {
        VStack(alignment:.leading,spacing:8){
            if let progress{
                ProgressView(value:progress.fraction)
                let phase:AppString = {
                    switch progress.phase{case .resuming:return .p1MosaicResume;case .analyzing:return .p1MosaicAnalyzing
                    case .retrying:return .p1MosaicRetrying;case .finishing:return .p1MosaicFinishing}
                }()
                Text(phase.localized)
                if let remaining=progress.remaining{Text(AppString.p1MosaicTiming.format(progress.elapsed.timeLabel,remaining.timeLabel)).font(.caption)}
                else{Text(AppString.p1MosaicElapsed.format(progress.elapsed.timeLabel)).font(.caption)}
            }else{ProgressView()}
            Text(AppString.p1MosaicResumeHint.localized).font(.caption)
            Button(AppString.cancel.localized){cancelAnalysis()}.buttonStyle(.bordered)
        }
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
                Button(AppString.reset.localized){confirmReset=true}.disabled(state.set.tracks.isEmpty && state.set.automaticGaps.isEmpty)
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
        return AnyView(VStack(alignment:.leading,spacing:6){
            Text(AppString.p1ReviewGaps.localized).font(.subheadline.weight(.semibold))
            Text(AppString.p1ReviewMosaic.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            if !gaps.isEmpty {
                Text(AppString.mosaicAnalysisNeedsReview.localized).font(.caption).foregroundStyle(.orange)
                Text(AppString.mosaicGapSummary.format(Int64(gaps.count),gaps.reduce(0.0){$0+max(0,$1.end-$1.start)}.timeLabel))
                    .font(.caption).foregroundStyle(.orange)
            }
            if let reviewed=state.set.reviewedGaps,!reviewed.isEmpty {
                Text(AppString.mosaicApprovedSummary.format(Int64(reviewed.count))).font(.caption).foregroundStyle(AppTheme.secondaryText)
                Button(AppString.mosaicRevokeReviews.localized){modify(invalidateReviews:false){$0.set.reviewedGaps=nil}}
                    .font(.caption)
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
            if gaps.isEmpty{Text(AppString.p1NoGaps.localized).font(.caption)}
            LazyVStack(alignment:.leading){
                ForEach(Array(gaps.enumerated()),id:\.offset){index,gap in
                    let review=MosaicGapReview(span:gap,target:nil)
                    VStack(alignment:.leading,spacing:4){
                        Button{navigateReview(review,fromStart:true)}label:{
                            Text(verbatim:(gap.start-draft.clip.start).timeLabel+" – "+(gap.end-draft.clip.start).timeLabel)
                                .frame(minHeight:44)
                        }
                        HStack{
                            Button{retryGaps([gap])}label:{
                                Label(AppString.mosaicRetryGap.localized,systemImage:"arrow.clockwise").frame(minHeight:44)
                            }
                            reviewButton(review)
                                .accessibilityIdentifier("editor.mosaic.reviewAction.\(index)")
                        }.font(.caption).buttonStyle(.bordered).disabled(!state.dirty.isEmpty)
                    }.padding(.vertical,4)
                }
                // 수동 대상의 화면 밖 판정에도 탐색/확정의 두 단계를 동일하게 적용합니다.
                if let selected,!state.dirty.contains(selected),let ownGaps=cachedManualGaps[selected] {
                    ForEach(Array(ownGaps.filter{gap in cachedGaps.contains{$0.intersects(gap)}}.enumerated()),id:\.offset){_,gap in
                        VStack(alignment:.leading,spacing:4) {
                            Text(verbatim:(gap.start-draft.clip.start).timeLabel+" – "+(gap.end-draft.clip.start).timeLabel)
                            reviewButton(.init(span:gap,target:selected))
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("editor.mosaic.markOffscreen")
                        }.font(.caption)
                    }
                }
            }
        })
    }

    private func reviewAction(_ review:MosaicGapReview)->MosaicReviewNavigationAction {
        MosaicReviewNavigationAction.resolve(selected:reviewSelection==review,original:original,
            playing:playing,scrubbing:scrubbing,requestedInside:review.span.contains(time),
            frameReady:frameValid && answer?.original==true,actualInside:review.span.contains(actualTime),
            previewFailed:previewError)
    }

    private func navigateReview(_ review:MosaicGapReview,fromStart:Bool=false){
        let oldRequest=frameRequest
        reviewSelection=review
        playing=false;scrubbing=false;original=true;correcting=nil
        let gap=review.span
        time=min(draft.clip.end-0.002,max(draft.clip.start,fromStart ? gap.start:(gap.start+gap.end)/2))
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
        return Button{
            // 실제 클릭 시에도 다시 확인하여 이전 프레임/다른 구간 승인을 차단합니다.
            switch reviewAction(review){
            case .navigate:navigateReview(review)
            case .waiting:break
            case .approve:gapToClear=review
            }
        }label:{
            Label(title.localized,systemImage:symbol).frame(minHeight:44)
        }.disabled(action == .waiting)
    }

    private func showReviewNeeded(){
        error=AppString.mosaicAnalysisNeedsReview.localized
        if !cachedGaps.isEmpty {
            reviewSelection=nil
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
        modify{$0.set.tracks.removeAll{$0.id==id};$0.dirty.remove(id);$0.owners.removeValue(forKey:id)}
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
        // 기존 분석에서 실패한 부분만 다시 시도합니다. 수동→자동 모드 교체는 기존 확인을 유지합니다.
        if state.dirty.isEmpty,!cachedGaps.isEmpty,
           !autoMode || (state.set.automatic && state.set.tracks.allSatisfy{$0.automatic}) {
            retryGaps(cachedGaps);return
        }
        switch confirmation {
        case .apply:applyChanges()
        case .manual:analyze(automatic:false)
        case .automatic:
            if state.set.tracks.contains(where:{!$0.automatic}) {confirmAuto=true}
            else {analyze(automatic:true)}
        case .review:showReviewNeeded()
        }
    }

    // 확인 버튼과 성공한 분석은 같은 저장/Undo/리비전 검증 경로를 사용합니다.
    private func applyChanges(){
        guard !busy,canApply else{return}
        playing=false
        if state==initialState{onCancel();return}
        let clear=state.set.tracks.isEmpty && state.set.automaticGaps.isEmpty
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
            let detail:@Sendable (FaceMosaicAnalysisProgress) async -> Void={status in
                let fraction=(Double(segmentIndex)+status.fraction)/Double(segments.count)
                await MainActor.run{if generation==token {
                    progress = .init(phase:.retrying,fraction:fraction,elapsed:status.elapsed,remaining:status.remaining)
                }}
            }
            // 실제 자동 검출 미확인만 다시 전체 얼굴을 감지합니다. 수동 영역은 별도로 추적합니다.
            let autoOnly=MosaicTrackSet(tracks:set.tracks.filter{$0.automatic},appearance:set.appearance,
                                        automaticGaps:set.automaticGaps,automatic:set.automatic,reviewedGaps:set.reviewedGaps)
            for gap in autoOnly.unreviewedGaps where sourceRequested.contains(where:{$0.intersects(gap)}) {
                try Task.checkCancellation()
                var window=clip
                window.start=max(0,gap.start-0.3)
                window.end=min(max(clip.end,clip.sourceDuration),gap.end+0.3)
                guard window.end>window.start else{continue}
                do {
                    let raw=try await AdvancedSubjectAnalyzer.shared.subjects(url:url,clip:window,facesOnly:true,
                        blur:set.appearance.blur,progress:{_ in},detail:detail,retryUnresolved:true,detailed:true)
                    let detected=MosaicTrackSet.fromDetectedFaces(raw,range:window.start...window.end,appearance:set.appearance)
                    _=set.replaceAutomaticGap(gap,with:detected)
                }catch is CancellationError{throw CancellationError()}
                catch{/* 실패 구간은 보존하고 다음 구간을 검사합니다. */}
            }
            for i in set.tracks.indices where !set.tracks[i].automatic {
                let originalTrack=set.tracks[i]
                let localGaps=originalTrack.gaps.map{MosaicTimeSpan(start:$0.lowerBound,end:$0.upperBound)}
                for gap in localGaps where sourceRequested.contains(where:{$0.intersects(gap)}) {
                    try Task.checkCancellation()
                    guard !(set.reviewedGaps?.contains{$0.covers(gap)} ?? false),
                          let window=set.tracks[i].retryWindow(for:gap) else{continue}
                    do {
                        let output=try await ManualMosaicAnalyzer.shared.analyze(url:url,clip:clip,tracks:[window],
                            retryUnresolved:true,dense:window.end-window.start<=2){status in await detail(status)}
                        if let recovered=output.first {set.tracks[i].mergeRetry(recovered,in:gap)}
                    }catch is CancellationError{throw CancellationError()}
                    catch{/* 실제 분석 실패는 미확인 그대로 둡니다. */}
                }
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
        task=Task{@MainActor in
            defer{if generation==token{task=nil;progress=nil}}
            do {
                let next=try await recoverGaps(snapshot,requested:gaps,token:token)
                try Task.checkCancellation()
                guard generation==token,state==snapshot else{return}
                modify(invalidateReviews:false){$0=next};original=false
                if selectedIndex==nil{selected=state.set.tracks.first?.id}
                if MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:!next.set.tracks.isEmpty,dirty:false,gaps:cachedGaps){
                    task=nil;progress=nil;applyChanges()
                } else if cachedGaps.isEmpty {error=AppString.p1NoSubject.localized}
                else{task=nil;progress=nil;showReviewNeeded()}
            }catch is CancellationError{}
            catch{if generation==token{self.error=error.localizedDescription}}
        }
    }

    private func cancelAnalysis(){generation=UUID();task?.cancel();task=nil;progress=nil;reviewScrollRequest=nil}
    private func analyze(automatic:Bool){
        guard !busy,automatic || canAnalyze else{return}
        playing=false;correcting=nil;reviewSelection=nil;reviewScrollRequest=nil;error=nil;progress=nil
        let token=UUID();generation=token
        let snapshot=state,requestedIDs=analysisTargets
        task=Task{@MainActor in
            defer{if generation==token{task=nil;progress=nil}}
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
                if selectedIndex==nil{selected=state.set.tracks.first?.id}
                if MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:!next.set.tracks.isEmpty,dirty:!next.dirty.isEmpty,gaps:gaps){
                    task=nil;progress=nil
                    applyChanges()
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
        let set=draft.sourceSet(state.set,owners:state.owners,segment:segment)
        let pending=state.dirty
        do{
            let source=min(segment.clip.end-0.002,max(segment.clip.start,draft.sourceTime(requested,segment:segment)))
            let frame=try await loader.frame(time:source,set:set,pendingAnchors:pending,original:raw,sourceURL:draft.sourceURL(segment),sourceDomain:segment.clip.start...segment.clip.end,exact:request.exact)
            let image=MosaicDisplayedFrame(image:frame.image,requested:requested,exact:frame.exact,original:frame.original,
                actual:draft.localTime(frame.actual,segment:segment),size:frame.size,transform:frame.transform,coverage:frame.coverage)
            try Task.checkCancellation()
            guard previewGeneration==token,original==raw else{return}
            answer=image;previewError=false
        }catch is CancellationError{}
        catch{if !Task.isCancelled,previewGeneration==token,frameRequest==request{answer=nil;previewError=true}}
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
                    ForEach(Array(frame.coverage.regions.enumerated()),id:\.offset){_,region in
                        if !tracks.contains(where:{$0.id==region.trackID && $0.automatic}),
                           let footprint=region.footprint,
                           let box=MosaicGeometry.display(footprint,size:frame.size,transform:frame.transform,clipped:false) {
                            coverageMarker(box,ellipse:region.appearance.ellipse,size:size)
                        }
                    }
                }
                ForEach(Array(tracks.enumerated().filter{$0.element.active(at:time)}),id:\.element.id){index,track in
                    if showMarkers,let box=(gesture?.id==track.id ? draftBox:nil) ?? shown(track){
                        let region=applied(track)
                        marker(box,active:selected==track.id,index:index+1,size:size,
                               ellipse:region?.appearance.ellipse == true && gesture?.id != track.id,handles:region==nil)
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
    private func coverageMarker(_ box:CGRect,ellipse:Bool,size:CGSize)->some View {
        let rect=CGRect(x:box.minX*size.width,y:(1-box.maxY)*size.height,width:box.width*size.width,height:box.height*size.height)
        return Path{path in
            if ellipse {path.addEllipse(in:rect)}
            else {path.addRect(rect)}
        }.stroke(Color.orange,style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
            .frame(width:size.width,height:size.height)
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
