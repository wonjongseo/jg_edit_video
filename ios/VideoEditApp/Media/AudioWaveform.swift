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
