import Foundation
import CoreGraphics

// 모든 저장 좌표는 회전 전 원본의 좌하단 정규화 좌표, 시간은 원본 PTS입니다.
struct MosaicAppearance: Codable, Equatable, Sendable {
    var blur = false
    var ellipse = false
    var strength = 0.9
    var padding = 0.35
    // nil preserves the published legacy/automatic privacy margin and circumscribed ellipse.
    // New manual regions are bounded by the user's selection unless padding is explicitly increased.
    var boundedSelection: Bool? = nil
    static let defaults = Self()
    // 기존 저장/레거시의 defaults는 사각형 의미를 유지하고 신규 작업공간만 타원으로 시작합니다.
    static let manualDefaults = Self(ellipse: true, padding: 0, boundedSelection: true)

    func manualSelection() -> Self {
        var result = self
        result.padding = 0; result.boundedSelection = true
        return result
    }

    func automaticSelection() -> Self {
        var result = self
        if boundedSelection == true && padding == 0 { result.padding = Self.defaults.padding }
        result.boundedSelection = nil
        return result
    }

    // 새 자동 감지에도 사용자 지정 여백을 그대로 적용합니다. 기존 저장 여백은 보존합니다.
    func detectedFaceSelection() -> Self {
        var result = self
        result.padding = effectivePadding
        result.boundedSelection = true
        return result
    }

    var effectivePadding: Double {
        min(1, max(boundedSelection == true ? 0 : 0.2, padding.isFinite ? padding : (boundedSelection == true ? 0 : 0.35)))
    }
}

struct MosaicAnchor: Codable, Equatable, Sendable {
    var time: Double
    var box: CGRect
}

enum MosaicTrackObservation: Equatable, Sendable {
    case visible(CGRect)
    case offscreen
    case uncertain
}

struct MosaicTrackSample: Codable, Equatable, Sendable {
    var time: Double
    var box: CGRect?
    // 기존 nil은 미확인 상태입니다. 이탈 근거를 얻은 관측만 명시적으로 화면 밖으로 기록합니다.
    var offscreen: Bool? = nil
    // 실제 디코딩·연속 장면의 단기 추적 실패만 보수적 복구 후보로 기록합니다.
    var recoverable: Bool? = nil
    var estimated: Bool? = nil

    var observation: MosaicTrackObservation {
        if let box, let valid = MosaicGeometry.valid(box), offscreen != true { return .visible(valid) }
        if box == nil && offscreen == true { return .offscreen }
        return .uncertain
    }
}

struct MosaicTrack: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var start: Double
    var end: Double
    var anchors: [MosaicAnchor] = []
    var samples: [MosaicTrackSample] = []
    var appearance: MosaicAppearance?
    var automatic = false

    func active(at time: Double) -> Bool {
        time.isFinite && time >= start - 0.000001 && time <= end + 0.000001
    }

    func observation(at time: Double, conservative: Bool = true) -> MosaicTrackObservation {
        guard active(at: time), let first = samples.first, let last = samples.last,
              time >= first.time - 0.025, time <= last.time + 0.025 else { return .uncertain }
        if time <= first.time { return first.observation }
        if time >= last.time { return last.observation }
        var low = 0, high = samples.count-1
        while low < high {
            let mid = (low+high)/2
            if samples[mid].time < time { low = mid+1 } else { high = mid }
        }
        let b = samples[low], a = samples[max(0,low-1)]
        if abs(b.time-time) < 0.000001 { return b.observation }
        guard b.time-a.time <= 0.2 else { return .uncertain }
        switch (a.observation,b.observation) {
        case (.offscreen,.offscreen): return .offscreen
        // 실제 이탈/재등장 샘플 사이만 인접 경계 상자를 적용합니다. 긴 공백은 보간하지 않습니다.
        case (.visible(let box),.offscreen),(.offscreen,.visible(let box)):
            return .visible(box)
        case (.visible(let x),.visible(let y)):
            if x == y { return .visible(x) }
            if conservative { return .visible(x.union(y)) }
            let t = CGFloat(min(1,max(0,(time-a.time)/max(0.000001,b.time-a.time))))
            return .visible(CGRect(x: x.minX+(y.minX-x.minX)*t, y: x.minY+(y.minY-x.minY)*t,
                          width: x.width+(y.width-x.width)*t, height: x.height+(y.height-x.height)*t))
        default: return .uncertain
        }
    }

    func box(at time: Double, conservative: Bool = true) -> CGRect? {
        if case .visible(let box) = observation(at:time,conservative:conservative) { return box }
        return nil
    }

    func editableBox(at time: Double) -> CGRect? {
        if let exact = anchors.first(where: { abs($0.time-time) < 0.001 }) { return exact.box }
        return box(at: time, conservative: false)
    }

    mutating func place(_ box: CGRect, at time: Double) {
        guard active(at: time), let box = MosaicGeometry.valid(box) else { return }
        anchors.removeAll { abs($0.time-time) < 0.001 }
        anchors.append(MosaicAnchor(time: time, box: box))
        anchors.sort { $0.time < $1.time }
        automatic = false
    }

    // 앞뒤 실제 동일 대상 영역이 충분히 일치하는 짧은 실패만 가림 범위를 추정합니다.
    // 디코딩 오류·장면 전환·모호한 후보·이탈은 복구 대상으로 만들지 않습니다.
    mutating func recoverShortMisses() {
        guard samples.count>=3 else{return}
        var i=1
        while i<samples.count-1 {
            guard samples[i].observation == .uncertain,samples[i].recoverable==true else{i+=1;continue}
            let start=i
            while i<samples.count,samples[i].observation == .uncertain,samples[i].recoverable==true {i+=1}
            guard i<samples.count,samples[start-1].estimated != true,samples[i].estimated != true,
                  case .visible(let a)=samples[start-1].observation,case .visible(let b)=samples[i].observation,
                  samples[i].time-samples[start-1].time<=0.201,
                  let envelope=MosaicGeometry.recoveryEnvelope(a,b) else{continue}
            for n in start..<i {
                samples[n].box=envelope;samples[n].estimated=true;samples[n].recoverable=nil
            }
        }
    }

    // 미확인 구간 직전 실제 관측으로 시드하고 그 구간까지만 재추적합니다.
    func retryWindow(for gap:MosaicTimeSpan)->MosaicTrack? {
        let lower=max(start,gap.start),upper=min(end,gap.end)
        guard lower<=upper,upper>start else{return nil}
        let before=samples.last{ $0.time<=lower && $0.time>=start && $0.estimated != true && $0.box != nil }
        let seed=before.flatMap{ sample in sample.box.map{MosaicAnchor(time:sample.time,box:$0)} }
            ?? anchors.last(where:{$0.time<=lower})
        guard let seed,seed.time<=lower,seed.time<upper else{return nil}
        var retry=self
        retry.start=seed.time
        // 다음 실제 확인 좌표까지 포함하여 재등장 근거 및 끝 경계가 연결되도록 합니다.
        let after=samples.first{$0.time>=upper && $0.time<=end && $0.estimated != true && $0.box != nil}
        retry.end=min(end,max(upper,(after?.time ?? upper)+0.001))
        retry.anchors=[seed]+anchors.filter{$0.time>seed.time && $0.time<=retry.end}
        if let after,let box=after.box,!retry.anchors.contains(where:{abs($0.time-after.time)<0.001}) {
            retry.anchors.append(.init(time:after.time,box:box));retry.anchors.sort{$0.time<$1.time}
        }
        retry.samples=[]
        return retry.end>retry.start ? retry:nil
    }

    // 기존 확인 관측과 구간 밖은 그대로 보존하고 실제 재검출 결과만 추가합니다.
    mutating func mergeRetry(_ retry:MosaicTrack,in gap:MosaicTimeSpan) {
        guard id==retry.id else{return}
        let new=retry.samples.filter{gap.contains($0.time) && $0.observation != .uncertain}
        guard !new.isEmpty else{return}
        // 정렬 병합: 동일 PTS의 실제 확인 관측은 우선, 미확인/추정만 실제 새 관측으로 대체.
        var merged:[MosaicTrackSample]=[],i=0,j=0
        while i<samples.count || j<new.count {
            if i==samples.count {merged.append(new[j]);j+=1;continue}
            if j==new.count {merged.append(samples[i]);i+=1;continue}
            let a=samples[i],b=new[j]
            if abs(a.time-b.time)<0.000001 {
                merged.append(a.observation == .uncertain || (a.estimated==true && b.estimated != true) ? b:a)
                i+=1;j+=1
            }else if a.time<b.time {merged.append(a);i+=1}
            else{merged.append(b);j+=1}
        }
        samples=merged
        recoverShortMisses()
    }

    // 사용자가 원본에서 부재를 확인한 관측만 변경합니다. 누락 PTS나 분석 범위를 늘리지 않습니다.
    mutating func markReviewedOffscreen(in range:ClosedRange<Double>)->Bool {
        var changed=false
        for i in samples.indices where range.contains(samples[i].time) &&
            samples[i].box==nil && samples[i].observation == .uncertain {
            samples[i].offscreen=true
            changed=true
        }
        return changed
    }

    var gaps: [ClosedRange<Double>] {
        guard start.isFinite,end.isFinite,end >= start else { return [] }
        if samples.isEmpty { return [start...end] }
        var result: [ClosedRange<Double>] = []
        func append(_ a: Double, _ b: Double) {
            let l = max(start,a), r = min(end,b)
            guard l <= r else { return }
            if let last = result.last, l <= last.upperBound+0.001 {
                result[result.count-1] = last.lowerBound...max(last.upperBound,r)
            } else { result.append(l...r) }
        }
        func confirmed(_ sample:MosaicTrackSample)->Bool {
            sample.observation != .uncertain
        }
        if let first = samples.first, !confirmed(first) || start < first.time-0.025 { append(start,first.time) }
        for (a,b) in zip(samples,samples.dropFirst()) where !confirmed(a) || !confirmed(b) || b.time-a.time > 0.2 {
            append(a.time,b.time)
        }
        if let last = samples.last {
            if !confirmed(last) || end > last.time+0.025 { append(last.time,end) }
        }
        return result
    }
}

struct MosaicRenderRegion {
    let box: CGRect
    let appearance: MosaicAppearance
    var trackID: UUID? = nil

    var paddedBox: CGRect? {
        guard let box = MosaicGeometry.valid(box) else { return nil }
        let padding = CGFloat(appearance.effectivePadding)
        return box.insetBy(dx: -box.width * padding, dy: -box.height * padding)
    }

    // Both renderer and preview boundary use this exact extent, before clipping at the image.
    var footprint: CGRect? {
        guard let padded = paddedBox else { return nil }
        if appearance.ellipse && appearance.boundedSelection != true {
            return padded.insetBy(dx: -padded.width * 0.22, dy: -padded.height * 0.22)
        }
        return padded
    }
}

struct MosaicCoverage {
    let regions: [MosaicRenderRegion]
    let uncertain: Bool

    // 실제 렌더된 추적 영역만 집계하고 프레임 추가 가림과 화면 밖 대상은 제외합니다.
    func trackedRegions(in tracks: [MosaicTrack]) -> [MosaicRenderRegion] {
        let ids = Set(tracks.map(\.id))
        return regions.filter { region in region.trackID.map { ids.contains($0) } ?? false }
    }
}

// 구간 탐색과 실제 승인을 구분합니다. 선택한 구간의 정확한 원본 프레임이
// 준비되기 전에는 어떤 승인 동작도 실행할 수 없습니다.
enum MosaicReviewNavigationAction: Equatable {
    case navigate, waiting, approve

    static func resolve(selected:Bool,original:Bool,playing:Bool,scrubbing:Bool,
                        requestedInside:Bool,frameReady:Bool,actualInside:Bool,
                        previewFailed:Bool)->Self {
        guard selected,original,!playing,!scrubbing,requestedInside else{return .navigate}
        if previewFailed{return .navigate}
        if frameReady{return actualInside ? .approve:.navigate}
        return .waiting
    }
}

// 미확인 구간을 새 프로젝트 편집으로 확정하지 않습니다. 기존 저장 데이터는 별도 보호 경로 유지.
enum MosaicWorkspaceApplyPolicy {
    enum Confirmation: Equatable { case apply, manual, automatic, review }
    static func confirmation(autoMode:Bool,automaticResult:Bool,hasManualWork:Bool,canAnalyze:Bool,
                             hasChanges:Bool,dirty:Bool,gaps:[MosaicTimeSpan])->Confirmation {
        if autoMode && (!automaticResult || (!gaps.isEmpty && !hasManualWork)) { return .automatic }
        if hasManualWork && canAnalyze { return .manual }
        if canApply(hasChanges:hasChanges,dirty:dirty,gaps:gaps) { return .apply }
        return .review
    }

    static func canApply(hasChanges:Bool,dirty:Bool,gaps:[MosaicTimeSpan])->Bool {
        !dirty && (!hasChanges || gaps.isEmpty)
    }
    static func canAutoApply(hasTargets:Bool,dirty:Bool,gaps:[MosaicTimeSpan])->Bool {
        hasTargets && !dirty && gaps.isEmpty
    }
}

// 실제 원본 PTS와 다음 프레임 PTS 사이의 반열린 범위입니다.
// 자동 추적 관측/위험 승인과 분리하여 사용자가 지정한 영역만 해당 프레임에 추가합니다.
struct MosaicRepairRegion: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var box: CGRect
}

struct MosaicFrameRepair: Codable, Equatable, Sendable {
    var start: Double
    var end: Double
    var regions: [MosaicRepairRegion]
    var appearance:MosaicAppearance? = nil
    // 대상의 범위/영역 변경 뒤에는 가림은 유지하되 미확인 해제만 다시 확인받습니다.
    var confirmed:Bool? = nil
    // 병합 클립 초안에서만 원본 시간의 부동소수점 왕복 오차를 막기 위한 메타데이터.
    // 개별 원본에 저장할 때 제거합니다.
    var sourceClipID:UUID? = nil
    var sourceSpan:MosaicTimeSpan? = nil
    var valid: Bool {
        start.isFinite && end.isFinite && end>start &&
        Set(regions.map(\.id)).count==regions.count &&
        regions.allSatisfy{MosaicGeometry.valid($0.box) != nil}
    }
    func contains(_ time:Double)->Bool {time>=start && time<end}
    func mapped(_ map:(Double)->Double)->Self {
        .init(start:map(start),end:map(end),regions:regions,appearance:appearance,confirmed:confirmed,sourceClipID:sourceClipID,sourceSpan:sourceSpan)
    }
    func clipped(to range:ClosedRange<Double>)->Self? {
        guard start<range.upperBound else{return nil}
        let result=Self(start:max(start,range.lowerBound),end:min(end,range.upperBound.nextUp),regions:regions,appearance:appearance,confirmed:confirmed)
        return result.valid ? result:nil
    }
    // 동일 ID의 영역만 보간합니다. 대상 추가·삭제/순서 변화는 자동 대응하지 않습니다.
    static func interpolate(_ a:Self,_ b:Self,at time:Double,end:Double)->Self? {
        guard a.valid,b.valid,b.start>a.start,time>=a.start,time<=b.start,
              !a.regions.isEmpty,a.regions.map(\.id)==b.regions.map(\.id) else{return nil}
        let t=CGFloat((time-a.start)/(b.start-a.start))
        let regions=zip(a.regions,b.regions).map { pair -> MosaicRepairRegion in
            let (x,y)=pair
            return .init(id:x.id,box:CGRect(x:x.box.minX+(y.box.minX-x.box.minX)*t,
                y:x.box.minY+(y.box.minY-x.box.minY)*t,
                width:x.box.width+(y.box.width-x.box.width)*t,
                height:x.box.height+(y.box.height-x.box.height)*t))
        }
        let result=Self(start:time,end:end,regions:regions,appearance:b.appearance)
        return result.valid ? result:nil
    }
}

// 겹치는 재분석 컨텍스트는 한 번만 디코딩하되, 실제 교체 대상은 원래 구간 목록 그대로 유지합니다.
struct MosaicRetryBatch {
    var window:MosaicTimeSpan
    var gaps:[MosaicTimeSpan]
    static func make(_ gaps:[MosaicTimeSpan],padding:Double,domain:ClosedRange<Double>)->[Self] {
        var result:[Self]=[]
        for gap in gaps.sorted(by:{$0.start<$1.start}) {
            let a=max(domain.lowerBound,gap.start-padding),b=min(domain.upperBound,gap.end+padding)
            guard a<b else{continue}
            if let last=result.last,a<=last.window.end {
                result[result.count-1].window.end=max(last.window.end,b)
                result[result.count-1].gaps.append(gap)
            }else{result.append(.init(window:.init(start:a,end:b),gaps:[gap]))}
        }
        return result
    }
}

struct MosaicTrackSet: Codable, Equatable, Sendable {
    var tracks: [MosaicTrack] = []
    var appearance = MosaicAppearance.defaults
    // 자동 얼굴 분석의 불확실 구간만 따로 보존합니다. 삭제된 트랙의 상자는 다시 그리지 않습니다.
    var automaticGaps: [MosaicTimeSpan] = []
    var automatic = false
    // 사용자가 원본 전체 구간을 검토하고 현재 확인된 영역만 적용하기로 명시적으로 승인한 범위.
    // 관측 자체는 바꾸지 않으며, 구형 데이터에는 승인값이 없습니다.
    var reviewedGaps: [MosaicTimeSpan]? = nil
    // Optional로 구버전 프로젝트를 그대로 읽습니다. 항상 원본 PTS 순서, 비중첩.
    var frameRepairs: [MosaicFrameRepair]? = nil

    var hasContent:Bool {!tracks.isEmpty || !automaticGaps.isEmpty || !(frameRepairs?.isEmpty ?? true)}
    var hasTargets:Bool {!tracks.isEmpty || (frameRepairs?.contains{!$0.regions.isEmpty} ?? false)}

    func frameRepair(at time:Double)->MosaicFrameRepair? {
        guard let repairs=frameRepairs,!repairs.isEmpty else{return nil}
        var lo=0,hi=repairs.count
        while lo<hi {
            let mid=(lo+hi)/2
            if repairs[mid].start<=time {lo=mid+1}else{hi=mid}
        }
        guard lo>0,repairs[lo-1].valid,repairs[lo-1].contains(time) else{return nil}
        return repairs[lo-1]
    }

    // 유효한 새 프레임만 원자적으로 교체. 앞뒤 수정 및 자동 관측은 보존합니다.
    @discardableResult mutating func replaceFrameRepairs(_ incoming:[MosaicFrameRepair])->Bool {
        let sorted=incoming.sorted{$0.start<$1.start}
        guard !sorted.isEmpty,sorted.allSatisfy(\.valid),
              zip(sorted,sorted.dropFirst()).allSatisfy({$0.0.end<=$0.1.start}) else{return false}
        var retained:[MosaicFrameRepair]=[]
        var i=0
        for old in frameRepairs ?? [] where old.valid {
            while i<sorted.count,sorted[i].end<=old.start{i+=1}
            guard i<sorted.count,sorted[i].start<old.end else{retained.append(old);continue}
            var j=i, cursor=old.start
            while j<sorted.count,sorted[j].start<old.end {
                if cursor<sorted[j].start {
                    retained.append(.init(start:cursor,end:sorted[j].start,regions:old.regions,appearance:old.appearance,confirmed:old.confirmed))
                }
                cursor=max(cursor,sorted[j].end);j+=1
            }
            if cursor<old.end{retained.append(.init(start:cursor,end:old.end,regions:old.regions,appearance:old.appearance,confirmed:old.confirmed))}
        }
        frameRepairs=(retained+sorted).sorted{$0.start<$1.start}
        return true
    }

    mutating func removeFrameRepair(_ repair:MosaicFrameRepair) {
        frameRepairs?.removeAll{$0.start==repair.start && $0.end==repair.end}
        if frameRepairs?.isEmpty==true{frameRepairs=nil}
    }

    mutating func invalidateFrameRepairs(in range:ClosedRange<Double>) {
        guard var frames=frameRepairs else{return}
        for i in frames.indices where frames[i].start<=range.upperBound && frames[i].end>range.lowerBound {
            frames[i].confirmed=false
        }
        frameRepairs=frames
    }

    func previousFrameRepair(before time:Double)->MosaicFrameRepair? {
        guard let repairs=frameRepairs,!repairs.isEmpty else{return nil}
        var lo=0,hi=repairs.count
        while lo<hi {
            let mid=(lo+hi)/2
            if repairs[mid].start<time{lo=mid+1}else{hi=mid}
        }
        guard lo>0 else{return nil}
        return repairs[lo-1]
    }

    // 반열린 프레임 범위를 병합한 뒤 폐구간인 분석 실패 범위에서 정확하게 제외합니다.
    var repairRanges:[MosaicTimeSpan] { mergedRepairRanges(confirmedOnly:false) }
    private func mergedRepairRanges(confirmedOnly:Bool)->[MosaicTimeSpan] {
        var merged:[MosaicTimeSpan]=[]
        for frame in frameRepairs ?? [] where frame.valid && (!confirmedOnly || frame.confirmed != false) {
            if let last=merged.last,frame.start<=last.end {
                merged[merged.count-1].end=max(last.end,frame.end)
            }else{merged.append(.init(start:frame.start,end:frame.end))}
        }
        return merged
    }
    func excludingRepairs(_ gaps:[MosaicTimeSpan])->[MosaicTimeSpan] {
        let ranges=mergedRepairRanges(confirmedOnly:true)
        var result:[MosaicTimeSpan]=[],i=0
        for gap in gaps.sorted(by:{$0.start<$1.start}) {
            var cursor=gap.start
            while i<ranges.count,ranges[i].end<=cursor{i+=1}
            var j=i
            while j<ranges.count,ranges[j].start<=gap.end {
                let repair=ranges[j]
                if cursor<repair.start {
                    result.append(.init(start:cursor,end:min(gap.end,repair.start.nextDown)))
                }
                cursor=max(cursor,repair.end)
                if cursor>gap.end{break}
                j+=1
            }
            if cursor<=gap.end{result.append(.init(start:cursor,end:gap.end))}
        }
        return result
    }

    func coverage(at time: Double, pendingAnchors: Set<UUID> = []) -> MosaicCoverage {
        let active = tracks.filter { $0.active(at: time) }
        var uncertain = automaticGaps.contains { $0.contains(time) }
        var regions: [MosaicRenderRegion] = []
        for track in active {
            // Preview only: a dirty target can be shown at its actual decoded anchor, not at an unrelated
            // requested frame. All other unknown observations retain fail-closed protection.
            let observation: MosaicTrackObservation
            if pendingAnchors.contains(track.id) {
                if let box=track.anchors.first(where:{abs($0.time-time)<0.001})?.box,
                   let valid=MosaicGeometry.valid(box) { observation = .visible(valid) }
                else { observation = .uncertain }
            } else { observation=track.observation(at:time) }
            switch observation {
            case .visible(let box):
                regions.append(MosaicRenderRegion(box:box,appearance:track.appearance ?? appearance,trackID:track.id))
            case .offscreen: break
            case .uncertain: uncertain = true
            }
        }
        if pendingAnchors.isEmpty,let repair=frameRepair(at:time) {
            // 사용자 확인 프레임의 추가 가림은 확정된 자동/수동 영역을 지우지 않습니다.
            regions += repair.regions.map{MosaicRenderRegion(box:$0.box,appearance:repair.appearance ?? appearance.manualSelection(),trackID:$0.id)}
            if repair.confirmed != false{uncertain=false}
        }
        let reviewed=pendingAnchors.isEmpty && (reviewedGaps?.contains{$0.contains(time)} ?? false)
        return MosaicCoverage(regions: regions, uncertain: uncertain && !reviewed)
    }

    var gaps: [MosaicTimeSpan] {
        let sorted = (automaticGaps + tracks.flatMap { $0.gaps.map { MosaicTimeSpan(start:$0.lowerBound,end:$0.upperBound) } })
            .sorted { $0.start < $1.start }
        var merged: [MosaicTimeSpan] = []
        for span in sorted {
            if let last = merged.last, span.start <= last.end+0.001 {
                merged[merged.count-1].end = max(last.end,span.end)
            } else { merged.append(span) }
        }
        return excludingRepairs(merged)
    }

    var unreviewedGaps:[MosaicTimeSpan] {
        gaps.filter{gap in !(reviewedGaps?.contains{$0.covers(gap)} ?? false)}
    }

    // 미확인 관측을 정상/화면 밖으로 조작하지 않습니다. 실제 구간과 일치하는 승인만 기록.
    @discardableResult mutating func approveReview(_ gap:MosaicTimeSpan)->Bool {
        guard unreviewedGaps.contains(where:{$0.covers(gap) && gap.covers($0)}) else{return false}
        reviewedGaps=(reviewedGaps ?? [])+[gap]
        return true
    }

    // 선택한 자동 감지 구간만 대체합니다. 모든 실제 검출이 확인된 경우에 한하며
    // 이미 확인된 다른 원본 위치 및 수동 대상/설정은 그대로 유지합니다.
    @discardableResult mutating func replaceAutomaticGap(_ gap:MosaicTimeSpan,with detected:Self)->Bool {
        guard gap.start.isFinite,gap.end.isFinite,gap.start<=gap.end else{return false}
        let replacement=detected.clipped(to:gap.start...gap.end)
        guard replacement.gaps.isEmpty else{return false}
        let existing=tracks.filter{$0.automatic && $0.start<=gap.end && $0.end>=gap.start}
        guard !existing.isEmpty || automaticGaps.contains(where:{$0.intersects(gap)}) else{return false}
        // 새 분석이 기존의 실제 양성 관측을 놓친 경우는 성공으로 대체하지 않습니다.
        for track in existing {
            for sample in track.samples where gap.contains(sample.time) && track.active(at:sample.time) && sample.estimated != true {
                guard let old=sample.box else{continue}
                guard replacement.coverage(at:sample.time).regions.contains(where:{MosaicGeometry.overlap($0.box,old)>=0.3})
                else{return false}
            }
        }
        var retained:[MosaicTrack]=[]
        for track in tracks {
            guard track.automatic,track.start<=gap.end,track.end>=gap.start else{retained.append(track);continue}
            if track.start<gap.start-0.000001 {
                retained += Self(tracks:[track]).clipped(to:track.start...(gap.start-0.000001)).tracks
            }
            if track.end>gap.end+0.000001 {
                var tail=Self(tracks:[track]).clipped(to:(gap.end+0.000001)...track.end).tracks
                if track.start<gap.start-0.000001 {for i in tail.indices{tail[i].id=UUID()}}
                retained += tail
            }
        }
        for var track in replacement.tracks {
            if let sample=track.samples.first(where:{$0.box != nil && gap.contains($0.time)}),let box=sample.box,
               let previous=existing.filter({$0.active(at:sample.time)}).max(by:{
                   MosaicGeometry.overlap($0.box(at:sample.time) ?? .zero,box)<MosaicGeometry.overlap($1.box(at:sample.time) ?? .zero,box)
               }),let old=previous.box(at:sample.time),MosaicGeometry.overlap(old,box)>=0.3 {
                track.appearance=previous.appearance
            }
            retained.append(track)
        }
        // 선택된 합집합 구간의 자동 미확인만 지웁니다.
        automaticGaps=automaticGaps.flatMap { old -> [MosaicTimeSpan] in
            guard old.intersects(gap) else{return [old]}
            var remaining:[MosaicTimeSpan]=[]
            if old.start<gap.start{remaining.append(.init(start:old.start,end:gap.start.nextDown))}
            if old.end>gap.end{remaining.append(.init(start:gap.end.nextUp,end:old.end))}
            return remaining
        }
        tracks=retained
        return true
    }

    static func forClip(_ clip: EditClip) -> Self {
        guard let analysis = clip.subjectMosaic else { return Self() }
        guard analysis.sourceFile == clip.fileName else {
            // 저장된 추적이 다른 원본의 것이면 새 파일에 자동 재지정하지 않습니다.
            return Self(appearance:MosaicAppearance(blur:analysis.blur,strength:analysis.strength,padding:analysis.padding),
                        automaticGaps:[.init(start:clip.start,end:clip.end)],automatic:true)
        }
        return fromLegacy(analysis,range:clip.start...clip.end)
    }

    // 기존 자동 얼굴 분석의 관측을 고유 트랙으로 변환합니다. 중복/모호한 연결은
    // 추측하지 않고 원래 실패 구간을 유지하며 사용자에게 검토를 요구합니다.
    static func fromLegacy(_ analysis: SubjectMotionAnalysis, range: ClosedRange<Double>, automatic: Bool = true) -> Self {
        if let saved = analysis.mosaicTracks { return saved.clipped(to: range) }
        var result = Self(appearance: MosaicAppearance(blur:analysis.blur, strength:analysis.strength,padding:analysis.padding),
                          automaticGaps: analysis.reviewGaps(in:range).map { MosaicTimeSpan(start:$0.lowerBound,end:$0.upperBound) },
                          automatic: automatic)
        // 한 샘플당 가장 좋은 상호 일치만 연결합니다. 긴 간격/장면 변경은 새 ID입니다.
        var live: [Int] = []
        for sample in analysis.samples where sample.time >= range.lowerBound-0.025 && sample.time <= range.upperBound {
            let boxes = sample.boxes.compactMap(MosaicGeometry.valid)
            if sample.discontinuity == true { live = [] }
            let candidates = live.filter { i in
                guard let last = result.tracks[i].samples.last else { return false }
                return sample.time-last.time <= 0.2
            }
            var used = Set<Int>(), next: [Int] = []
            for (boxIndex,box) in boxes.enumerated() {
                let ranked = candidates.compactMap { i -> (Int,CGFloat)? in
                    guard !used.contains(i), let last = result.tracks[i].samples.last?.box else { return nil }
                    let score = MosaicGeometry.overlap(last,box)
                    return score >= 0.12 ? (i,score) : nil
                }.sorted { $0.1 > $1.1 }
                let match = ranked.first.flatMap { best -> Int? in
                    guard ranked.count == 1 || best.1-ranked[1].1>0.06,
                          let prior=result.tracks[best.0].samples.last?.box else{return nil}
                    let alternative=boxes.enumerated().filter{$0.offset != boxIndex}
                        .map{MosaicGeometry.overlap(prior,$0.element)}.max() ?? 0
                    return best.1-alternative>0.06 ? best.0:nil
                }
                if match==nil,!candidates.isEmpty {
                    let previous=candidates.compactMap { result.tracks[$0].samples.last?.time }.max() ?? sample.time
                    result.automaticGaps.append(MosaicTimeSpan(start:max(range.lowerBound,previous),
                                                              end:min(range.upperBound,sample.time)))
                }
                if let i = match {
                    used.insert(i)
                    result.tracks[i].samples.append(.init(time:sample.time,box:box))
                    result.tracks[i].end = min(range.upperBound,sample.time+0.025)
                    next.append(i)
                } else {
                    let t = max(range.lowerBound,sample.time)
                    result.tracks.append(MosaicTrack(start:t,end:min(range.upperBound,t+0.025),samples:[.init(time:sample.time,box:box)],automatic:true))
                    next.append(result.tracks.count-1)
                }
            }
            live = next
        }
        // 경계 25ms 이내는 원본 분석과 동일하게 허용합니다.
        let sourceGaps=result.automaticGaps.sorted{$0.start<$1.start}
        result.automaticGaps=[]
        for gap in sourceGaps {
            if let last=result.automaticGaps.last,gap.start<=last.end+0.001 {
                result.automaticGaps[result.automaticGaps.count-1].end=max(last.end,gap.end)
            }else{result.automaticGaps.append(gap)}
        }
        return result
    }

    // 새 얼굴 감지는 프레임별 검출 범위를 기준으로 합니다. ID 변경/출입/컷은 검출 실패가 아닙니다.
    // 실제 관측이 없는 구간만 미확인으로 보존하고, 인접 관측 사이에는 보수적으로 보호합니다.
    static func fromDetectedFaces(_ analysis:SubjectMotionAnalysis,range:ClosedRange<Double>,appearance:MosaicAppearance)->Self {
        var result=Self(appearance:appearance,automatic:true)
        var live:[Int]=[]
        var previous:Double?
        var previousConfirmed=false
        func gap(_ a:Double,_ b:Double) {
            let start=max(range.lowerBound,a),end=min(range.upperBound,b)
            if start<=end { result.automaticGaps.append(.init(start:start,end:end)) }
        }
        for sample in analysis.samples where sample.time>=range.lowerBound-0.025 && sample.time<=range.upperBound {
            let t=sample.time
            guard t.isFinite,previous.map({t>$0}) ?? true else {continue}
            let boxes=sample.boxes.compactMap(MosaicGeometry.valid)
            let confirmed=sample.incomplete != true && boxes.count==sample.boxes.count && (!boxes.isEmpty || sample.verifiedEmpty==true)
            let adjacent=previous.map{t-$0<=0.2} ?? false
            let bridge=adjacent && previousConfirmed && confirmed
            if let prior=previous {
                if !bridge {gap(prior,t)}
            }else if !confirmed || t-range.lowerBound>0.025 {gap(range.lowerBound,t)}
            let candidates=bridge && sample.discontinuity != true ? live:[]
            var used=Set<Int>(),next:[Int]=[]
            for (index,box) in boxes.enumerated() {
                let ranked=candidates.compactMap{i -> (Int,CGFloat)? in
                    guard !used.contains(i),let old=result.tracks[i].samples.last?.box else{return nil}
                    let score=MosaicGeometry.overlap(old,box)
                    return score>=0.12 ? (i,score):nil
                }.sorted{$0.1>$1.1}
                let match=ranked.first.flatMap{best -> Int? in
                    guard ranked.count==1 || best.1-ranked[1].1>0.06,
                          let old=result.tracks[best.0].samples.last?.box else{return nil}
                    let alternative=boxes.enumerated().filter{$0.offset != index}.map{MosaicGeometry.overlap(old,$0.element)}.max() ?? 0
                    return best.1-alternative>0.06 ? best.0:nil
                }
                if let i=match {
                    used.insert(i);next.append(i)
                    result.tracks[i].samples.append(.init(time:t,box:box,estimated:sample.estimated));result.tracks[i].end=t
                }else{
                    var observations:[MosaicTrackSample]=[]
                    if bridge,let prior=previous {observations.append(.init(time:prior,box:nil,offscreen:true))}
                    observations.append(.init(time:t,box:box,estimated:sample.estimated))
                    let start=observations[0].time
                    result.tracks.append(.init(start:max(range.lowerBound,previous==nil && t-range.lowerBound<=0.025 ? range.lowerBound:start),
                                               end:max(range.lowerBound,t),samples:observations,automatic:true))
                    next.append(result.tracks.count-1)
                }
            }
            if bridge {
                for i in live where !used.contains(i) {
                    result.tracks[i].samples.append(.init(time:t,box:nil,offscreen:true));result.tracks[i].end=t
                }
            }
            live=next;previous=t;previousConfirmed=confirmed
        }
        if let last=previous {
            if !previousConfirmed || range.upperBound-last>0.025 {gap(last,range.upperBound)}
            else {for i in live {result.tracks[i].end=range.upperBound}}
        }else{gap(range.lowerBound,range.upperBound)}
        // 저장 시에도 정렬/병합된 구간을 보존합니다.
        result.automaticGaps=result.gaps
        return result
    }

    // 트림/분할 이후 저장된 추적 범위와 편집 가능한 원본 구간을 일치시킵니다.
    func clipped(to range: ClosedRange<Double>) -> Self {
        var result = self
        result.tracks = tracks.compactMap { track in
            let start = max(track.start, range.lowerBound), end = min(track.end, range.upperBound)
            guard start <= end else { return nil }
            var next = track
            next.start = start; next.end = end
            next.anchors = track.anchors.filter { $0.time >= start && $0.time <= end }
            if next.anchors.isEmpty, let box = track.editableBox(at: start) {
                next.anchors = [.init(time: start, box: box)]
            }
            // 경계의 보수적 보간을 위해 바로 바깥쪽 관측 하나씩을 유지합니다.
            next.samples = track.samples.filter { $0.time >= start && $0.time <= end }
            if let before = track.samples.last(where: { $0.time < start }) { next.samples.insert(before, at: 0) }
            if let after = track.samples.first(where: { $0.time > end }) { next.samples.append(after) }
            return next
        }
        result.automaticGaps = automaticGaps.compactMap { span in
            let start = max(span.start, range.lowerBound), end = min(span.end, range.upperBound)
            return start <= end ? .init(start: start, end: end) : nil
        }
        result.reviewedGaps=reviewedGaps?.compactMap{ span in
            let start=max(span.start,range.lowerBound),end=min(span.end,range.upperBound)
            return start<=end ? .init(start:start,end:end):nil
        }
        result.frameRepairs=frameRepairs?.compactMap{$0.clipped(to:range)}
        return result
    }

    func analysis(file: String) -> SubjectMotionAnalysis {
        SubjectMotionAnalysis(sourceFile:file,samples:[],strength:appearance.strength,padding:appearance.padding,
                              blur:appearance.blur,mosaicTracks:self)
    }
}

struct MosaicTimeSpan: Codable, Hashable, Sendable {
    var start: Double
    var end: Double
    func contains(_ time: Double) -> Bool { time >= start && time <= end }
    func covers(_ other:Self)->Bool {start<=other.start+0.000001 && end>=other.end-0.000001}
    func intersects(_ other:Self)->Bool {start<=other.end && other.start<=end}
}

enum MosaicGeometry {
    static let unit = CGRect(x:0,y:0,width:1,height:1)
    static func valid(_ value: CGRect) -> CGRect? {
        guard !value.isNull, !value.isInfinite, value.minX.isFinite,value.minY.isFinite,
              value.maxX.isFinite,value.maxY.isFinite else { return nil }
        let normalized = value.size.width >= 0 && value.size.height >= 0 ? value : value.standardized
        let clipped = unit.contains(normalized) ? normalized : normalized.intersection(unit)
        return clipped.width > 0.0001 && clipped.height > 0.0001 ? clipped : nil
    }
    // 동작이 매우 작고 두 실제 상자가 충분히 겹칠 때만 짧은 보호용 가림을 추정합니다.
    static func recoveryEnvelope(_ a:CGRect,_ b:CGRect)->CGRect? {
        guard let a=valid(a),let b=valid(b),overlap(a,b)>=0.5,
              hypot(a.midX-b.midX,a.midY-b.midY)<=min(0.04,max(a.width,a.height)*0.3),
              min(a.width*a.height,b.width*b.height)/max(a.width*a.height,b.width*b.height)>=0.65 else{return nil}
        let bounds=a.union(b)
        return valid(bounds.insetBy(dx:-bounds.width*0.05,dy:-bounds.height*0.05))
    }

    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let area = i.width*i.height
        return area/max(0.000001,a.width*a.height+b.width*b.height-area)
    }
    static func raw(_ display: CGRect, size: CGSize, transform: CGAffineTransform) -> CGRect? {
        let bounds = CGRect(origin:.zero,size:size).applying(transform).standardized
        guard bounds.width>0,bounds.height>0,size.width>0,size.height>0 else { return nil }
        let r = CGRect(x:bounds.minX+display.minX*bounds.width,y:bounds.minY+(1-display.maxY)*bounds.height,
                       width:display.width*bounds.width,height:display.height*bounds.height).applying(transform.inverted()).standardized
        return valid(CGRect(x:r.minX/size.width,y:1-r.maxY/size.height,width:r.width/size.width,height:r.height/size.height))
    }
    static func display(_ raw: CGRect, size: CGSize, transform: CGAffineTransform, clipped: Bool = true) -> CGRect? {
        let bounds = CGRect(origin:.zero,size:size).applying(transform).standardized
        guard bounds.width>0,bounds.height>0,size.width>0,size.height>0 else { return nil }
        let r = CGRect(x:raw.minX*size.width,y:(1-raw.maxY)*size.height,width:raw.width*size.width,height:raw.height*size.height)
            .applying(transform).standardized
        let display = CGRect(x:(r.minX-bounds.minX)/bounds.width,y:1-(r.maxY-bounds.minY)/bounds.height,
                             width:r.width/bounds.width,height:r.height/bounds.height)
        return clipped ? valid(display) : display
    }
}
