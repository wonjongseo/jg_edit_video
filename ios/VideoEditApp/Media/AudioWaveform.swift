import AVFoundation
import Accelerate
import CoreGraphics
import Foundation

struct AudioWaveform: Sendable {
    let start: Double
    let duration: Double
    let peaks: [Float]

    private static let peakBlockSize = 128
    private let blockPeaks: [Float]

    init(start: Double, duration: Double, peaks: [Float]) {
        self.start = start
        self.duration = duration
        self.peaks = peaks
        blockPeaks = stride(from:0,to:peaks.count,by:Self.peakBlockSize).map {
            peaks[$0..<min(peaks.count,$0+Self.peakBlockSize)].max() ?? 0
        }
    }

    var cacheByteCount: Int { (peaks.count + blockPeaks.count) * MemoryLayout<Float>.size }

    // 아직 읽지 않은 구간을 0으로 채워서 무음으로 표시하지 않습니다.
    static func completedPrefix(start: Double, duration: Double, peaks: [Float], bins: Int) -> AudioWaveform? {
        guard duration.isFinite, duration > 0, !peaks.isEmpty, bins > 0, bins <= peaks.count else { return nil }
        return AudioWaveform(start: start, duration: duration * Double(bins) / Double(peaks.count),
                             peaks: Array(peaks.prefix(bins)))
    }

    // 길이에 비례한 해상도를 사용하되, 긴 음원의 메모리 사용량은 제한합니다.
    static func recommendedBinCount(duration: Double) -> Int {
        guard duration.isFinite, duration > 0 else { return 256 }
        return Int(min(48_000, max(256, ceil(duration * 160))))
    }

    // Long selections use independent, bounded windows rather than lowering beat/onset resolution.
    // Each window retains its boundary; joins cannot remove an unanalysed section.
    static func smartEditWindows(duration: Double) -> [Range<Double>] {
        guard duration.isFinite, duration > 0 else { return [] }
        var result: [Range<Double>] = []
        var cursor = 0.0
        while cursor < duration {
            let end = min(duration, cursor + 240)
            guard end > cursor else { break }
            result.append(cursor..<end)
            cursor = end
        }
        return result
    }

    static func analyzeSelection(url: URL, start: Double, duration: Double, speed: Double,
                                 mode: SmartClipEditMode, options: SmartClipAnalysisOptions = .init(),
                                 progress: (@MainActor (Double) -> Void)? = nil) async throws -> [Range<Double>]? {
        guard start.isFinite, speed.isFinite, speed >= 0.25, speed <= 10 else { return nil }
        let windows = smartEditWindows(duration: duration)
        var all: [Range<Double>] = []
        var effective = false
        for window in windows {
            try Task.checkCancellation()
            let from = start + window.lowerBound*speed, to = start + window.upperBound*speed
            let length = window.upperBound-window.lowerBound
            let waveform = try await read(url: url, bins: recommendedBinCount(duration: length),
                                          sourceRange: from..<to)
            // A source with missing time cannot be safely ripple-edited.
            guard from >= waveform.start-0.001, to <= waveform.start+waveform.duration+0.001 else {
                throw ProjectError.cannotReadSelectedMedia
            }
            let local = waveform.smartEditRanges(clipStart: from, clipEnd: to, speed: speed, mode: mode, options: options)
            if let local, !local.isEmpty {
                effective = effective || (mode.removesTime
                    ? local.reduce(0.0) { $0+$1.upperBound-$1.lowerBound } < length-0.05 : local.count > 1)
            }
            for range in local ?? [0..<length] {
                let next = (window.lowerBound+range.lowerBound)..<(window.lowerBound+range.upperBound)
                // Join analysis-window boundaries for removal modes. For split modes only
                // join across artificial boundaries, keeping the genuine interior split times.
                if let previous = all.last, abs(previous.upperBound-next.lowerBound) < 0.001,
                   mode.removesTime || (abs(next.lowerBound-window.lowerBound) < 0.001) {
                    all[all.count-1] = previous.lowerBound..<next.upperBound
                } else { all.append(next) }
            }
            await progress?(min(1, window.upperBound / duration))
        }
        return effective && !all.isEmpty ? all : nil
    }

    // 확대/축소한 픽셀이 대표하는 원본 시간 구간의 최대 진폭을 보존합니다.
    func peak(from lower: Double, to upper: Double) -> Float {
        guard !peaks.isEmpty, duration.isFinite, duration > 0, lower.isFinite, upper.isFinite,
              upper > lower, upper > start, lower < start + duration else { return 0 }
        let count = Double(peaks.count)
        let first = Int(min(count - 1, max(0, floor((lower - start) / duration * count))))
        let end = Int(min(count, max(Double(first + 1), ceil((upper - start) / duration * count))))
        let block = Self.peakBlockSize
        let fullStart = (first+block-1)/block
        let fullEnd = end/block
        guard fullStart < fullEnd else { return peaks[first..<end].max() ?? 0 }
        let left = peaks[first..<fullStart*block].max() ?? 0
        let middle = blockPeaks[fullStart..<fullEnd].max() ?? 0
        let right = peaks[fullEnd*block..<end].max() ?? 0
        return max(left,middle,right)
    }

    // 분석 불가 조건과 의미 있는 후보가 없는 경우를 구분합니다.
    func smartEditInputIssue(clipStart: Double, clipEnd: Double, speed: Double,
                             mode: SmartClipEditMode) -> String? {
        guard clipStart.isFinite, clipEnd.isFinite, speed.isFinite, speed >= 0.25, speed <= 10,
              duration.isFinite, duration > 0, start.isFinite, !peaks.isEmpty,
              clipStart >= start - 0.001, clipEnd <= start + duration + 0.001,
              clipEnd > clipStart else { return AppString.cannotAnalyzeAudioInTheEntireSelectedVideoSelectASegmentWithAudio.rawValue }
        let bin = duration / Double(peaks.count)
        let length = (clipEnd - clipStart) / speed
        guard bin.isFinite, bin > 0, bin / speed <= 0.12 else { return AppString.audioAnalysisResolutionIsInsufficientTryAShorterSourceVideo.rawValue }
        guard length.isFinite, length >= 0.4 else { return AppString.theAudioSegmentIsTooShortSelectAtLeast04Seconds.rawValue }
        if mode == .beats {
            guard length >= 3 else { return AppString.beatEstimationRequiresAtLeast3SecondsOfAudio.rawValue }
            guard bin / speed <= 0.04 else { return AppString.audioAnalysisResolutionIsTooLowForBeatEstimationChooseAShort_177b6c.rawValue }
        }
        return nil
    }

    // 원본 시간축 피크를 사용하여 후보만 계산합니다. 음성/음악 분류 모델이 아닙니다.
    func smartEditRanges(clipStart: Double, clipEnd: Double, speed: Double,
                         mode: SmartClipEditMode, options: SmartClipAnalysisOptions = .init()) -> [Range<Double>]? {
        let options = options.validated
        guard smartEditInputIssue(clipStart: clipStart, clipEnd: clipEnd, speed: speed, mode: mode) == nil else { return nil }
        let bin = duration / Double(peaks.count)
        let length = (clipEnd - clipStart) / speed
        let first = Int(min(Double(peaks.count), max(0, ceil((clipStart - start) / bin))))
        let last = Int(min(Double(peaks.count), max(0, floor((clipEnd - start) / bin))))
        guard first < last else { return nil }
        func time(_ i: Int) -> Double {
            min(length, max(0, (start + Double(i) * bin - clipStart) / speed))
        }
        switch mode {
        case .beats:
            return periodicBeatRanges(first: first, last: last, bin: bin / speed, length: length, origin: time(first))
        case .highlights:
            return highlightRanges(first: first, last: last, bin: bin / speed, length: length, origin: time(first))
        case .silence:
            let threshold = Float(pow(10.0, options.silenceThresholdDB / 20))
            var quietStart: Int? = nil
            var removals: [Range<Double>] = []
            // 급격한 음성 자르기를 방지하기 위해 0.65초 이상 무음, 양쪽 0.12초 보호.
            for i in first...last {
                if i < last && peaks[i].isFinite && peaks[i] <= threshold {
                    if quietStart == nil { quietStart = i }
                } else if let begin = quietStart {
                    let lo = time(begin), hi = time(i)
                    if hi - lo >= options.minimumSilence { removals.append((lo + options.silencePadding)..<(hi - options.silencePadding)) }
                    quietStart = nil
                }
            }
            // 완전한 무음은 영상 전체 삭제로 처리하지 않습니다.
            guard (first..<last).contains(where: { peaks[$0].isFinite && peaks[$0] > threshold }) else { return nil }
            var kept: [Range<Double>] = []
            var cursor = 0.0
            for range in removals {
                if range.lowerBound - cursor < 0.08 { continue }
                kept.append(cursor..<range.lowerBound)
                cursor = range.upperBound
            }
            if length - cursor >= 0.08 { kept.append(cursor..<length) }
            else if let tail = kept.popLast() { kept.append(tail.lowerBound..<length) }
            return kept.count <= 120 && !kept.isEmpty ? kept : nil
        case .transients:
            // 피크 급상승 후보. 최소 0.35초 간격 및 상대/절대 진폭 조건.
            let window = max(2, Int(min(Double(peaks.count), ceil(0.18 * speed / bin))))
            var cuts: [Double] = [0]
            var baseline = 0.0
            for i in first..<last {
                let current = Double(peaks[i])
                guard current.isFinite else { return nil }
                if i >= first + window, current >= 0.12,
                   current >= baseline * 2.5 + 0.04, current > Double(peaks[i - 1]) * 1.5 {
                    let t = time(i)
                    if t - (cuts.last ?? 0) >= options.transientSpacing, length - t >= options.transientSpacing, cuts.count < 120 {
                        cuts.append(t)
                    }
                }
                baseline += (current - baseline) / Double(window)
            }
            cuts.append(length)
            return zip(cuts, cuts.dropFirst()).map { $0.0..<$0.1 }
        }
    }

    // 진폭 상승의 자기상관으로 반복 주기를 추정하고 실제 onset에 위상을 맞춥니다.
    // 불규칙한 음성이나 명확한 반복이 없으면 분할을 만들지 않습니다.
    func periodicBeatRanges(first: Int, last: Int, bin: Double, length: Double, origin: Double) -> [Range<Double>]? {
        guard bin > 0, bin <= 0.04, length >= 3, last - first > 2 else { return nil }
        let samples = Array(peaks[first..<last]).map { Double($0) }
        guard samples.allSatisfy(\.isFinite) else { return nil }
        let novelty = zip(samples.dropFirst(), samples).map { max(0, log1p(12 * $0.0) - log1p(12 * $0.1)) }
        let energy = novelty.reduce(0) { $0 + $1 * $1 }
        guard energy > 0.1 else { return nil }
        let minLag = max(1, Int(ceil(60 / 200 / bin)))
        let maxLag = min(novelty.count / 3, Int(floor(60 / 60 / bin)))
        guard maxLag >= minLag else { return nil }
        var best = (lag: 0, score: 0.0)
        for lag in minLag...maxLag {
            var sum = 0.0, left = 0.0, right = 0.0
            for i in lag..<novelty.count {
                let a = novelty[i], b = novelty[i-lag]
                sum += a*b; left += a*a; right += b*b
            }
            let score = sum / max(0.000001, sqrt(left*right))
            // 같은 박자의 두 배 주기보다 짧고 충분히 강한 주기를 선호합니다.
            if score > best.score + 0.025 { best = (lag, score) }
        }
        guard best.lag > 0, best.score >= 0.28 else { return nil }
        var phases = [Double](repeating: 0, count: best.lag)
        for (i, value) in novelty.enumerated() { phases[i % best.lag] += value }
        guard let phase = phases.indices.max(by: { phases[$0] < phases[$1] }) else { return nil }
        var cuts = [0.0]
        let radius = max(1, Int(Double(best.lag)*0.15))
        for index in stride(from: phase, to: novelty.count, by: best.lag) {
            let lo = max(0, index-radius), hi = min(novelty.count-1, index+radius)
            let peak = (lo...hi).max(by: { novelty[$0] < novelty[$1] }) ?? index
            let t = origin + Double(peak+1)*bin
            if novelty[peak] > 0.06, t - (cuts.last ?? 0) >= 0.16, length - t >= 0.16, cuts.count < 120 { cuts.append(t) }
        }
        guard cuts.count >= 3 else { return nil }
        cuts.append(length)
        return zip(cuts, cuts.dropFirst()).map { $0.0..<$0.1 }
    }

    // 오디오 활동도 기반 요약: 높은 활동도 구간을 시간 순서로 유지합니다.
    // 의미/장면 인식으로 오인하지 않도록 UI에 기준을 명시합니다.
    func highlightRanges(first: Int, last: Int, bin: Double, length: Double, origin: Double) -> [Range<Double>]? {
        guard length >= 4, bin > 0 else { return nil }
        let window = max(1, Int(min(Double(last-first), ceil(2 / bin))))
        var candidates: [(Range<Double>, Double)] = []
        for i in stride(from: first, to: last, by: window) {
            let end = min(last, i+window)
            let values = peaks[i..<end].map { Double($0) }
            guard values.allSatisfy(\.isFinite) else { return nil }
            let a = max(0, origin + Double(i-first)*bin), b = min(length, origin + Double(end-first)*bin)
            guard b-a >= 0.4 else { continue }
            let rms = sqrt(values.reduce(0) { $0+$1*$1 } / Double(values.count))
            if rms >= 0.015 { candidates.append((a..<b,rms)) }
        }
        guard !candidates.isEmpty else { return nil }
        var budget = max(2, length*0.4), selected: [Range<Double>] = []
        for (range, _) in candidates.sorted(by: { $0.1 > $1.1 }) where budget > 0 && selected.count < 120 {
            selected.append(range); budget -= range.upperBound-range.lowerBound
        }
        var merged: [Range<Double>] = []
        for range in selected.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let previous = merged.last, range.lowerBound - previous.upperBound <= 0.15 {
                merged[merged.count-1] = previous.lowerBound..<range.upperBound
            } else { merged.append(range) }
        }
        return merged
    }

    // 최대 600개의 작은 회색 프레임과 오디오 활동도로 장면 변화/움직임 후보를 점수화합니다.
    // 의미 기반 장면 분류는 아니며, 음성이 없는 영상에서도 동작합니다.
    static func activityHighlights(url: URL, start: Double, duration: Double, speed: Double,
                                   waveform: AudioWaveform?, options: SmartClipAnalysisOptions = .init(), progress: (@MainActor (Double) -> Void)? = nil) async throws -> [Range<Double>]? {
        guard start.isFinite, duration.isFinite, duration >= 4, speed.isFinite, speed > 0 else { return nil }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 64, height: 64)
        let step = max(2, duration / 300)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        func pixels(_ image: CGImage) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: 32 * 32)
            let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
                guard let context = CGContext(data: ptr.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                    bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
                return true
            }
            return ok ? bytes : nil
        }
        var candidates: [(Range<Double>, Double)] = []
        var previous: [UInt8]? = nil
        var cursor = 0.0
        var decoded = 0
        var previousSound: Double? = nil
        while cursor < duration - 0.4 {
            try Task.checkCancellation()
            let end = min(duration, cursor + step)
            var motion = 0.0, count = 0
            for fraction in [0.25, 0.75] {
                let t = start + (cursor + (end - cursor)*fraction)*speed
                if let result = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)),
                   let frame = pixels(result.image) {
                    decoded += 1
                    if let last = previous {
                        motion += zip(last,frame).reduce(0.0) { $0 + abs(Double($1.0)-Double($1.1))/255 } / Double(frame.count)
                        count += 1
                    }
                    previous = frame
                }
                try Task.checkCancellation()
            }
            let sound = Double(waveform?.peak(from: start + cursor*speed, to: start + end*speed) ?? 0)
            let soundChange = abs(sound - (previousSound ?? sound))
            previousSound = sound
            // Constant loudness alone is not an activity highlight.
            let score = 0.8 * min(1, motion / Double(max(1,count)) * 4) + 0.2 * min(1, soundChange*2)
            if count > 0, score >= 0.025 { candidates.append((cursor..<end,score)) }
            cursor = end
            await progress?(min(1,cursor/duration))
        }
        guard decoded >= 2 else { throw ProjectError.cannotReadSelectedMedia }
        guard !candidates.isEmpty else { return nil }
        var budget = max(2, duration*options.validated.highlightFraction), selected: [Range<Double>] = []
        for (range, _) in candidates.sorted(by: { $0.1 > $1.1 }) where budget > 0 && selected.count < 120 {
            selected.append(range); budget -= range.upperBound-range.lowerBound
        }
        var merged: [Range<Double>] = []
        for range in selected.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound-last.upperBound < 0.001 {
                merged[merged.count-1] = last.lowerBound..<range.upperBound
            } else { merged.append(range) }
        }
        return merged
    }

    // 오디오를 모두 메모리에 올리지 않고 디코딩한 구간별 최대 진폭만 보관합니다.
    // 표시 전용: PCM 전체의 최대 진폭을 원본 시간 bin에 배정합니다.
    // Accelerate로 정렬된 16-bit PCM을 변환하고 bin별 최대 절댓값을 구합니다.
    // 비정렬 버퍼는 안전한 unaligned 읽기로 동일 결과를 계산합니다.
    static func accumulateTimelinePCM(_ bytes: UnsafeRawPointer, frames: Int, channels: Int,
                                      firstBin: Double, binStep: Double, peaks: inout [Float]) {
        guard frames > 0, channels > 0, firstBin.isFinite, binStep.isFinite, binStep > 0, !peaks.isEmpty else { return }
        let sampleCount = frames * channels
        let aligned = Int(bitPattern: bytes) % MemoryLayout<Int16>.alignment == 0
        var converted = [Float]()
        if aligned {
            converted = [Float](repeating: 0, count: sampleCount)
            converted.withUnsafeMutableBufferPointer { output in
                if let base = output.baseAddress {
                    vDSP_vflt16(bytes.assumingMemoryBound(to: Int16.self), 1, base, 1, vDSP_Length(sampleCount))
                }
            }
        }
        var frame = Int(min(Double(frames), max(0, ceil(-firstBin/binStep))))
        while frame > 0 && firstBin+Double(frame-1)*binStep >= 0 { frame -= 1 }
        while frame < frames {
            let position = firstBin + Double(frame)*binStep
            if position < 0 { frame += 1; continue }
            if position >= Double(peaks.count) { break }
            let bin = Int(position)
            var next = Int(min(Double(frames), max(Double(frame+1), ceil((Double(bin+1)-firstBin)/binStep))))
            // 부동소수점 경계의 실제 샘플 배정을 원래 PTS 수식과 맞춥니다.
            while next > frame+1 && firstBin+Double(next-1)*binStep >= Double(bin+1) { next -= 1 }
            while next < frames && firstBin+Double(next)*binStep < Double(bin+1) { next += 1 }
            var maximum: Float = 0
            if aligned {
                converted.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        vDSP_maxmgv(base.advanced(by: frame*channels), 1, &maximum, vDSP_Length((next-frame)*channels))
                    }
                }
            } else {
                for sample in frame*channels..<next*channels {
                    let value = bytes.loadUnaligned(fromByteOffset: sample*MemoryLayout<Int16>.size, as: Int16.self)
                    maximum = max(maximum, Float(abs(Int(value))))
                }
            }
            peaks[bin] = max(peaks[bin], min(1, maximum/32768))
            frame = next
        }
    }

    static func read(url: URL, bins: Int? = nil, sourceRange: Range<Double>? = nil,
                     timelineDisplay: Bool = false, onPartial: (@Sendable (AudioWaveform) async -> Void)? = nil) async throws -> AudioWaveform {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw ProjectError.cannotReadSelectedMedia }
        let available = try await track.load(.timeRange)
        guard available.isValid, available.start.seconds.isFinite, available.duration.seconds.isFinite,
              available.duration > .zero else { throw ProjectError.cannotReadSelectedMedia }
        let range: CMTimeRange
        if let requested = sourceRange {
            guard requested.lowerBound.isFinite, requested.upperBound.isFinite else { throw ProjectError.cannotReadSelectedMedia }
            let scale = max(60000, available.start.timescale, available.duration.timescale)
            let window = CMTimeRange(start:CMTime(seconds:requested.lowerBound,preferredTimescale:scale),
                                     end:CMTime(seconds:requested.upperBound,preferredTimescale:scale))
            range = available.intersection(window)
        } else { range = available }
        let start = range.start.seconds, duration = range.duration.seconds
        let binCount = bins ?? recommendedBinCount(duration: duration)
        guard start.isFinite, duration.isFinite, duration > 0, binCount > 0, binCount <= 48_000 else { throw ProjectError.cannotReadSelectedMedia }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ProjectError.cannotReadSelectedMedia }
        reader.add(output)
        defer { reader.cancelReading() }
        guard reader.startReading() else { throw reader.error ?? ProjectError.cannotReadSelectedMedia }
        var peaks = [Float](repeating: 0, count: binCount)
        var lastPartial = ProcessInfo.processInfo.systemUptime
        var publishedBins = 0
        var readSamples = false
        let binsPerSecond = Double(binCount) / duration
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let description = CMSampleBufferGetFormatDescription(sample),
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  format.mSampleRate > 0, format.mChannelsPerFrame > 0,
                  let block = CMSampleBufferGetDataBuffer(sample) else { throw ProjectError.cannotReadSelectedMedia }
            let frames = CMSampleBufferGetNumSamples(sample)
            let channels = Int(format.mChannelsPerFrame)
            let bufferTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard bufferTime.isFinite, format.mBitsPerChannel == 16 else { throw ProjectError.cannotReadSelectedMedia }
            let (sampleCount, overflow) = frames.multipliedReportingOverflow(by: channels)
            let (byteCount, byteOverflow) = sampleCount.multipliedReportingOverflow(by: MemoryLayout<Int16>.size)
            guard !overflow, !byteOverflow, byteCount >= 0, byteCount <= CMBlockBufferGetDataLength(block) else {
                throw ProjectError.cannotReadSelectedMedia
            }
            if byteCount == 0 { continue }
            readSamples = true
            let firstBin = (bufferTime - start) * binsPerSecond
            let binStep = binsPerSecond / format.mSampleRate
            func accumulate(_ bytes: UnsafeRawPointer) {
                if timelineDisplay {
                    accumulateTimelinePCM(bytes, frames: frames, channels: channels, firstBin: firstBin,
                                          binStep: binStep, peaks: &peaks)
                    return
                }
                for frame in stride(from: 0, to: frames, by: 4) {
                    let position = firstBin + Double(frame) * binStep
                    guard position >= 0 && position < Double(binCount) else { continue }
                    let bin = min(binCount - 1, Int(position))
                    for channel in 0..<channels {
                        let offset = (frame * channels + channel) * MemoryLayout<Int16>.size
                        let value = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                        peaks[bin] = max(peaks[bin], min(1, Float(abs(Int(value))) / 32768))
                    }
                }
            }
            var contiguousLength = 0
            var pointer: UnsafeMutablePointer<Int8>?
            if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &contiguousLength,
                totalLengthOut: nil, dataPointerOut: &pointer) == noErr, let pointer, contiguousLength >= byteCount {
                accumulate(UnsafeRawPointer(pointer))
            } else {
                // 분리된 PCM 블록도 전체 샘플을 읽습니다. 실패를 무음으로 간주하지 않습니다.
                var data = Data(count: byteCount)
                let status = data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> OSStatus in
                    guard let base = buffer.baseAddress else { return -1 }
                    return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteCount, destination: base)
                }
                guard status == noErr else { throw ProjectError.cannotReadSelectedMedia }
                data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                    if let base = buffer.baseAddress { accumulate(base) }
                }
            }
            // 차례대로 디코딩한 완전한 bin까지만 공개합니다. 미분석 나머지는 무음처럼 그리지 않습니다.
            if let onPartial {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastPartial >= (timelineDisplay ? 0.25 : 0.75) {
                    let end = bufferTime + Double(frames) / format.mSampleRate
                    let complete = Int(max(0, min(Double(binCount), floor((end - start) * binsPerSecond))))
                    if complete > publishedBins && complete < binCount,
                       let partial = completedPrefix(start: start, duration: duration, peaks: peaks, bins: complete) {
                        publishedBins = complete
                        lastPartial = now
                        await onPartial(partial)
                    }
                }
            }
        }
        try Task.checkCancellation()
        guard reader.status == .completed, readSamples else { throw reader.error ?? ProjectError.cannotReadSelectedMedia }
        return AudioWaveform(start: start, duration: duration, peaks: peaks)
    }
}

// Peak-envelope correlation for coarse multicam alignment. Weak/ambiguous
// matches are rejected; the user may instead trim every camera to a common clap.
enum MulticamAudioSync {
    static func offset(reference: AudioWaveform, other: AudioWaveform) -> Double? {
        let period = 0.01
        guard reference.duration.isFinite, other.duration.isFinite, reference.duration > 0, other.duration > 0 else { return nil }
        let firstCount = Int(reference.duration / period)
        let otherCount = Int(other.duration / period)
        guard firstCount >= 200, otherCount >= 200 else { return nil }
        let first = (0..<firstCount).map { i in
            Double(reference.peak(from: reference.start + Double(i)*period, to: reference.start + Double(i+1)*period))
        }
        let second = (0..<otherCount).map { i in
            Double(other.peak(from: other.start + Double(i)*period, to: other.start + Double(i+1)*period))
        }
        var scores: [(lag: Int, score: Double)] = []
        for lag in -500...500 {
            let start = max(0, -lag), end = min(first.count, second.count - lag)
            guard end - start >= 200 else { continue }
            var sumA = 0.0, sumB = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
            for i in start..<end {
                let a = first[i], b = second[i+lag]
                sumA += a; sumB += b; aa += a*a; bb += b*b; ab += a*b
            }
            let n = Double(end-start), va = aa-sumA*sumA/n, vb = bb-sumB*sumB/n
            guard va > 0.001, vb > 0.001 else { continue }
            scores.append((lag, (ab-sumA*sumB/n)/sqrt(va*vb)))
        }
        guard let best = scores.max(by: { $0.score < $1.score }), best.score >= 0.65 else { return nil }
        let runnerUp = scores.filter { abs($0.lag - best.lag) > 10 }.map(\.score).max() ?? 0
        guard best.score - runnerUp >= 0.06 else { return nil }
        // Sub-bin parabolic peak estimate (not guaranteed sample-accurate sync).
        let before = scores.first { $0.lag == best.lag - 1 }?.score
        let after = scores.first { $0.lag == best.lag + 1 }?.score
        var fraction = 0.0
        if let before, let after {
            let curvature = before - 2*best.score + after
            if curvature < -0.000001 { fraction = min(0.5, max(-0.5, 0.5*(before-after)/curvature)) }
        }
        return (Double(best.lag) + fraction) * period
    }
}

// 영상 원본의 PTS를 기준으로 최대 30초 PCM을 8kHz 분석 격자에 투영한다.
// 파형 포락선 후보 근처에서 실제 파형 상관을 계산해 0.125ms 해상도 위치를 추정한다.
struct MulticamPCM: Sendable {
    static let rate = 8000
    let values: [Float]

    static func read(url: URL, range: Range<Double>) async throws -> Self {
        guard range.lowerBound.isFinite,range.upperBound.isFinite,range.upperBound > range.lowerBound else { throw AdvancedMediaError.multicamSync }
        let duration = min(30,range.upperBound-range.lowerBound)
        let count = Int(duration*Double(rate))
        guard count >= rate*2 else { throw AdvancedMediaError.multicamSync }
        let asset = AVURLAsset(url:url,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        guard let track = try await asset.loadTracks(withMediaType:.audio).first else { throw AdvancedMediaError.multicamSync }
        let available = try await track.load(.timeRange)
        let timeRange = CMTimeRange(start:CMTime(seconds:range.lowerBound,preferredTimescale:60000),
                                    duration:CMTime(seconds:duration,preferredTimescale:60000)).intersection(available)
        guard timeRange.duration.seconds >= 2 else { throw AdvancedMediaError.multicamSync }
        let reader = try AVAssetReader(asset:asset)
        reader.timeRange = timeRange
        let output = AVAssetReaderTrackOutput(track:track,outputSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,
            AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AdvancedMediaError.multicamSync }
        reader.add(output); defer { reader.cancelReading() }
        guard reader.startReading() else { throw AdvancedMediaError.multicamSync }
        var sum = [Float](repeating:0,count:count), counts = [UInt16](repeating:0,count:count)
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let desc = CMSampleBufferGetFormatDescription(sample),
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                  format.mSampleRate>0,format.mBitsPerChannel==16,format.mChannelsPerFrame>0,
                  let block = CMSampleBufferGetDataBuffer(sample) else { throw AdvancedMediaError.multicamSync }
            let frames=CMSampleBufferGetNumSamples(sample),channels=Int(format.mChannelsPerFrame)
            let start=CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let bytes=frames*channels*2
            guard bytes>0,bytes<=CMBlockBufferGetDataLength(block),start.isFinite else { continue }
            var data=Data(count:bytes)
            let status=data.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base=raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:bytes,destination:base)
            }
            guard status==noErr else { throw AdvancedMediaError.multicamSync }
            data.withUnsafeBytes { raw in
                for i in 0..<frames {
                    let position=(start-range.lowerBound+Double(i)/format.mSampleRate)*Double(rate)
                    guard position>=0,position<Double(count) else { continue }
                    let bin=Int(position)
                    var value:Float=0
                    for channel in 0..<channels {
                        value += Float(raw.loadUnaligned(fromByteOffset:(i*channels+channel)*2,as:Int16.self))/32768
                    }
                    sum[bin] += value/Float(channels)
                    counts[bin] = counts[bin] == UInt16.max ? UInt16.max : counts[bin]+1
                }
            }
        }
        guard reader.status == .completed, counts.filter({$0>0}).count >= rate*2 else { throw AdvancedMediaError.multicamSync }
        for i in sum.indices { sum[i] /= Float(max(1,counts[i])) }
        // DC 제거 및 저주파 잡음의 영향 감소.
        var filtered=sum
        for i in 1..<sum.count { filtered[i]=sum[i]-0.95*sum[i-1] }
        return Self(values:filtered)
    }

    static func refine(reference: Self, other: Self, coarse: Double) -> Double? {
        guard coarse.isFinite,abs(coarse)<=5.1 else { return nil }
        let center=Int((coarse*Double(rate)).rounded()), radius=rate/20
        let a=reference.values,b=other.values
        let begin=max(0,-center+radius), finish=min(a.count,b.count-center-radius)
        let length=min(rate*8,finish-begin)
        guard length>=rate*2 else { return nil }
        // 가장 강한 공통 분석 창을 선택하되 검색 범위는 고정하고 각 후보에서 동일 샘플을 비교한다.
        let starts=[begin,begin+max(0,(finish-begin-length)/2),max(begin,finish-length)]
        let start=starts.max { lhs,rhs in
            a[lhs..<lhs+length].reduce(0.0){$0+Double($1*$1)} < a[rhs..<rhs+length].reduce(0.0){$0+Double($1*$1)}
        } ?? begin
        var scores:[(Int,Float)]=[]
        a.withUnsafeBufferPointer { av in
            b.withUnsafeBufferPointer { bv in
                guard let ap=av.baseAddress?.advanced(by:start),let bp=bv.baseAddress else { return }
                var aa:Float=0
                vDSP_svesq(ap,1,&aa,vDSP_Length(length))
                guard aa>0.00001 else { return }
                for lag in (center-radius)...(center+radius) {
                    let op=bp.advanced(by:start+lag)
                    var dot:Float=0,bb:Float=0
                    vDSP_dotpr(ap,1,op,1,&dot,vDSP_Length(length))
                    vDSP_svesq(op,1,&bb,vDSP_Length(length))
                    if bb>0.00001 { scores.append((lag,abs(dot)/sqrt(aa*bb))) }
                }
            }
        }
        guard let best=scores.max(by:{$0.1<$1.1}),best.1>=0.23 else { return nil }
        let rival=scores.filter{abs($0.0-best.0)>rate/500}.map { $0.1 }.max() ?? 0
        guard best.1-rival>=0.025 else { return nil }
        return Double(best.0)/Double(rate)
    }
}

// QuickTime tmcd/tc64 트랙의 첫 프레임 카운터를 실제 샘플 PTS로 보정한다.
// 서로 다른 프레임 기준/플래그는 자동 추정하지 않고 실패 처리한다.
struct MulticamTimecode: Sendable {
    let clockAtSourceZero: Double
    let frameDuration: Double
    let flags: UInt32

    // TN2310: tmcd/tc64는 각각 signed 32/64-bit big endian 프레임 번호다.
    static func frameCount(bytes: Data, subtype: CMTimeCodeFormatType) -> Int64? {
        switch subtype {
        case kCMTimeCodeFormatType_TimeCode32 where bytes.count == 4:
            let bits=bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            return Int64(Int32(bitPattern:bits))
        case kCMTimeCodeFormatType_TimeCode64 where bytes.count == 8:
            let bits=bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            return Int64(bitPattern:bits)
        default: return nil
        }
    }

    static func read(url:URL) async throws -> Self {
        let asset=AVURLAsset(url:url,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        guard let track=try await asset.loadTracks(withMediaType:.timecode).first else { throw AdvancedMediaError.multicamSync }
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        guard reader.canAdd(output) else { throw AdvancedMediaError.multicamSync }
        reader.add(output);defer{reader.cancelReading()}
        guard reader.startReading(),let sample=output.copyNextSampleBuffer(),
              let desc=CMSampleBufferGetFormatDescription(sample),
              let data=CMSampleBufferGetDataBuffer(sample) else { throw AdvancedMediaError.multicamSync }
        let subtype=CMFormatDescriptionGetMediaSubType(desc)
        let byteCount: Int
        switch subtype {
        case kCMTimeCodeFormatType_TimeCode32: byteCount=4
        case kCMTimeCodeFormatType_TimeCode64: byteCount=8
        default: throw AdvancedMediaError.multicamSync
        }
        guard CMBlockBufferGetDataLength(data)>=byteCount else { throw AdvancedMediaError.multicamSync }
        let duration=CMTimeCodeFormatDescriptionGetFrameDuration(desc).seconds
        let pts=CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let flags=CMTimeCodeFormatDescriptionGetTimeCodeFlags(desc)
        var bytes=Data(count:byteCount)
        let status=bytes.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base=raw.baseAddress else {return -1}
            return CMBlockBufferCopyDataBytes(data,atOffset:0,dataLength:byteCount,destination:base)
        }
        guard status==noErr,let frames=frameCount(bytes:bytes,subtype:subtype),
              // Double로 변환할 때 프레임 정밀도를 잃는 비현실적 카운터는 거부한다.
              frames >= -9007199254740991,frames <= 9007199254740991,
              (frames>=0 || flags & UInt32(kCMTimeCodeFlag_NegTimesOK) != 0),
              duration.isFinite,duration>0,pts.isFinite else {throw AdvancedMediaError.multicamSync}
        let clock = Double(frames)*duration-pts
        guard clock.isFinite else {throw AdvancedMediaError.multicamSync}
        return Self(clockAtSourceZero:clock,frameDuration:duration,flags:flags)
    }

    func offset(to other:Self,referenceStart:Double,otherStart:Double)->Double? {
        guard flags==other.flags,abs(frameDuration-other.frameDuration)<0.0000001 else{return nil}
        let delta=clockAtSourceZero+referenceStart-other.clockAtSourceZero-otherStart
        return delta.isFinite ? delta : nil
    }
}
