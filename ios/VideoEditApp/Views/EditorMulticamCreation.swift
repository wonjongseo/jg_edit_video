import SwiftUI
import AVKit
import AVFoundation

struct MulticamCreationDraft: Identifiable {
    let id = UUID()
    let revision: EditorProjectState
    let clips: [EditClip]
    let urls: [URL]
}

enum MulticamSyncMethod: String, CaseIterable, Identifiable {
    case audio, timecode, manual
    var id: String { rawValue }
    var title: AppString {
        switch self {
        case .audio: return .p1SyncAudio
        case .timecode: return .p1SyncTimecode
        case .manual: return .p1SyncManual
        }
    }
}

private struct MulticamSourceInfo {
    let audioRange: Range<Double>?
    let timecode: MulticamTimecode?
}

struct MulticamCreationWorkspace: View {
    @AppStorage(TimelineWaveformDisplay.preferenceKey) private var waveformDisplayEnabled = TimelineWaveformDisplay.defaultEnabled
    let draft: MulticamCreationDraft
    let onCancel: () -> Void
    let onApply: (MulticamCreationPlan, Int?) -> Bool
    let tutorialTarget: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var infos: [MulticamSourceInfo] = []
    @State private var players: [AVPlayer] = []
    @State private var method: MulticamSyncMethod = .audio
    @State private var offsets: [Double]
    @State private var confirmedPlan: MulticamCreationPlan?
    @State private var reference: Int?
    @State private var explicitlySilent = false
    @State private var ready = false
    @State private var playing = false
    @State private var elapsed = 0.0
    @State private var analysis: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var issue: AppString?

    init(draft: MulticamCreationDraft, onCancel: @escaping () -> Void,
         onApply: @escaping (MulticamCreationPlan, Int?) -> Bool, tutorialTarget: Bool = false) {
        self.draft = draft; self.onCancel = onCancel; self.onApply = onApply
        self.tutorialTarget = tutorialTarget
        _offsets = State(initialValue: Array(repeating: 0, count: draft.clips.count))
    }

    private var previewPlan: MulticamCreationPlan? {
        MulticamCreationPlan.make(clips: draft.clips, offsets: offsets)
    }

    private var timecodeOffsets: [Double]? {
        guard infos.count == draft.clips.count, let first = infos.first?.timecode else { return nil }
        var result = [0.0]
        for i in infos.indices.dropFirst() {
            guard let tc = infos[i].timecode,
                  let shift = first.offset(to: tc, referenceStart: draft.clips[0].start,
                                           otherStart: draft.clips[i].start) else { return nil }
            result.append(shift)
        }
        return result
    }

    private func unavailable(_ value: MulticamSyncMethod) -> AppString? {
        guard ready else { return .multicamChecking }
        switch value {
        case .audio:
            guard infos.count == draft.clips.count else { return .multicamChecking }
            for i in infos.indices {
                guard let audio = infos[i].audioRange else { return .multicamNoAudio }
                let clip = draft.clips[i]
                guard min(clip.end, audio.upperBound) - max(clip.start, audio.lowerBound) >= 2.1 else {
                    return .multicamShortAudio
                }
            }
            return nil
        case .timecode:
            guard infos.allSatisfy({ $0.timecode != nil }) else { return .multicamNoTimecode }
            guard let offsets = timecodeOffsets else { return .multicamTimecodeMismatch }
            guard MulticamCreationPlan.make(clips: draft.clips, offsets: offsets) != nil else {
                return .multicamNoOverlap
            }
            return nil
        case .manual: return nil
        }
    }

    private var referenceChoices: [Int] {
        guard let plan = previewPlan, infos.count == plan.angles.count else { return [] }
        return infos.indices.filter { i in
            guard let range = infos[i].audioRange else { return false }
            let angle = plan.angles[i]
            return min(angle.end, range.upperBound) - max(angle.start, range.lowerBound) > 0.01
        }
    }

    private var chosenPlan: MulticamCreationPlan? {
        method == .manual ? previewPlan : confirmedPlan
    }

    private var canApply: Bool {
        ready && analysis == nil && chosenPlan != nil && (issue == nil || issue == .multicamApplyFailed)
    }

    var body: some View {
        VStack(spacing: 0) {
            EditorWorkspaceHeader(title: AppString.p1Multicam.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) {
                    stopAnalysis(); pause(); onCancel()
                }
            } trailing: {
                EditorHeaderActionButton(.confirm, label: AppString.apply.rawValue) {
                    guard let plan = chosenPlan, canApply else { return }
                    pause()
                    if !onApply(plan, referenceChoices.contains(reference ?? -1) ? reference : nil) {
                        issue = .multicamApplyFailed
                    }
                }.disabled(!canApply)
                    .tutorialHighlight(tutorialTarget && method == .manual && canApply, priority: 5)
            }
            GeometryReader { geo in
                ScrollView {
                    if geo.size.width >= 720 && geo.size.width > geo.size.height {
                        HStack(alignment: .top, spacing: 16) {
                            monitor.frame(maxWidth: .infinity)
                            controls.frame(maxWidth: .infinity)
                        }.padding(12)
                    } else {
                        VStack(spacing: 16) { monitor; controls }.padding(12)
                    }
                }.tutorialTargetViewport()
            }
        }
        .background(AppTheme.background).foregroundStyle(AppTheme.primaryText)
        .accessibilityIdentifier("editor.multicam.workspace")
        .task { await prepare() }
        .onDisappear { stopAnalysis(); pause(); players.removeAll() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { pause(); stopAnalysis() }
        }
    }

    private var monitor: some View {
        VStack(spacing: 8) {
            if players.count == draft.clips.count {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(players.indices, id: \.self) { i in
                        VStack(spacing: 4) {
                            VideoPlayer(player: players[i]).allowsHitTesting(false)
                                .aspectRatio(16.0 / 9, contentMode: .fit)
                                .background(.black)
                            Text(AppString.p1Camera.format(Int64(i + 1))).font(.caption)
                        }
                    }
                }
            } else if issue == .multicamReadFailed {
                Text(AppString.multicamReadFailed.localized).frame(minHeight: 120)
            } else { ProgressView().frame(minHeight: 120) }
            Slider(value: Binding(get: { elapsed }, set: { seek($0) }),
                in: 0...max(0.001, (previewPlan?.duration ?? 0) - 0.05))
                .disabled(!ready || previewPlan == nil || analysis != nil)
            HStack {
                Text(verbatim: elapsed.timeLabel).monospacedDigit()
                Spacer()
                Button {
                    if playing { pause() } else { play() }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.title2).frame(width: 44, height: 44)
                }.disabled(!ready || previewPlan == nil || analysis != nil)
                Spacer()
                Text(verbatim: (previewPlan?.duration ?? 0).timeLabel).monospacedDigit()
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppString.multicamPurpose.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            ForEach(MulticamSyncMethod.allCases) { value in
                methodRow(value)
            }
            if method == .manual && ready { manualControls }
            if analysis != nil {
                ProgressView()
                Button(AppString.cancel.localized) { stopAnalysis() }.frame(minHeight: 44)
            } else if method != .manual && ready {
                Button { analyze() } label: {
                    Text(AppString.multicamAnalyze.localized).frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent)
                    .disabled(unavailable(method) != nil)
            }
            if let issue {
                Text(issue.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
            if let plan = previewPlan, ready {
                HStack {
                    Text(AppString.duration.localized)
                    Spacer()
                    Text(verbatim: draft.clips.reduce(0.0) { $0 + $1.duration }.timeLabel + " → " + plan.duration.timeLabel)
                        .monospacedDigit()
                }
                if !referenceChoices.isEmpty {
                    Picker(AppString.p1MulticamReference.localized, selection: Binding(
                        get: { reference ?? -1 }, set: { value in explicitlySilent = value == -1; reference = value == -1 ? nil : value; updateMute() })) {
                        Text(AppString.multicamNoReference.localized).tag(-1)
                        ForEach(referenceChoices, id: \.self) { i in
                            Text(AppString.p1Camera.format(Int64(i + 1))).tag(i)
                        }
                    }.pickerStyle(.menu)
                }
                Text(AppString.multicamReview.localized).font(.footnote).foregroundStyle(AppTheme.secondaryText)
            }
        }
    }

    private func methodRow(_ value: MulticamSyncMethod) -> some View {
        let unavailable = unavailable(value)
        return Button {
            stopAnalysis(); pause(); method = value; issue = nil; confirmedPlan = nil
            if value != .manual { offsets = Array(repeating: 0, count: draft.clips.count) }
            updateReference(); seek(0)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: method == value ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(method == value ? AppTheme.accent : AppTheme.secondaryText)
                VStack(alignment: .leading, spacing: 3) {
                    Text(value.title.localized).font(.subheadline.weight(.semibold))
                    if let unavailable { Text(unavailable.localized).font(.caption).foregroundStyle(AppTheme.secondaryText) }
                    else if value == .audio { Text(AppString.multicamAudioHint.localized).font(.caption).foregroundStyle(AppTheme.secondaryText) }
                    else if value == .manual { Text(AppString.multicamManualHint.localized).font(.caption).foregroundStyle(AppTheme.secondaryText) }
                }
                Spacer(minLength: 0)
            }.padding(8).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(unavailable != nil || analysis != nil)
            .accessibilityAddTraits(method == value ? .isSelected : [])
            .tutorialHighlight(tutorialTarget && value == .manual && method != .manual && unavailable == nil && analysis == nil, priority: 10)
    }

    private var manualControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AppString.p1AlignmentHint.localized).font(.footnote)
            EditorResetRow { offsets = Array(repeating: 0, count: draft.clips.count); changedOffsets() }
            ForEach(draft.clips.indices, id: \.self) { i in
                if i > 0 {
                    EditorLayerValueSlider(title: AppString.p1Camera.format(Int64(i + 1)),
                        value: offsets[i], range: -30...30, step: 0.001, format: "%+.3f", resetValue: 0) {
                            offsets[i] = $0; changedOffsets()
                        }
                        .tutorialHighlight(tutorialTarget && i == 1, priority: 10)
                    HStack {
                        Spacer()
                        Button { offsets[i] = max(-30, offsets[i] - 0.001); changedOffsets() } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44)
                        }.accessibilityLabel(AppString.p1SyncManual.localized + " −0.001")
                        Button { offsets[i] = min(30, offsets[i] + 0.001); changedOffsets() } label: {
                            Image(systemName: "plus.circle").frame(width: 44, height: 44)
                        }.accessibilityLabel(AppString.p1SyncManual.localized + " +0.001")
                    }.buttonStyle(.plain)
                } else { Text(AppString.p1Camera.format(1)).font(.caption) }
                if waveformDisplayEnabled, infos.indices.contains(i), infos[i].audioRange != nil {
                    let plan = previewPlan
                    let sourceStart = plan?.angles[i].start ?? draft.clips[i].start
                    let length = plan?.duration ?? draft.clips[i].duration
                    AudioWaveformView(url: draft.urls[i], sourceStart: sourceStart,
                        sourceLength: length, progress: elapsed / max(0.001, length),
                        showsStatus: true).frame(height: 42)
                }
            }
        }
    }

    private func changedOffsets() {
        confirmedPlan = nil; issue = previewPlan == nil ? .multicamNoOverlap : nil
        updateReference(); seek(0)
    }

    private func updateReference() {
        if explicitlySilent { reference = nil }
        else if !referenceChoices.contains(reference ?? -1) { reference = referenceChoices.first }
        updateMute()
    }

    private func updateMute() {
        for i in players.indices { players[i].isMuted = i != reference }
    }

    private func pause() {
        players.forEach { $0.pause() }; playing = false
    }

    private func seek(_ value: Double) {
        pause()
        guard let plan = previewPlan else {
            elapsed = 0
            for i in players.indices { players[i].seek(to: CMTime(seconds: draft.clips[i].start, preferredTimescale: 60000)) }
            return
        }
        elapsed = max(0, min(value, plan.duration - 0.05))
        for i in players.indices where plan.angles.indices.contains(i) {
            players[i].seek(to: CMTime(seconds: plan.angles[i].start + elapsed, preferredTimescale: 60000),
                toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func play() {
        guard ready, let plan = previewPlan else { return }
        if elapsed >= plan.duration - 0.1 { seek(0) }
        let clock = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 1, timescale: 3)
        for i in players.indices {
            players[i].setRate(1, time: CMTime(seconds: plan.angles[i].start + elapsed,
                preferredTimescale: 60000), atHostTime: clock)
        }
        playing = true
    }

    private func prepare() async {
        guard draft.clips.count == draft.urls.count else { issue = .multicamReadFailed; return }
        do {
            var result: [MulticamSourceInfo] = []
            for url in draft.urls {
                try Task.checkCancellation()
                let asset = AVURLAsset(url: url)
                guard !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                    issue = .multicamReadFailed; return
                }
                var audioRange: Range<Double>?
                if let track = try await asset.loadTracks(withMediaType: .audio).first,
                   let range = try? await track.load(.timeRange),
                   range.start.seconds.isFinite, range.end.seconds.isFinite, range.end.seconds > range.start.seconds {
                    audioRange = range.start.seconds..<range.end.seconds
                }
                result.append(MulticamSourceInfo(audioRange: audioRange, timecode: try? await MulticamTimecode.read(url: url)))
            }
            try Task.checkCancellation()
            infos = result
            players = draft.urls.map { url in
                let player = AVPlayer(url: url)
                player.actionAtItemEnd = .pause
                player.automaticallyWaitsToMinimizeStalling = false
                player.isMuted = true
                return player
            }
            defer { pause() }
            for _ in 0..<150 {
                try Task.checkCancellation()
                if players.contains(where: { $0.currentItem?.status == .failed }) { break }
                if players.allSatisfy({ $0.currentItem?.status == .readyToPlay }) {
                    ready = true; break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard ready else { issue = .multicamReadFailed; return }
            method = unavailable(.audio) == nil ? .audio : unavailable(.timecode) == nil ? .timecode : .manual
            updateReference(); seek(0)
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(50))
                if playing, let plan = previewPlan, let player = players.first {
                    let current = player.currentTime().seconds - plan.angles[0].start
                    if current.isFinite, current >= elapsed { elapsed = min(current, max(0, plan.duration - 0.05)) }
                    if elapsed >= plan.duration - 0.05 { pause() }
                }
            }
        } catch is CancellationError { return }
        catch { issue = .multicamReadFailed }
    }

    private func stopAnalysis() {
        generation = UUID(); analysis?.cancel(); analysis = nil
    }

    private func analyze() {
        guard ready, unavailable(method) == nil, method != .manual else { return }
        stopAnalysis(); pause(); confirmedPlan = nil; issue = nil
        let token = generation, selectedMethod = method, clips = draft.clips, urls = draft.urls
        let codes = timecodeOffsets
        analysis = Task { @MainActor in
            defer { if generation == token { analysis = nil } }
            do {
                var result: [Double]
                if selectedMethod == .timecode {
                    guard let codes else { issue = .multicamTimecodeMismatch; return }
                    result = codes
                } else {
                    let worker = Task.detached(priority: .userInitiated) {
                        try await Self.audioOffsets(clips: clips, urls: urls)
                    }
                    result = try await withTaskCancellationHandler(operation: { try await worker.value },
                        onCancel: { worker.cancel() })
                }
                guard !Task.isCancelled, generation == token else { return }
                guard let plan = MulticamCreationPlan.make(clips: clips, offsets: result) else {
                    issue = .multicamNoOverlap; return
                }
                offsets = result; confirmedPlan = plan
                updateReference(); seek(0)
            } catch {
                guard !Task.isCancelled, generation == token else { return }
                issue = .multicamAudioMismatch
            }
        }
    }

    // 공통 음성이 일치하지 않는다면 임의 오프셋으로 확정하지 않습니다.
    nonisolated static func audioOffsets(clips: [EditClip], urls: [URL]) async throws -> [Double] {
        var waves: [AudioWaveform] = [], samples: [MulticamPCM] = []
        for (i, clip) in clips.enumerated() {
            try Task.checkCancellation()
            let end = min(clip.end, clip.start + 30)
            waves.append(try await AudioWaveform.read(url: urls[i], bins: max(100, Int((end - clip.start) * 100)),
                sourceRange: clip.start..<end))
            samples.append(try await MulticamPCM.read(url: urls[i], range: clip.start..<end))
        }
        var result = [0.0]
        for i in clips.indices.dropFirst() {
            try Task.checkCancellation()
            guard let coarse = MulticamAudioSync.offset(reference: waves[0], other: waves[i]),
                  let offset = MulticamPCM.refine(reference: samples[0], other: samples[i], coarse: coarse) else {
                throw AdvancedMediaError.multicamSync
            }
            result.append(offset)
        }
        return result
    }
}
