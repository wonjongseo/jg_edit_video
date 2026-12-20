import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import Vision
import CryptoKit
import ImageIO

// 작은 RGB 패치를 사용하여 추적 신뢰를 확인합니다. 일치가 모호하면 재연결하지 않습니다.
// 얼굴 신원 인식 모델이 아니라 사용자가 지정한 영상 영역의 외형 비교입니다.
struct MosaicPatch: Codable, Equatable, Sendable {
    let values: [UInt8]
    var textured: Bool {
        guard values.count == 108 else { return false }
        var sum: Double = 0
        var squares: Double = 0
        for i in stride(from: 0, to: values.count, by: 3) {
            let red = Double(values[i])
            let green = Double(values[i+1])
            let blue = Double(values[i+2])
            let level = (red + green + blue) / 3.0
            sum += level
            squares += level * level
        }
        let count = Double(values.count / 3)
        let mean = sum / count
        let variance = max(0.0, squares / count - mean * mean)
        return variance.squareRoot() > 9.0
    }
    func distance(to other: Self) -> Double {
        guard values.count == 108, other.values.count == 108 else { return 1 }
        var difference = 0
        for i in values.indices {
            difference += abs(Int(values[i]) - Int(other.values[i]))
        }
        return Double(difference) / 27_540.0
    }
}

// 좌표가 없다는 이유만으로 이탈을 확정하지 않습니다. 연속 관측의 바깥 이동과
// 프레임 경계 접촉에 근거한 짧은 이탈 경로만 허용합니다.
struct MosaicExitMotion: Codable, Equatable, Sendable {
    enum Edge: String, Codable, Sendable { case left, right, bottom, top }
    let edge: Edge
    let box: CGRect
    let time: Double
    let speed: Double
    let clearAfter: Double
    var negatives = 0

    static func infer(previous: CGRect, current: CGRect, previousTime: Double, time: Double) -> Self? {
        let dt=time-previousTime
        guard dt>0.001,dt<=0.2,let a=MosaicGeometry.valid(previous),let b=MosaicGeometry.valid(current) else{return nil}
        let candidates:[(Edge,CGFloat,CGFloat,CGFloat)] = [
            (.left,b.minX,a.maxX-b.maxX,b.maxX),
            (.right,1-b.maxX,b.minX-a.minX,1-b.minX),
            (.bottom,b.minY,a.maxY-b.maxY,b.maxY),
            (.top,1-b.maxY,b.minY-a.minY,1-b.minY)
        ]
        return candidates.compactMap { edge,contact,step,remaining -> Self? in
            guard step>=0.002,contact<=min(0.08,max(0.018,step*2.5)) else{return nil}
            let speed=Double(step)/dt,clear=Double(remaining)/speed
            // 화면에 실제로 닿은 느린 이탈은 조금 더 긴 경계 보호를 허용합니다.
            let touching=contact<=0.015
            guard speed>=(touching ? 0.025:0.045),clear<=(touching ? 0.9:0.60) else{return nil}
            return Self(edge:edge,box:b,time:time,speed:speed,clearAfter:clear)
        }.min{$0.clearAfter<$1.clearAfter}
    }

    // 양자화/부분 가림으로 직전 두 상자가 같은 위치가 되어도, 직전의 검증된
    // 외향 이동은 짧게만 유지합니다. 경계에서 멀어지면 즉시 폐기합니다.
    func supportsLoss(from current: CGRect, at pts: Double) -> Bool {
        guard pts >= time, pts-time <= 0.2, let b=MosaicGeometry.valid(current) else{return false}
        let tolerance:CGFloat=0.01
        switch edge {
        case .left: return b.minX<=box.minX+tolerance && b.maxX<=box.maxX+tolerance
        case .right: return b.maxX>=box.maxX-tolerance && b.minX>=box.minX-tolerance
        case .bottom: return b.minY<=box.minY+tolerance && b.maxY<=box.maxY+tolerance
        case .top: return b.maxY>=box.maxY-tolerance && b.minY>=box.minY-tolerance
        }
    }

    // 부재는 경계 이탈 후 성공한 전역 탐색에서 연속으로 후보가 없을 때만 기록합니다.
    mutating func noMatch(at pts:Double)->MosaicTrackObservation {
        negatives+=1
        let elapsed=max(0,pts-time)
        if negatives>=2,elapsed>=clearAfter+0.05{return .offscreen}
        return transitionRegion(elapsed:elapsed).map{.visible($0)} ?? .uncertain
    }

    func transitionRegion(elapsed:Double)->CGRect? {
        // 이탈 직전 짧은 구간은 마지막 확인 상자에서 가장자리까지 보수적으로 가립니다.
        // 추정 이동은 실제 이동의 70%만 사용하여 남아 있는 대상의 가림을 보존합니다.
        let shift=CGFloat(elapsed*speed*0.7)
        var region=box
        switch edge {
        case .left: region.origin.x=0;region.size.width=max(0.012,box.maxX-shift)
        case .right: region.origin.x=min(0.988,box.minX+shift);region.size.width=1-region.minX
        case .bottom: region.origin.y=0;region.size.height=max(0.012,box.maxY-shift)
        case .top: region.origin.y=min(0.988,box.minY+shift);region.size.height=1-region.minY
        }
        return MosaicGeometry.valid(region)
    }

    // 재등장 첫 관측보다 앞서 경계에 일부가 보였을 가능성은 동일한 짧은 역방향 궤적으로 보수적으로 가립니다.
    static func coveringReentries(_ input:[MosaicTrackSample])->[MosaicTrackSample] {
        guard input.count>=3 else{return input}
        var result=input
        for i in 1..<(input.count-1) {
            guard input[i-1].observation == .offscreen,
                  case .visible(let first)=input[i].observation,
                  case .visible(let second)=input[i+1].observation,
                  let arrival=infer(previous:second,current:first,previousTime:0,time:input[i+1].time-input[i].time) else{continue}
            var j=i-1
            while input[j].observation == .offscreen,
                  input[i].time-input[j].time<=arrival.clearAfter+0.05,
                  input[j+1].time-input[j].time<=0.2 {
                if let box=arrival.transitionRegion(elapsed:input[i].time-input[j].time){
                    result[j].box=box;result[j].offscreen=nil;result[j].estimated=true
                }
                if j==0{break}
                j-=1
            }
        }
        return result
    }

    var valid:Bool{
        MosaicGeometry.valid(box) != nil && time.isFinite && speed.isFinite && speed>=0.025 &&
        clearAfter.isFinite && clearAfter>=0 && clearAfter<=0.9 && negatives>=0
    }
}

enum MosaicPatchMatch: Equatable {
    case match(CGRect) // 화면 밖 일부를 포함할 수 있는 원래 후보 크기
    case none
    case ambiguous
}

struct MosaicPatchFrame {
    let width: Int
    let height: Int
    let bytes: [UInt8]
    init?(_ image: CGImage) {
        let scale = min(1, 192.0/Double(max(image.width,image.height)))
        let w = max(1,Int(Double(image.width)*scale)), h = max(1,Int(Double(image.height)*scale))
        var data = [UInt8](repeating:0,count:w*h*4)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        guard ok else { return nil }
        width=w; height=h; bytes=data
    }
    func descriptor(_ box: CGRect) -> MosaicPatch? {
        guard let b = MosaicGeometry.valid(box), b.width*CGFloat(width)>=4, b.height*CGFloat(height)>=4 else { return nil }
        var result:[UInt8]=[]
        result.reserveCapacity(108)
        for y in 0..<6 { for x in 0..<6 {
            let px = max(0,min(width-1,Int((b.minX+(CGFloat(x)+0.5)/6*b.width)*CGFloat(width))))
            let py = max(0,min(height-1,Int((1-b.maxY+(CGFloat(y)+0.5)/6*b.height)*CGFloat(height))))
            let i=(py*width+px)*4
            result.append(bytes[i]);result.append(bytes[i+1]);result.append(bytes[i+2])
        } }
        return MosaicPatch(values:result)
    }

    // 잘려 보이는 재등장도 찾기 위해 원래 템플릿 중 화면에 보이는 격자만 비교합니다.
    // 유사 후보가 여러 개이거나 외형이 약하면 "없음"이 아니라 "미확인"입니다.
    // 전체 격자의 textured 조건은 reacquire가 먼저 검사합니다.
    func score(_ template:MosaicPatch,box:CGRect,threshold:Double)->Double? {
        guard template.values.count==108,box.width*CGFloat(width)>=4,box.height*CGFloat(height)>=4 else{return nil}
        // 36회마다 반복하던 좌표 변환을 축별 6회로 줄입니다. 동일 격자/RGB/후보 임계값 유지.
        return withUnsafeTemporaryAllocation(of:Int.self,capacity:12){ grid -> Double? in
            var columns=0,rows=0
            for x in 0..<6 {
                let nx=box.minX+(CGFloat(x)+0.5)/6*box.width
                if nx>=0,nx<1{grid[x]=min(width-1,Int(nx*CGFloat(width)))*4;columns+=1}
                else{grid[x] = -1}
            }
            for y in 0..<6 {
                let ny=box.maxY-(CGFloat(y)+0.5)/6*box.height
                if ny>0,ny<=1{grid[6+y]=min(height-1,Int((1-ny)*CGFloat(height)))*width*4;rows+=1}
                else{grid[6+y] = -1}
            }
            let count=columns*rows
            guard count>=12 else{return nil}
            let n=Double(count),penalty=(36-n)/36*0.018
            // 보이는 샘플 수를 먼저 알기 때문에 탈락이 수학적으로 확정된 후보만 즉시 중단.
            let limit=Int(ceil((threshold-penalty)*n*765))
            var difference=0,sum=0,squares=0
            for y in 0..<6 where grid[6+y]>=0 {
                let row=grid[6+y]
                for x in 0..<6 where grid[x]>=0{
                    let j=row+grid[x],k=(y*6+x)*3
                    let r=Int(template.values[k]),g=Int(template.values[k+1]),b=Int(template.values[k+2])
                    difference+=abs(Int(bytes[j])-r)+abs(Int(bytes[j+1])-g)+abs(Int(bytes[j+2])-b)
                    if difference>limit{return nil}
                    // 전체 격자는 reacquire의 textured 검사에서 이미 81 초과를 확인했습니다.
                    if count<36{let value=r+g+b;sum+=value;squares+=value*value}
                }
            }
            if count<36,squares*count-sum*sum<441*count*count{return nil}
            return Double(difference)/(n*765)+penalty
        }
    }

    func reacquire(template: MosaicPatch, last: CGRect, referenceSize: CGSize, global: Bool, excluding: [CGRect]) -> MosaicPatchMatch {
        guard template.textured,referenceSize.width*CGFloat(width)>=4,referenceSize.height*CGFloat(height)>=4 else { return .ambiguous }
        var conflictingCandidate=false
        var best:[(box:CGRect,score:Double,stepX:CGFloat,stepY:CGFloat)]=[]
        func evaluate(_ box:CGRect,_ sx:CGFloat,_ sy:CGFloat,_ threshold:Double=0.22) {
            guard let value=score(template,box:box,threshold:threshold),value<threshold,let visible=MosaicGeometry.valid(box) else{return}
            if excluding.contains(where:{MosaicGeometry.overlap($0,visible)>0.45}){
                if value<0.17{conflictingCandidate=true}
                return
            }
            best.append((box,value,sx,sy))
        }
        func axis(_ a:CGFloat,_ b:CGFloat,_ step:CGFloat)->[CGFloat] {
            guard a<=b else{return []}
            var result=Array(stride(from:a,through:b+0.000001,by:step))
            if let last=result.last,b-last>0.000001{result.append(b)}
            return result
        }
        for scale in [CGFloat(0.8),1,1.25] {
            let w=min(0.95,max(0.025,referenceSize.width*scale)), h=min(0.95,max(0.025,referenceSize.height*scale))
            let stepX=max(0.02,w*0.14),stepY=max(0.02,h*0.14)
            let x0=global ? -w*0.15:max(-w*0.15,last.midX-max(w*1.8,0.13))
            let x1=global ? 1+w*0.15:min(1+w*0.15,last.midX+max(w*1.8,0.13))
            let y0=global ? -h*0.15:max(-h*0.15,last.midY-max(h*1.8,0.13))
            let y1=global ? 1+h*0.15:min(1+h*0.15,last.midY+max(h*1.8,0.13))
            for x in axis(x0,x1,stepX) {for y in axis(y0,y1,stepY) {
                evaluate(CGRect(x:x-w/2,y:y-h/2,width:w,height:h),stepX,stepY)
            }}
            evaluate(CGRect(x:last.midX-w/2,y:last.midY-h/2,width:w,height:h),stepX,stepY)
        }
        evaluate(last,0.025,0.025)
        // 격자 사이 위치를 놓치지 않도록 서로 다른 유력 위치만 두 단계 세밀 탐색합니다.
        for division in [CGFloat(2),4] {
            var distinct:[(box:CGRect,score:Double,stepX:CGFloat,stepY:CGFloat)]=[]
            for item in best.sorted(by:{$0.score<$1.score}) {
                if !distinct.contains(where:{MosaicGeometry.overlap($0.box,item.box)>0.5}){distinct.append(item)}
                if distinct.count>=6{break}
            }
            for item in distinct { for dx in [-item.stepX/division,0,item.stepX/division] {
                for dy in [-item.stepY/division,0,item.stepY/division] {
                    evaluate(item.box.offsetBy(dx:dx,dy:dy),item.stepX,item.stepY)
                }
            }}
        }
        best.sort{$0.score<$1.score}
        guard let first=best.first else{return conflictingCandidate ? .ambiguous:.none}
        guard first.score<0.115 else{return first.score<0.17 || conflictingCandidate ? .ambiguous:.none}
        let other=best.first{MosaicGeometry.overlap(first.box,$0.box)<0.25}
        guard other.map({$0.score-first.score>0.035}) ?? true else{return .ambiguous}
        return .match(first.box)
    }
}

private struct MosaicTrackerState: Codable, Equatable, Sendable {
    let id: UUID
    var last: CGRect?
    var template: MosaicPatch?
    var recentTemplate: MosaicPatch?
    var anchorIndex = 0
    var lastSeen: Double?
    var lastSearch = -1_000_000.0
    var previous: CGRect?
    var previousSeen: Double?
    var referenceSize: CGSize?
    var lastSampleVisible = false
    var exit: MosaicExitMotion?
    var edgeEvidence: MosaicExitMotion?
    var scene: MosaicPatch?
    var lastFrame: Double?

    mutating func invalidateMotion(){
        previous=nil;previousSeen=nil;lastSampleVisible=false;exit=nil;edgeEvidence=nil
    }
}

private struct ManualMosaicChunk: Codable, Equatable, Sendable {
    let start: Double
    let end: Double
    let states: [MosaicTrackerState]
    let samples: [[MosaicTrackSample]]

    func valid(range: Range<Double>, tracks: [MosaicTrack]) -> Bool {
        guard start==range.lowerBound,end==range.upperBound,states.map(\.id)==tracks.map(\.id),
              samples.count==tracks.count else { return false }
        for i in tracks.indices {
            let state=states[i]
            guard state.anchorIndex>=0,state.anchorIndex<=tracks[i].anchors.count,
                  state.lastSearch.isFinite, state.lastSeen?.isFinite != false,
                  state.template.map({$0.values.count==108}) ?? true,
                  state.recentTemplate.map({$0.values.count==108}) ?? true,
                  state.last.map({MosaicGeometry.valid($0) != nil}) ?? true,
                  state.previousSeen?.isFinite != false,
                  state.previous.map({MosaicGeometry.valid($0) != nil}) ?? true,
                  state.referenceSize.map({$0.width>0 && $0.height>0 && $0.width<=1 && $0.height<=1}) ?? true,
                  state.exit?.valid != false,
                  state.edgeEvidence?.valid != false,
                  state.scene.map({$0.values.count==108}) ?? true,
                  state.lastFrame?.isFinite != false,
                  samples[i].count<=650 else { return false }
            var previous = -Double.infinity
            for sample in samples[i] {
                guard sample.time.isFinite,sample.time>=start,sample.time<=end,sample.time>previous,
                      sample.box.map({MosaicGeometry.valid($0) != nil}) ?? true,
                      !(sample.offscreen == true && sample.box != nil) else {return false}
                previous=sample.time
            }
        }
        return true
    }
}

private enum ManualMosaicSequentialDecoder {
    static func read(url:URL,range:Range<Double>,final:Bool,tracks:[MosaicTrack],prior:[MosaicTrackerState],
                     pixelFormat:OSType,job:MosaicChunkJob<ManualMosaicChunk>,context:CIContext,cpuVision:Bool,dense:Bool=false) async throws -> ManualMosaicChunk {
        let asset=AVURLAsset(url:url)
        guard let video=try await asset.loadTracks(withMediaType:.video).first else {throw AdvancedMediaError.unavailable}
        let size=try await video.load(.naturalSize), transform=try await video.load(.preferredTransform)
        guard let orientation=FaceMosaicSampling.orientation(transform) else {throw AdvancedMediaError.unavailable}
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:video,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:pixelFormat])
        output.alwaysCopiesSampleData=false
        guard reader.canAdd(output) else {throw AdvancedMediaError.unavailable}
        reader.add(output)
        reader.timeRange=CMTimeRange(start:CMTime(seconds:range.lowerBound,preferredTimescale:60000),
                                     end:CMTime(seconds:range.upperBound,preferredTimescale:60000))
        try job.install(reader)
        defer{if reader.status == .reading {reader.cancelReading()}}
        job.noteStage("reader.start")
        guard reader.startReading() else {throw reader.error ?? AdvancedMediaError.unavailable}
        var states=prior
        var samples=tracks.map{_ in [MosaicTrackSample]()}
        var requests=[VNTrackObjectRequest?](repeating:nil,count:tracks.count)
        var sequences=tracks.map{_ in VNSequenceRequestHandler()}
        var lastTime = -Double.infinity
        var nextTime=range.lowerBound
        var lastDecodeEnd=range.lowerBound
        var processed=0
        var pending:CMSampleBuffer?
        var pendingPTS = -Double.infinity
        // 실제 디코딩된 짧은 미확인 프레임만 보관해 후속 검출에서 역방향 확인합니다.
        var unresolvedFrames=tracks.map{_ in [(time:Double,patch:MosaicPatchFrame)]()}

        var previousScene=prior.max(by:{($0.lastFrame ?? -.infinity)<($1.lastFrame ?? -.infinity)})?.scene
        let space=CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        func install(_ box:CGRect,_ i:Int,_ frame:CGImage,_ time:Double) -> Bool {
            let req=VNTrackObjectRequest(detectedObjectObservation:VNDetectedObjectObservation(boundingBox:box))
            req.trackingLevel = .accurate
            req.usesCPUOnly = cpuVision
            sequences[i]=VNSequenceRequestHandler()
            do {
                try job.performVision([req],at:time){try sequences[i].perform([req],on:frame)}
                if let observation=req.results?.first as? VNDetectedObjectObservation {
                    req.inputObservation=observation
                }
                requests[i]=req
                return true
            } catch {requests[i]=nil;return false}
        }
        func process(_ buffer:CMSampleBuffer,time:Double) {
            lastTime=time;processed+=1
            guard let pixels=CMSampleBufferGetImageBuffer(buffer) else {
                for i in tracks.indices where tracks[i].active(at:time) {
                    samples[i].append(.init(time:time,box:nil));requests[i]=nil;states[i].invalidateMotion();unresolvedFrames[i].removeAll()
                }
                return
            }
            job.noteStage("frame.render")
            let oriented=CIImage(cvPixelBuffer:pixels).oriented(orientation)
            let scale=min(1,960/max(oriented.extent.width,oriented.extent.height))
            let resized=oriented.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
            guard !resized.extent.isEmpty,let frame=context.createCGImage(resized,from:resized.extent.integral,format:.RGBA8,colorSpace:space),
                  let patch=MosaicPatchFrame(frame) else {
                for i in tracks.indices where tracks[i].active(at:time) { samples[i].append(.init(time:time,box:nil));requests[i]=nil;states[i].invalidateMotion();unresolvedFrames[i].removeAll() }
                return
            }
            let scene=patch.descriptor(MosaicGeometry.unit)
            let cut = scene.flatMap{value in previousScene.map{value.distance(to:$0)>0.26}} ?? false
            let continuousScene=scene != nil && previousScene != nil && !cut
            if cut {
                // 컷에서 이전 Vision 상태를 그대로 연결하지 않습니다. 외형 템플릿은 재탐색용으로 유지.
                requests=tracks.map{_ in nil}
                for i in states.indices{states[i].lastSearch = -1_000_000;states[i].invalidateMotion();unresolvedFrames[i].removeAll()}
            }
            previousScene=scene
            var occupied:[CGRect]=[]
            for i in tracks.indices where tracks[i].active(at:time) {
                let anchors=tracks[i].anchors
                var state=states[i]
                var anchor:MosaicAnchor?
                while state.anchorIndex<anchors.count, anchors[state.anchorIndex].time<=time+0.025 {
                    anchor=anchors[state.anchorIndex];state.anchorIndex+=1
                }
                let continuousTime=state.lastFrame.map{time-$0<=0.2} ?? false
                if let lastFrame=state.lastFrame,time-lastFrame>0.2{
                    state.invalidateMotion();requests[i]=nil;unresolvedFrames[i].removeAll()
                }
                state.scene=scene;state.lastFrame=time
                var found:CGRect?
                var observation:MosaicTrackObservation = .uncertain
                var fullMatch:CGRect?
                var shortMiss=false
                if let anchor,let box=MosaicGeometry.display(anchor.box,size:size,transform:transform) {
                    state.invalidateMotion();state.template=patch.descriptor(box);state.recentTemplate=state.template;state.referenceSize=box.size
                    state.lastSearch=time
                    _=install(box,i,frame,time)
                    found=box
                } else if let request=requests[i],
                          (try? job.performVision([request],at:time){try sequences[i].perform([request],on:frame)}) != nil,
                          let detected=request.results?.first as? VNDetectedObjectObservation,
                          detected.confidence>=0.65,
                          let box=MosaicGeometry.valid(detected.boundingBox),let last=state.last,
                          hypot(box.midX-last.midX,box.midY-last.midY)<max(0.13,max(last.width,last.height)*1.4),
                          let reference=state.template,let descriptor=patch.descriptor(box),
                          (reference.distance(to:descriptor)<0.27 ||
                           (state.recentTemplate.map{$0.distance(to:descriptor)<0.20} ?? false)),
                          !occupied.contains(where:{MosaicGeometry.overlap($0,box)>0.65}) {
                    found=box;request.inputObservation=detected
                    if detected.confidence>=0.75,box.minX>0.015,box.maxX<0.985,box.minY>0.015,box.maxY<0.985,
                       reference.distance(to:descriptor)<0.27 {state.recentTemplate=descriptor}
                } else {
                    requests[i]=nil
                    if state.exit==nil,state.lastSampleVisible,let last=state.last,let previous=state.previous,
                       let lastSeen=state.lastSeen,let previousSeen=state.previousSeen {
                        state.exit=MosaicExitMotion.infer(previous:previous,current:last,previousTime:previousSeen,time:lastSeen)
                            ?? state.edgeEvidence.flatMap{$0.supportsLoss(from:last,at:time) ? $0:nil}
                    }
                    if let template=state.template,let last=state.last,
                       state.exit != nil || time-(state.lastSeen ?? time)<=0.35 || time-state.lastSearch>=0.13 || cut {
                        state.lastSearch=time
                        var global=state.exit != nil || time-(state.lastSeen ?? time)>0.13 || cut
                        let referenceSize=state.referenceSize ?? last.size
                        var match=patch.reacquire(template:template,last:last,referenceSize:referenceSize,global:global,excluding:occupied)
                        // 짧은 가림/자세 변화는 최근 검증된 외형으로만 국소 재탐색합니다.
                        if case .none=match,!global,let recent=state.recentTemplate,recent != template {
                            match=patch.reacquire(template:recent,last:last,referenceSize:referenceSize,global:false,excluding:occupied)
                        }
                        if case .none=match,!global {
                            global=true
                            match=patch.reacquire(template:template,last:last,referenceSize:referenceSize,global:true,excluding:occupied)
                        }
                        switch match{
                        case .match(let candidate):
                            if let box=MosaicGeometry.valid(candidate){
                                _=install(box,i,frame,time)
                                found=box;fullMatch=candidate
                            }else{state.invalidateMotion();unresolvedFrames[i].removeAll()}
                        case .none:
                            shortMiss=continuousScene && continuousTime && state.exit==nil
                            if var exit=state.exit,global{
                                observation=exit.noMatch(at:time);state.exit=exit
                            }
                        case .ambiguous:
                            // 모호한 후보는 미확인입니다. 이전 이탈 근거만 보존하고 음성 횟수는 초기화합니다.
                            state.lastSampleVisible=false;state.previous=nil;state.previousSeen=nil
                            if var exit=state.exit{exit.negatives=0;state.exit=exit}
                        }
                    }
                }
                if let found {
                    // 단순 보간 대신 직전의 실제 프레임을 동일 템플릿으로 역추적합니다.
                    // 원래 확인 영역·장면 연속성·유일 후보가 모두 맞는 경우만 복구합니다.
                    if anchor==nil,!cut,let template=state.template,let last=state.last,
                       let seen=state.lastSeen,time-seen<=0.35,!unresolvedFrames[i].isEmpty {
                        var next=found
                        var recovered:[(Int,CGRect)]=[]
                        for missing in unresolvedFrames[i].reversed() {
                            let excluded=tracks.indices.filter{$0 != i}.compactMap{other in
                                samples[other].last(where:{abs($0.time-missing.time)<0.000001})?.box
                                    .flatMap{MosaicGeometry.display($0,size:size,transform:transform)}
                            }
                            guard case .match(let candidate)=missing.patch.reacquire(template:template,last:next,
                                  referenceSize:state.referenceSize ?? last.size,global:false,excluding:excluded),
                                  let box=MosaicGeometry.valid(candidate),
                                  hypot(box.midX-next.midX,box.midY-next.midY)<max(0.10,max(next.width,next.height)),
                                  hypot(box.midX-last.midX,box.midY-last.midY)<max(0.13,max(last.width,last.height)*1.4),
                                  let raw=MosaicGeometry.raw(box,size:size,transform:transform),
                                  let index=samples[i].lastIndex(where:{abs($0.time-missing.time)<0.000001 && $0.observation == .uncertain})
                            else{break}
                            recovered.append((index,raw));next=box
                        }
                        if recovered.count==unresolvedFrames[i].count {
                            for (index,raw) in recovered {samples[i][index].box=raw}
                        }
                    }
                    unresolvedFrames[i].removeAll()
                    occupied.append(found)
                    if state.lastSampleVisible,state.exit==nil,let lastSeen=state.lastSeen,time-lastSeen<=0.2{
                        if let last=state.last {
                            state.edgeEvidence=MosaicExitMotion.infer(previous:last,current:found,previousTime:lastSeen,time:time)
                                ?? state.edgeEvidence.flatMap{$0.supportsLoss(from:found,at:time) ? $0:nil}
                        }
                        state.previous=state.last;state.previousSeen=lastSeen
                    }else{state.previous=nil;state.previousSeen=nil;state.edgeEvidence=nil}
                    state.exit=nil;state.last=found;state.lastSeen=time;state.lastSampleVisible=true
                    // 부분 상자 크기로 템플릿 전체를 축소하지 않습니다.
                    if let fullMatch {state.referenceSize=fullMatch.size}
                    else if found.minX>0.015,found.maxX<0.985,found.minY>0.015,found.maxY<0.985{
                        state.referenceSize=found.size
                    }
                    observation = .visible(found)
                }else{
                    if observation == .uncertain,!cut,state.exit==nil,let seen=state.lastSeen,time-seen<=0.35 {
                        unresolvedFrames[i].append((time,patch))
                        if unresolvedFrames[i].count>5{unresolvedFrames[i].removeFirst()}
                    }else{unresolvedFrames[i].removeAll()}
                    state.lastSampleVisible=false;state.previous=nil;state.previousSeen=nil;state.edgeEvidence=nil
                }
                states[i]=state
                switch observation {
                case .visible(let box):
                    samples[i].append(.init(time:time,box:MosaicGeometry.raw(box,size:size,transform:transform),estimated:found==nil ? true:nil))
                case .offscreen:
                    samples[i].append(.init(time:time,box:nil,offscreen:true))
                case .uncertain:
                    samples[i].append(.init(time:time,box:nil,recoverable:shortMiss ? true:nil))
                }
            }
            job.heartbeat(time)
        }
        while true {
            try job.check()
            let more:Bool=autoreleasepool {
                job.noteStage("reader.next")
                guard let buffer=output.copyNextSampleBuffer() else {return false}
                let pts=CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                guard pts.isFinite,pts>=range.lowerBound-0.000001,pts<range.upperBound else{return true}
                job.heartbeat(pts)
                let duration=CMSampleBufferGetDuration(buffer).seconds
                lastDecodeEnd=max(lastDecodeEnd,pts+(duration.isFinite && duration>0 ? min(duration,0.2):0))
                let time=max(pts,range.lowerBound)
                guard time>lastTime+0.000001 else{return true}
                // 지정한 앵커는 목표 샘플보다 우선하여 실제 PTS에서 평가합니다.
                let due=tracks.indices.contains { i in
                    let n=states[i].anchorIndex
                    return tracks[i].anchors.indices.contains(n) && tracks[i].active(at:time) && tracks[i].anchors[n].time<=time+0.025
                }
                guard dense || time>=nextTime-0.000001 || due else {
                    if time>pendingPTS{pending=buffer;pendingPTS=time}
                    return true
                }
                pending=nil;pendingPTS = -Double.infinity
                nextTime=range.lowerBound+(floor((time-range.lowerBound)/FaceMosaicSampling.sampleInterval)+1)*FaceMosaicSampling.sampleInterval
                process(buffer,time:time)
                return true
            }
            if !more{break}
        }
        try job.check()
        guard reader.status == .completed,processed>0 else{throw reader.error ?? AdvancedMediaError.unavailable}
        if let pending,pendingPTS>lastTime+0.000001 {autoreleasepool{process(pending,time:pendingPTS)}}
        // 마지막 프레임 연장만 허용하고 그 외 미분석 시간은 nil로 보호합니다.
        for i in tracks.indices where tracks[i].end <= range.upperBound && tracks[i].end >= range.lowerBound {
            let end=tracks[i].end
            if let last=samples[i].last,last.time<end {
                let valid=lastDecodeEnd>=end-0.005 && end-last.time<=0.12
                samples[i].append(.init(time:end,box:valid ? last.box:nil,offscreen:valid ? last.offscreen:nil,estimated:valid ? last.estimated:nil))
            }
        }
        return ManualMosaicChunk(start:range.lowerBound,end:range.upperBound,states:states,samples:samples)
    }
}

actor ManualMosaicAnalyzer {
    static let shared=ManualMosaicAnalyzer()
    private var working=false
    private var active:MosaicChunkJob<ManualMosaicChunk>?
    private let context=CIContext(options:[.cacheIntermediates:false])

    func analyze(url:URL,clip:EditClip,tracks:[MosaicTrack],retryUnresolved:Bool=false,dense:Bool=false,
                 detail:@Sendable (FaceMosaicAnalysisProgress) async -> Void) async throws -> [MosaicTrack] {
        guard !working,active == nil || active?.snapshot().0 != nil,
              !tracks.isEmpty,tracks.count<=8,tracks.allSatisfy({ t in
                  t.start.isFinite && t.end.isFinite && t.start>=clip.start && t.end<=clip.end && t.start<t.end &&
                  !t.anchors.isEmpty && t.anchors.allSatisfy{$0.time.isFinite && t.active(at:$0.time) && MosaicGeometry.valid($0.box) != nil}
              }) else {throw AdvancedMediaError.unavailable}
        working=true;defer{working=false}
        // 스타일은 분석 캐시와 독립. ID/앵커/적용 시간과 원본 서명이 일치할 때만 재개.
        let lower=tracks.map(\.start).min() ?? clip.start,upper=tracks.map(\.end).max() ?? clip.end
        let values=try url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        guard let bytes=values.fileSize,bytes>0 else{throw AdvancedMediaError.unavailable}
        var keyTracks=tracks
        for i in keyTracks.indices {keyTracks[i].appearance=nil;keyTracks[i].samples=[]}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        var hash=SHA256()
        hash.update(data:Data("manual-mosaic-v4|edge-evidence-v1|\(dense)|\(url.standardizedFileURL.path)|\(bytes)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)".utf8))
        hash.update(data:try encoder.encode(keyTracks))
        let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
        hash.update(data:try handle.read(upToCount:65536) ?? Data());try handle.seek(toOffset:UInt64(max(0,bytes-65536)))
        hash.update(data:try handle.read(upToCount:65536) ?? Data())
        let name=hash.finalize().map{String(format:"%02x",$0)}.joined()
        let root=try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("FRAME-ManualMosaic-v4",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let directory=root.appendingPathComponent(name,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        // 동일 캐시는 보존하고 오래된 독립 작업만 제한합니다.
        let others=(try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:[.contentModificationDateKey])) ?? []
        let ordered=others.filter{$0 != directory}.sorted{
            ((try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
            ((try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        var retained=0
        for (i,entry) in ordered.enumerated(){
            let size=((try? FileManager.default.contentsOfDirectory(at:entry,includingPropertiesForKeys:[.fileSizeKey])) ?? [])
                .reduce(0){$0+((try? $1.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)}
            if i>=5 || retained+size>128*1024*1024{try? FileManager.default.removeItem(at:entry)}else{retained+=size}
        }
        var states=tracks.map{MosaicTrackerState(id:$0.id)}
        var result=tracks
        for i in result.indices{result[i].samples=[]}
        let began=ProcessInfo.processInfo.systemUptime
        var index=0,resumed=lower
        var cachedUnresolved=false
        var progress=0.0
        func report(_ phase:FaceMosaicAnalysisProgress.Phase,_ time:Double) async {
            progress=min(0.99,max(progress,(time-lower)/(upper-lower)*0.99))
            let elapsed=ProcessInfo.processInfo.systemUptime-began
            let delta=time-resumed
            await detail(.init(phase:phase,fraction:progress,elapsed:elapsed,
                               remaining:delta>0.25 && elapsed>1 ? max(0,(upper-time)*elapsed/delta):nil))
        }
        func append(_ chunk:ManualMosaicChunk) {
            states=chunk.states
            for i in result.indices {let last=result[i].samples.last?.time ?? -.infinity
                result[i].samples.append(contentsOf:chunk.samples[i].filter{$0.time>last})}
        }
        await report(.resuming,lower)
        while let range=FaceMosaicSampling.range(start:lower,end:upper,index:index) {
            try Task.checkCancellation()
            let file=directory.appendingPathComponent("\(index).json")
            guard let data=try? Data(contentsOf:file),let chunk=try? JSONDecoder().decode(ManualMosaicChunk.self,from:data),
                  chunk.valid(range:range,tracks:tracks) else{break}
            if retryUnresolved {
                let unresolved=tracks.indices.contains{i in
                    let a=max(tracks[i].start,range.lowerBound),b=min(tracks[i].end,range.upperBound)
                    guard b>a else{return false}
                    let observations=chunk.samples[i]
                    guard let first=observations.first,let last=observations.last else{return true}
                    return observations.contains{$0.observation == .uncertain} ||
                        (tracks[i].start>=range.lowerBound && first.time-a>0.025) ||
                        (tracks[i].end<=range.upperBound && b-last.time>0.025) ||
                        zip(observations,observations.dropFirst()).contains{$0.1.time-$0.0.time>0.2} ||
                        (result[i].samples.last.map{first.time-$0.time>0.2} ?? false)
                }
                if unresolved{cachedUnresolved=true;break}
            }
            append(chunk);index+=1;resumed=range.upperBound
        }
        await report(.resuming,resumed)
        let files=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? []
        for file in files where file.pathExtension=="json" {
            if let n=Int(file.deletingPathExtension().lastPathComponent),n>=index{try? FileManager.default.removeItem(at:file)}
        }
        while let range=FaceMosaicSampling.range(start:lower,end:upper,index:index) {
            try Task.checkCancellation()
            var completed:ManualMosaicChunk?,failure:Error=AdvancedMediaError.unavailable
            for attempt in 0..<2 {
                let job=MosaicChunkJob<ManualMosaicChunk>(start:range.lowerBound)
                active=job
                let prior=states
                // 새로운 보정 창은 가속 경로 우선. 동일 캐시를 실제로 재시도할 때만 다른 백엔드 우선.
                let path=cachedUnresolved ? 1-attempt:attempt
                let cpuVision=path>0
                let hardwareContext=self.context
                let final=range.upperBound==upper
                let format=path==0 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:kCVPixelFormatType_32BGRA
                Task.detached(priority:.utility){
                    do{
                        job.noteStage("context")
                        let context=cpuVision ? CIContext(options:[.cacheIntermediates:false,.useSoftwareRenderer:true]):hardwareContext
                        job.finish(.success(try await ManualMosaicSequentialDecoder.read(url:url,range:range,final:final,tracks:tracks,prior:prior,pixelFormat:format,job:job,context:context,cpuVision:cpuVision,dense:dense)))}
                    catch{job.finish(.failure(error))}
                }
                do {
                    while true {
                        try Task.checkCancellation()
                        let (result,heartbeat,position)=job.snapshot()
                        if let result{completed=try result.get();break}
                        if FaceMosaicSampling.isStalled(lastActivity:heartbeat,now:ProcessInfo.processInfo.systemUptime){
                            print("Manual mosaic stalled at \(job.currentStage()) / PTS \(position), attempt \(attempt)") // l10n-ignore: 내부 개발 로그
                            throw AdvancedMediaError.subjectAnalysisStalled
                        }
                        await report(attempt==0 ? .analyzing:.retrying,position)
                        try await Task.sleep(for:.milliseconds(200))
                    }
                }catch is CancellationError{job.cancel();throw CancellationError()}
                catch{
                    failure=error;job.cancel()
                    for _ in 0..<12 where job.snapshot().0==nil{try await Task.sleep(for:.milliseconds(250))}
                    guard job.snapshot().0 != nil else{throw AdvancedMediaError.subjectAnalysisStalled}
                }
                active=nil
                if completed != nil{break}
            }
            guard let completed,completed.valid(range:range,tracks:tracks) else{throw failure}
            try Task.checkCancellation()
            try encoder.encode(completed).write(to:directory.appendingPathComponent("\(index).json"),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            append(completed);index+=1;await report(.analyzing,range.upperBound)
        }
        try Task.checkCancellation()
        let latest=try url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        guard latest.fileSize==values.fileSize,latest.contentModificationDate==values.contentModificationDate,
              result.allSatisfy({$0.samples.contains{$0.box != nil}}) else{throw AdvancedMediaError.noSubject}
        for i in result.indices {
            result[i].samples=MosaicExitMotion.coveringReentries(result[i].samples)
            result[i].recoverShortMisses()
        }
        await report(.finishing,upper)
        return result
    }
}
