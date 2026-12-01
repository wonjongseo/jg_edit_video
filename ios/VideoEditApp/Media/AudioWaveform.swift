import AVFoundation

struct AudioWaveform: Sendable {
    let start: Double
    let duration: Double
    let peaks: [Float]

    // 길이에 비례한 해상도를 사용하되, 긴 음원의 메모리 사용량은 제한합니다.
    static func recommendedBinCount(duration: Double) -> Int {
        guard duration.isFinite, duration > 0 else { return 256 }
        return Int(min(48_000, max(256, ceil(duration * 160))))
    }

    // 확대/축소한 픽셀이 대표하는 원본 시간 구간의 최대 진폭을 보존합니다.
    func peak(from lower: Double, to upper: Double) -> Float {
        guard !peaks.isEmpty, duration.isFinite, duration > 0, lower.isFinite, upper.isFinite,
              upper > lower, upper > start, lower < start + duration else { return 0 }
        let count = Double(peaks.count)
        let first = Int(min(count - 1, max(0, floor((lower - start) / duration * count))))
        let end = Int(min(count, max(Double(first + 1), ceil((upper - start) / duration * count))))
        return peaks[first..<end].max() ?? 0
    }

    // 원본 시간축 피크를 사용하여 후보만 계산합니다. 음성/음악 분류 모델이 아닙니다.
    func smartEditRanges(clipStart: Double, clipEnd: Double, speed: Double,
                         mode: SmartClipEditMode) -> [Range<Double>]? {
        guard clipStart.isFinite, clipEnd.isFinite, speed.isFinite, speed >= 0.25, speed <= 10,
              duration.isFinite, duration > 0, start.isFinite, !peaks.isEmpty,
              clipStart >= start - 0.001, clipEnd <= start + duration + 0.001,
              clipEnd > clipStart else { return nil }
        let bin = duration / Double(peaks.count)
        let length = (clipEnd - clipStart) / speed
        guard bin.isFinite, bin > 0, bin / speed <= 0.12, length.isFinite, length >= 0.4 else { return nil }
        let first = Int(min(Double(peaks.count), max(0, ceil((clipStart - start) / bin))))
        let last = Int(min(Double(peaks.count), max(0, floor((clipEnd - start) / bin))))
        guard first < last else { return nil }
        func time(_ i: Int) -> Double {
            min(length, max(0, (start + Double(i) * bin - clipStart) / speed))
        }
        switch mode {
        case .silence:
            let threshold = Float(pow(10.0, -42.0 / 20))
            var quietStart: Int? = nil
            var removals: [Range<Double>] = []
            // 급격한 음성 자르기를 방지하기 위해 0.65초 이상 무음, 양쪽 0.12초 보호.
            for i in first...last {
                if i < last && peaks[i].isFinite && peaks[i] <= threshold {
                    if quietStart == nil { quietStart = i }
                } else if let begin = quietStart {
                    let lo = time(begin), hi = time(i)
                    if hi - lo >= 0.65 { removals.append((lo + 0.12)..<(hi - 0.12)) }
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
                    if t - (cuts.last ?? 0) >= 0.35, length - t >= 0.35, cuts.count < 120 {
                        cuts.append(t)
                    }
                }
                baseline += (current - baseline) / Double(window)
            }
            cuts.append(length)
            return zip(cuts, cuts.dropFirst()).map { $0.0..<$0.1 }
        }
    }

    // 오디오를 모두 메모리에 올리지 않고 디코딩한 구간별 최대 진폭만 보관합니다.
    static func read(url: URL, bins: Int? = nil) async throws -> AudioWaveform {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw ProjectError.cannotReadSelectedMedia }
        let range = try await track.load(.timeRange)
        let start = range.start.seconds, duration = range.duration.seconds
        let binCount = bins ?? recommendedBinCount(duration: duration)
        guard start.isFinite, duration.isFinite, duration > 0, binCount > 0, binCount <= 48_000 else { throw ProjectError.cannotReadSelectedMedia }
        let reader = try AVAssetReader(asset: asset)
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
        guard reader.startReading() else { throw reader.error ?? ProjectError.cannotReadSelectedMedia }
        var peaks = [Float](repeating: 0, count: binCount)
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let description = CMSampleBufferGetFormatDescription(sample),
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  format.mSampleRate > 0, format.mChannelsPerFrame > 0,
                  let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let frames = CMSampleBufferGetNumSamples(sample)
            let channels = Int(format.mChannelsPerFrame)
            let bufferTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard bufferTime.isFinite else { continue }
            var contiguousLength = 0
            var pointer: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &contiguousLength,
                                              totalLengthOut: nil, dataPointerOut: &pointer) == noErr,
                  let pointer else { continue }
            let bytes = UnsafeRawPointer(pointer)
            for frame in stride(from: 0, to: frames, by: 4) {
                let time = bufferTime + Double(frame) / format.mSampleRate
                let position = (time - start) / duration
                guard position >= 0 && position < 1 else { continue }
                let bin = min(binCount - 1, Int(position * Double(binCount)))
                for channel in 0..<channels {
                    let offset = (frame * channels + channel) * MemoryLayout<Int16>.size
                    guard offset + 2 <= contiguousLength else { continue }
                    let value = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                    peaks[bin] = max(peaks[bin], min(1, Float(abs(Int(value))) / 32768))
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? ProjectError.cannotReadSelectedMedia }
        return AudioWaveform(start: start, duration: duration, peaks: peaks)
    }
}
