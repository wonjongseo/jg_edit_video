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

    func reacquire(template: MosaicPatch, last: CGRect, global: Bool, excluding: [CGRect]) -> CGRect? {
        guard template.textured else { return nil }
        var best: [(CGRect,Double)] = []
        // 국소 탐색 우선, 가려짐이 지속될 때만 제한된 전역 탐색.
        for scale in [CGFloat(0.8),1,1.25] {
            let w=min(0.95,max(0.025,last.width*scale)), h=min(0.95,max(0.025,last.height*scale))
            let stepX=max(0.055,w*0.55), stepY=max(0.055,h*0.55)
            let x0=global ? w/2 : max(w/2,last.midX-max(w*1.8,0.13))
            let x1=global ? 1-w/2 : min(1-w/2,last.midX+max(w*1.8,0.13))
            let y0=global ? h/2 : max(h/2,last.midY-max(h*1.8,0.13))
            let y1=global ? 1-h/2 : min(1-h/2,last.midY+max(h*1.8,0.13))
            guard x1>=x0,y1>=y0 else { continue }
            for x in stride(from:x0,through:x1+0.000001,by:stepX) {
                for y in stride(from:y0,through:y1+0.000001,by:stepY) {
                    let box=CGRect(x:x-w/2,y:y-h/2,width:w,height:h)
                    guard !excluding.contains(where:{MosaicGeometry.overlap($0,box)>0.45}),
                          let patch=descriptor(box) else { continue }
                    let score=template.distance(to:patch)
                    if score<0.17 { best.append((box,score)) }
                }
            }
        }
        // 가까운 원래 위치는 격자에서 누락될 수 있어 별도 평가.
        if let patch=descriptor(last), !excluding.contains(where:{MosaicGeometry.overlap($0,last)>0.45}) {
            best.append((last,template.distance(to:patch)))
        }
        best.sort{$0.1<$1.1}
        guard let first=best.first, first.1<0.115 else { return nil }
        let other=best.first{MosaicGeometry.overlap(first.0,$0.0)<0.25}
        guard other.map({$0.1-first.1>0.035}) ?? true else { return nil }
        return first.0
    }
}

private struct MosaicTrackerState: Codable, Equatable, Sendable {
    let id: UUID
    var last: CGRect?
    var template: MosaicPatch?
    var anchorIndex = 0
    var lastSeen: Double?
    var lastSearch = -1_000_000.0
    var previous: CGRect?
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
                  state.last.map({MosaicGeometry.valid($0) != nil}) ?? true,
                  samples[i].count<=650 else { return false }
            var previous = -Double.infinity
            for sample in samples[i] {
                guard sample.time.isFinite,sample.time>=start,sample.time<=end,sample.time>previous,
                      sample.box.map({MosaicGeometry.valid($0) != nil}) ?? true else {return false}
                previous=sample.time
            }
        }
        return true
    }
}

private enum ManualMosaicSequentialDecoder {
    static func read(url:URL,range:Range<Double>,final:Bool,tracks:[MosaicTrack],prior:[MosaicTrackerState],
                     pixelFormat:OSType,job:MosaicChunkJob<ManualMosaicChunk>,context:CIContext,cpuVision:Bool) async throws -> ManualMosaicChunk {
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
        var previousScene:MosaicPatch?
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
                    samples[i].append(.init(time:time,box:nil));requests[i]=nil
                }
                return
            }
            job.noteStage("frame.render")
            let oriented=CIImage(cvPixelBuffer:pixels).oriented(orientation)
            let scale=min(1,960/max(oriented.extent.width,oriented.extent.height))
            let resized=oriented.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
            guard !resized.extent.isEmpty,let frame=context.createCGImage(resized,from:resized.extent.integral,format:.RGBA8,colorSpace:space),
                  let patch=MosaicPatchFrame(frame) else {
                for i in tracks.indices where tracks[i].active(at:time) { samples[i].append(.init(time:time,box:nil));requests[i]=nil }
                return
            }
            let scene=patch.descriptor(MosaicGeometry.unit)
            if let scene,let previousScene,scene.distance(to:previousScene)>0.26 {
                // 컷에서 이전 Vision 상태를 그대로 연결하지 않습니다. 외형 템플릿은 재탐색용으로 유지.
                requests=tracks.map{_ in nil}
                for i in states.indices{states[i].lastSearch = -1_000_000}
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
                var found:CGRect?
                if let anchor,let box=MosaicGeometry.display(anchor.box,size:size,transform:transform) {
                    state.template=patch.descriptor(box);state.last=box;state.previous=nil
                    state.lastSeen=time;state.lastSearch=time
                    _=install(box,i,frame,time)
                    found=box
                } else if let request=requests[i],
                          (try? job.performVision([request],at:time){try sequences[i].perform([request],on:frame)}) != nil,
                          let observation=request.results?.first as? VNDetectedObjectObservation,
                          observation.confidence>=0.65,
                          let box=MosaicGeometry.valid(observation.boundingBox),let last=state.last,
                          hypot(box.midX-last.midX,box.midY-last.midY)<max(0.13,max(last.width,last.height)*1.4),
                          let reference=state.template,let descriptor=patch.descriptor(box),
                          reference.distance(to:descriptor)<0.27,
                          !occupied.contains(where:{MosaicGeometry.overlap($0,box)>0.65}) {
                    found=box;request.inputObservation=observation
                } else {
                    requests[i]=nil
                    if let template=state.template,let last=state.last,
                       (time-state.lastSearch>=0.25 || (samples[i].isEmpty && range.lowerBound > tracks[i].start)) {
                        state.lastSearch=time
                        let global=time-(state.lastSeen ?? time)>0.7
                        if let box=patch.reacquire(template:template,last:last,global:global,excluding:occupied),
                           install(box,i,frame,time) { found=box }
                    }
                }
                if let found {
                    occupied.append(found);state.previous=state.last;state.last=found;state.lastSeen=time
                }
                states[i]=state
                samples[i].append(.init(time:time,box:found.flatMap{MosaicGeometry.raw($0,size:size,transform:transform)}))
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
                guard time>=nextTime-0.000001 || due else{return true}
                nextTime=range.lowerBound+(floor((time-range.lowerBound)/FaceMosaicSampling.sampleInterval)+1)*FaceMosaicSampling.sampleInterval
                process(buffer,time:time)
                return true
            }
            if !more{break}
        }
        try job.check()
        guard reader.status == .completed,processed>0 else{throw reader.error ?? AdvancedMediaError.unavailable}
        // 마지막 프레임 연장만 허용하고 그 외 미분석 시간은 nil로 보호합니다.
        for i in tracks.indices where tracks[i].end <= range.upperBound && tracks[i].end >= range.lowerBound {
            let end=tracks[i].end
            if let last=samples[i].last,last.time<end {
                let valid=lastDecodeEnd>=end-0.005 && end-last.time<=0.12
                samples[i].append(.init(time:end,box:valid ? last.box:nil))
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

    func analyze(url:URL,clip:EditClip,tracks:[MosaicTrack],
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
        hash.update(data:Data("manual-mosaic-v1|\(url.standardizedFileURL.path)|\(bytes)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)".utf8))
        hash.update(data:try encoder.encode(keyTracks))
        let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
        hash.update(data:try handle.read(upToCount:65536) ?? Data());try handle.seek(toOffset:UInt64(max(0,bytes-65536)))
        hash.update(data:try handle.read(upToCount:65536) ?? Data())
        let name=hash.finalize().map{String(format:"%02x",$0)}.joined()
        let root=try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("FRAME-ManualMosaic-v1",isDirectory:true)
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
                let cpuVision=attempt>0
                let hardwareContext=self.context
                let final=range.upperBound==upper
                let format=attempt==0 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:kCVPixelFormatType_32BGRA
                Task.detached(priority:.utility){
                    do{
                        job.noteStage("context")
                        let context=cpuVision ? CIContext(options:[.cacheIntermediates:false,.useSoftwareRenderer:true]):hardwareContext
                        job.finish(.success(try await ManualMosaicSequentialDecoder.read(url:url,range:range,final:final,tracks:tracks,prior:prior,pixelFormat:format,job:job,context:context,cpuVision:cpuVision)))}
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
                        try await Task.sleep(for:.milliseconds(400))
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
        await report(.finishing,upper)
        return result
    }
}
