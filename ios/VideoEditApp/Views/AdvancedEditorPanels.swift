import SwiftUI
import UIKit
import AVKit
import AVFoundation

// 검토 구간 및 키프레임 확대는 원본 시간을 변경하지 않습니다.
enum EditorReviewUXMath {
    static func playbackRange(start: Double, end: Double?, duration: Double) -> ClosedRange<Double>? {
        guard start.isFinite, duration.isFinite, duration > 0, end?.isFinite != false else { return nil }
        let lower = min(max(0, start), max(0, duration - 0.001))
        return lower...min(duration, max(lower + 0.001, end ?? duration))
    }
    static func motionWindow(full: ClosedRange<Double>, center: Double, zoom: Double) -> ClosedRange<Double> {
        let scale = zoom.isFinite ? min(16, max(1, zoom)) : 1
        let span = max(0, (full.upperBound - full.lowerBound) / scale)
        let cursor = center.isFinite ? center : full.lowerBound
        let lower = min(max(full.lowerBound, cursor - span / 2), max(full.lowerBound, full.upperBound - span))
        return lower...max(lower, min(full.upperBound, lower + span))
    }
}

// 검토용 합성은 기존 편집기 플레이어와 분리합니다. 구간 재생/탐색은 프로젝트·Undo에 영향이 없습니다.
@MainActor
final class EditorReviewPlayback: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var time = 0.0
    @Published private(set) var ready = false
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var seeking = false
    @Published private(set) var failure: String?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var errorObserver: NSObjectProtocol?
    private var generation = UUID()
    private var seekGeneration = UUID()
    private var segmentEnd: Double?
    private var duration = 0.0

    func load(project: EditProject, library: ProjectLibrary) async {
        stop()
        let token = UUID(); generation = token
        loading = true; failure = nil; duration = project.duration
        defer { if generation == token { loading = false } }
        do {
            let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480,
                includeOverlays: true)
            try Task.checkCancellation()
            guard generation == token else { return }
            let item = AVPlayerItem(asset: result.composition)
            item.videoComposition = result.videoComposition
            item.audioMix = result.audioMix.inputParameters.isEmpty ? nil : result.audioMix
            item.preferredForwardBufferDuration = 1
            player.replaceCurrentItem(with: item)
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.08, preferredTimescale: 600), queue: .main) { [weak self] value in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, !self.seeking else { return }
                    let seconds = value.seconds
                    guard seconds.isFinite else { return }
                    self.time = min(self.duration, max(0, seconds))
                    if let end = self.segmentEnd, seconds >= end - 0.001 { self.pause() }
                }
            }
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, !self.seeking else { return }
                    self.pause()
                }
            }
            errorObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item, queue: .main) { [weak self] notification in
                let detail = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error) ?? item.error
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    let message = compositionErrorDetails(detail ?? URLError(.cannotDecodeContentData))
                    self.stop(); self.failure = message
                }
            }
            // 실제 재생 가능 상태까지 대기하고 오류를 안내합니다.
            for _ in 0..<150 {
                try Task.checkCancellation()
                guard generation == token else { return }
                if item.status == .readyToPlay { ready = true; return }
                if item.status == .failed { throw item.error ?? CompositionError.missingMedia(project.name) }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw URLError(.timedOut)
        } catch is CancellationError { }
        catch {
            guard generation == token else { return }
            stop(); failure = compositionErrorDetails(error); loading = false
        }
    }

    func pause() { seekGeneration = UUID(); seeking = false; player.currentItem?.cancelPendingSeeks(); player.pause(); player.currentItem?.forwardPlaybackEndTime = .invalid; playing = false; segmentEnd = nil }
    func seek(_ seconds: Double, playUntil end: Double? = nil, autoplay: Bool = false) {
        guard ready, !loading, let range = EditorReviewUXMath.playbackRange(start: seconds, end: end, duration: duration) else { return }
        pause()
        let target = range.lowerBound
        time = target
        segmentEnd = end.map { _ in range.upperBound }
        if let segmentEnd { player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: segmentEnd, preferredTimescale: 600) }
        player.currentItem?.cancelPendingSeeks()
        let token = generation
        let seekToken = UUID(); seekGeneration = seekToken; seeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, self.seekGeneration == seekToken else { return }
                self.seeking = false
                if done && autoplay { self.player.play(); self.playing = true }
            }
        }
    }
    func toggle() {
        guard ready, !loading, !seeking else { return }
        if playing { pause() }
        else if time >= duration - 0.05 { seek(0, autoplay: true) }
        else { player.play(); playing = true }
    }
    func stop() {
        generation = UUID(); pause()
        if let observer { player.removeTimeObserver(observer); self.observer = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver); self.errorObserver = nil }
        player.replaceCurrentItem(with: nil); ready = false; loading = false; time = 0
    }
}

struct EditorReviewPreview: View {
    let project: EditProject
    let library: ProjectLibrary
    @ObservedObject var playback: EditorReviewPlayback
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var retry = 0
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Color.black
                if playback.ready { EditorPlayerView(player: playback.player).allowsHitTesting(false) }
                if playback.loading { ProgressView(AppString.loadingVideoFrame.localized).tint(.white).foregroundStyle(.white) }
                if let failure = playback.failure {
                    VStack(spacing: 6) {
                        Text(verbatim: failure).font(.caption).foregroundStyle(.white).lineLimit(3)
                        Button(AppString.retry.localized) { retry += 1 }.buttonStyle(.borderedProminent)
                    }.padding(8)
                }
            }.frame(height: verticalSizeClass == .compact ? 72 : 150).clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel(AppString.previewBeforeApplying.localized)
            HStack(spacing: 8) {
                Button { playback.toggle() } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(playback.playing ? AppString.pause_4f51c0.localized : AppString.play.localized)
                Slider(value: Binding(get: { playback.time }, set: { playback.seek($0) }), in: 0...max(0.01, project.duration))
                    .tint(AppTheme.accent).accessibilityLabel(AppString.time.localized)
                Text(verbatim: playback.time.timeLabel).font(.caption.monospacedDigit())
            }.disabled(!playback.ready || playback.loading)
        }.padding(8).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .task(id: retry) { await playback.load(project: project, library: library) }
            .onDisappear { playback.stop() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { playback.pause() } }
    }
}


// 수치 조절 패널 공통 컨트롤: 동일한 값 표시, 색상, 간격, 터치 영역을 사용합니다.
struct EditorLayerValueSlider: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double?
    let format: String
    var multiplier: Double = 1
    var resetValue: Double? = nil
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onCommit: ((Double) -> Void)? = nil
    let change: (Double) -> Void

    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: EditorInlinePanelMetrics.buttonSpacing) {
            HStack {
                Text(FrameLocalization.text(title)).font(.system(size: 13, weight: .medium))
                Spacer()
                if let resetValue {
                    EditorNumericValueButton(label: title, value: value, range: range, format: format,
                        multiplier: multiplier, resetValue: resetValue, onChange: onCommit ?? change)
                } else {
                    Text(FrameLocalization.format(format, value * multiplier))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                }
            }
            let binding = Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: change)
            Group {
                if let step { Slider(value: binding, in: range, step: step, onEditingChanged: onEditingChanged) }
                else { Slider(value: binding, in: range, onEditingChanged: onEditingChanged) }
            }.tint(AppTheme.accent).frame(minHeight: EditorInlinePanelMetrics.touchHeight).accessibilityLabel(Text(FrameLocalization.text(title)))
        }
    }
}

struct AdvancedVisualControls: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Binding var draft: AdvancedVisualDraft
    @Binding var tab: AdvancedVisualTab
    var time: Double = 0
    var resetOnly = false
    var tutorialSpeedTarget = false
    let selectAnimation: (ClipAnimationPreset) -> Void

    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            if resetOnly { resetControls }
            else {
                switch tab {
                case .mask: maskControls
                case .chroma: chromaControls
                case .cutout: cutoutControls
                case .blend: blendControls
                case .animation: animationControls
                case .scale, .rotation, .position, .opacity, .volume, .speed: layerAdjustmentControls
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(AppTheme.primaryText)
    }

    @ViewBuilder
    private var resetControls: some View {
        switch tab {
        case .scale: EditorResetRow { draft.setAdjustmentScale(1, at: time) }
        case .rotation:
            if draft.layer != nil { EditorResetRow { draft.layer?.setRotation(0, at: time) } }
        case .position: EditorResetRow { draft.resetAdjustmentPosition(at: time) }
        case .opacity: EditorResetRow { draft.setAdjustmentOpacity(1, at: time) }
        case .volume: EditorResetRow { draft.clip.volume = draft.layer == nil ? 1 : 0 }
        case .speed: EditorResetRow { draft.setLayerSpeed(1) }
        case .mask:
            if draft.mask.shape != "none" {
                EditorResetRow(title: AppString.resetPositionAndScale.rawValue) {
                    var value = AdvancedMask(); value.shape = draft.mask.shape; draft.mask = value
                }
            }
        default: EmptyView()
        }
    }

    // 영상 레이어의 수치 조절은 마스크/합성과 같은 편집 워크스페이스를 사용합니다.
    @ViewBuilder
    private var layerAdjustmentControls: some View {
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            switch tab {
            case .scale:
                let value = draft.adjustmentScale(at: time)
                let range: ClosedRange<Double> = draft.layer == nil ? 0.25...4 : 0.4...3
                layerSlider(AppString.scale.rawValue, value: value, range: range, step: 0.01, format: "%.0f%%", multiplier: 100) {
                    draft.setAdjustmentScale($0, at: time)
                }
                layerPresets([0.5, 1, 1.5, 2, 3], value: value, format: "%.0f%%", multiplier: 100) {
                    draft.setAdjustmentScale($0, at: time)
                }

            case .rotation:
                if let layer = draft.layer {
                    let rotation = layer.rotation(at: time)
                    let original = draft.originalLayer?.rotation(at: time) ?? 0
                    let range = min(-360.0, original - 180)...max(360.0, original + 180)
                    layerSlider(AppString.rotate.rawValue, value: rotation, range: range, step: 1, format: "%.0f°") {
                        draft.layer?.setRotation($0, at: time)
                    }
                    HStack {
                        Button("−90°") { draft.layer?.setRotation(max(range.lowerBound, rotation - 90), at: time) }
                        Spacer()
                        Button("+90°") { draft.layer?.setRotation(min(range.upperBound, rotation + 90), at: time) }
                    }.buttonStyle(.bordered)

                }
            case .position:
                let point = draft.adjustmentPosition(at: time)
                Text(AppString.center0RelativeToCanvasWidthHeightCanMoveOutsideCanvas.localized)
                    .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                EditorLayerValueSlider(title: AppString.horizontalPosition.rawValue, value: EditorPositionCoordinates.offset(point.x), range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) {
                    let current = draft.adjustmentPosition(at: time)
                    draft.setAdjustmentPosition(CGPoint(x: EditorPositionCoordinates.stored($0), y: current.y), at: time)
                }
                EditorLayerValueSlider(title: AppString.verticalPosition.rawValue, value: EditorPositionCoordinates.offset(point.y), range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) {
                    let current = draft.adjustmentPosition(at: time)
                    draft.setAdjustmentPosition(CGPoint(x: current.x, y: EditorPositionCoordinates.stored($0)), at: time)
                }
                Button(AppString.moveToCenter.localized) { draft.setAdjustmentPosition(CGPoint(x: 0.5, y: 0.5), at: time) }.buttonStyle(.bordered)

            case .opacity:
                let value = draft.adjustmentOpacity(at: time)
                layerSlider(AppString.opacity.rawValue, value: value, range: 0...1, step: 0.01, format: "%.0f%%", multiplier: 100) {
                    draft.setAdjustmentOpacity($0, at: time)
                }
                layerPresets([0.25, 0.5, 0.75, 1], value: value, format: "%.0f%%", multiplier: 100) {
                    draft.setAdjustmentOpacity($0, at: time)
                }

            case .volume:
                layerSlider(AppString.volume.rawValue, value: draft.adjustmentVolume, range: 0...1, step: 0.01, format: "%.0f%%", multiplier: 100) {
                    draft.clip.volume = Float($0)
                }
                layerPresets([0, 0.25, 0.5, 1], value: draft.adjustmentVolume, format: "%.0f%%", multiplier: 100) {
                    draft.clip.volume = Float($0)
                }
                if draft.layer != nil {
                    AllClipsScopeButton(isOn: draft.allLayerVolumes, title: AppString.applyToAllVideoLayers.rawValue) { draft.allLayerVolumes.toggle() }
                }

            case .speed:
                EditorRateControls(rate: draft.clip.speed, range: 0.25...2, presets: [0.25, 0.5, 1, 1.5, 2],
                    tutorialRateTarget: tutorialSpeedTarget) { draft.setLayerSpeed($0) }

            default:
                EmptyView()
            }
        }
    }

    private func layerSlider(_ title: String, value: Double, range: ClosedRange<Double>, step: Double,
                             format: String, multiplier: Double = 1, change: @escaping (Double) -> Void) -> some View {
        EditorLayerValueSlider(title: title, value: value, range: range, step: step,
                               format: format, multiplier: multiplier, change: change)
    }

    private func layerPresets(_ values: [Double], value: Double, format: String, multiplier: Double = 1,
                              change: @escaping (Double) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(62)), spacing: EditorInlinePanelMetrics.buttonSpacing)], spacing: EditorInlinePanelMetrics.buttonSpacing) {
            ForEach(values, id: \.self) { preset in
                let active = abs(value - preset) < 0.005
                Button { change(preset) } label: {
                    Text(FrameLocalization.format(format, preset * multiplier))
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(active ? AppTheme.accentForeground : AppTheme.primaryText)
                        .background(active ? AppTheme.accent : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private var maskControls: some View {
        VStack(alignment:.leading,spacing:10) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
                ForEach(AdvancedMask.shapes.indices,id:\.self) { index in
                    let shape = AdvancedMask.shapes[index]
                    choice(shape.1,icon:shape.2,selected:draft.mask.shape == shape.0) {
                        var value = draft.mask; value.shape = shape.0; draft.mask = value
                    }
                }
            }
            if draft.mask.shape != "none" {
                valueSlider(AppString.scale.rawValue,value:maskBinding(\.scale),range:0.1...1)
                valueSlider(AppString.horizontalPosition.rawValue,value:maskBinding(\.x),range:0...1)
                valueSlider(AppString.verticalPosition.rawValue,value:maskBinding(\.y),range:0...1)
                valueSlider(AppString.softenEdges.rawValue,value:maskBinding(\.feather),range:0...0.2)
                Toggle(AppString.invertMask.localized,isOn:Binding(get:{draft.mask.inverted},set:{ var v=draft.mask;v.inverted=$0;draft.mask=v }))
                    .tint(AppTheme.accent).font(.system(size:13,weight:.medium))
            }
        }
    }

    private func maskBinding(_ keyPath: WritableKeyPath<AdvancedMask,Double>) -> Binding<Double> {
        Binding(get:{draft.mask[keyPath:keyPath]},set:{ var value=draft.mask;value[keyPath:keyPath]=$0;draft.mask=value })
    }
    private func chromaBinding(_ keyPath: WritableKeyPath<AdvancedChroma,Double>) -> Binding<Double> {
        Binding(get:{draft.chroma[keyPath:keyPath]},set:{ var value=draft.chroma;value[keyPath:keyPath]=$0;draft.chroma=value })
    }
    private var chromaControls: some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle(AppString.enableChromaKey.localized,isOn:Binding(get:{draft.chromaEnabled},set:{ enabled in
                if enabled { let current = draft.chroma; draft.chroma = current } else { draft.disableChroma() }
            })).tint(AppTheme.accent).font(.system(size:13,weight:.semibold))
            if draft.chromaEnabled {
                HStack(spacing:10) {
                    chromaSwatch(.green,r:0,g:1,b:0)
                    chromaSwatch(.blue,r:0,g:0,b:1)
                    chromaSwatch(.red,r:1,g:0,b:0)
                    Spacer()
                    ColorPicker(AppString.custom.localized,selection:Binding(get:{
                        let key=draft.chroma
                        return Color(red:key.red,green:key.green,blue:key.blue)
                    },set:{ color in
                        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
                        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else { return }
                        var key=draft.chroma;key.red=Double(r);key.green=Double(g);key.blue=Double(b);draft.chroma=key
                    }),supportsOpacity:false).font(.system(size:12))
                }
                valueSlider(AppString.colorTolerance.rawValue,value:chromaBinding(\.tolerance),range:0.01...0.8)
                valueSlider(AppString.edge.rawValue,value:chromaBinding(\.softness),range:0.005...0.5)
                valueSlider(AppString.spillSuppression.rawValue,value:chromaBinding(\.spill),range:0...1)
            }
        }
    }
    private func chromaSwatch(_ color:Color,r:Double,g:Double,b:Double) -> some View {
        let selected = abs(draft.chroma.red-r)+abs(draft.chroma.green-g)+abs(draft.chroma.blue-b) < 0.04
        return Button {
            var key=draft.chroma;key.red=r;key.green=g;key.blue=b;draft.chroma=key
        } label:{
            Circle().fill(color).frame(width:36,height:36)
                .overlay(Circle().strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText.opacity(0.5),lineWidth:selected ? 3 : 1))
        }.buttonStyle(.plain).accessibilityLabel(r==1 ? AppString.red_312153.localized : g==1 ? AppString.green_31824f.localized : AppString.blue_53ca6b.localized)
    }

    private var cutoutControls: some View {
        VStack(alignment:.leading,spacing:10) {
            choice(AppString.turnOff.rawValue,icon:"nosign",selected:draft.clip.automaticCutout == nil) { draft.clip.automaticCutout=nil }
            choice(AppString.autoPersonCutout.rawValue,icon:"person.crop.rectangle",selected:draft.clip.automaticCutout=="person") { draft.clip.automaticCutout="person" }
            choice(AppString.autoSubjectCutout.rawValue,icon:"viewfinder",selected:draft.clip.automaticCutout=="foreground") { draft.clip.automaticCutout="foreground" }
            Text(AppString.onDeviceVideoAnalysisRemovesTheBackgroundResultsDependOnSubj_d8548c.localized)
                .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var blendControls: some View {
        VStack(alignment:.leading,spacing:10) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
                ForEach(AdvancedBlendMode.options.indices,id:\.self) { i in
                    let mode=AdvancedBlendMode.options[i]
                    choice(mode.1,icon:"square.on.square",selected:(draft.layer?.blendMode ?? "normal")==mode.0) {
                        draft.layer?.blendMode = mode.0=="normal" ? nil : mode.0
                    }
                }
            }
        }
    }

    @AppStorage(EditorRecentUsage.key) private var animationRecentUsageData = Data()

    private var animationControls: some View {
        let sections = ClipAnimationPreset.menuSections(isLayer: draft.originalLayer != nil)
        let recent = EditorRecentUsage.ordered(sections.flatMap { $0.1 },
            ids: EditorRecentUsage.ids(.clipAnimation, in: animationRecentUsageData), id: \.rawValue)
        let recentIDs = Set(recent.map(\.rawValue))
        let remaining = sections.map { ($0.0, $0.1.filter { !recentIDs.contains($0.rawValue) }) }.filter { !$0.1.isEmpty }
        return
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Text(AppString.animatesSizePositionAndOpacityOfTheSelectedVideoItselfUnlike_4c5802.localized)
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            Text(AppString.applyingThisPresetReplacesExistingKeyframesForTheClip.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            EditorAnimationChoiceTile(title: AppString.none.rawValue, icon: "slash.circle", selected: draft.animationPreset == ClipAnimationPreset.none) {
                selectAnimation(.none)
            }
            ForEach((recent.isEmpty ? [] : [(AppString.recentlyUsed.rawValue, recent)]) + remaining, id: \.0) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppString.valueValueTypes.format( FrameLocalization.text(section.0), Int64(section.1.count)))
                        .font(.system(size: 12, weight: .semibold))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(section.1) { item in
                                EditorAnimationChoiceTile(title: item.menuTitle, icon: "sparkles", selected: draft.animationPreset == item) { selectAnimation(item) }
                            }
                        }
                    }
                }
            }
            if let animation = draft.animationPreset, animation.usesLength {
                let maximum = min(3, draft.clip.duration)
                if maximum > 0.2 {
                    EditorLayerValueSlider(title: AppString.animationDuration.rawValue, value: min(maximum, draft.animationSeconds),
                        range: 0.2...maximum, step: 0.05, format: AppString.valueS_ea3f2f.rawValue, resetValue: min(0.8, maximum)) {
                        draft.animate(animation, seconds: $0)
                    }
                } else {
                    Text(AppString.valueS_ea3f2f.format( maximum)).foregroundStyle(AppTheme.accent).monospacedDigit()
                }
            }
            Text(AppString.playsAutomaticallyOnSelectionUntilYouStopOrTheProjectEndsPre_2d153d.localized)
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            if draft.originalLayer == nil {
                Text(AppString.startsUpTo2SecondsBeforeThePreviousClipEndsForEntranceEffect_d11fa7.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
        }
    }

    private func valueSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        EditorLayerValueSlider(title: title, value: value.wrappedValue, range: range, step: 0.005,
                               format: "%.0f%%", multiplier: 100) { value.wrappedValue = $0 }
    }

    private func choice(_ title:String,icon:String,selected:Bool,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(spacing:5) {
                Image(systemName:icon).font(.system(size:18,weight:.medium))
                Text(FrameLocalization.text(title)).font(.system(size:11,weight:.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth:.infinity).frame(height:54)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .background(selected ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AdvancedTimeRequest: Identifiable {
    let id=UUID()
    let clip:EditClip
    let action:AdvancedTimeAction
    let localTime:Double
    var compound: CompoundEditScope? = nil
    var reverseRetry: ReverseVideoSettings? = nil
    var reverseRetryMessage: String? = nil
    var reverseTooLong: Bool { compound?.members.contains { $0.duration > 30.0001 } ?? (clip.duration > 30.0001) }
}
enum AdvancedTimeChoice {
    case curve(SpeedCurve), reverse(ReverseVideoSettings), freeze(Double)
}

struct AdvancedTimePanel: View {
    @Environment(\.locale) private var frameDisplayLocale
    let request:AdvancedTimeRequest
    let apply:(AdvancedTimeChoice)->Void
    let tutorialCurveTarget: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var curve:SpeedCurve
    @State private var freezeDuration=2.0
    @State private var selectedPoint=2
    @State private var reverseSettings = ReverseVideoSettings()
    init(request:AdvancedTimeRequest,tutorialCurveTarget: Bool = false,apply:@escaping (AdvancedTimeChoice)->Void) {
        self.request=request;self.apply=apply;self.tutorialCurveTarget=tutorialCurveTarget
        _curve=State(initialValue:SpeedCurve(rates:Array(repeating:min(4,max(0.25,request.clip.speed)),count:5)))
        _reverseSettings = State(initialValue: request.reverseRetry ?? ReverseVideoSettings())
    }
    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    switch request.action {
                    case .curve: curveControls
                    case .reverse:
                        info("arrow.uturn.backward",AppString.playsTheVideoBackward.rawValue,
                             AppString.supportsUpTo30SecondsPerSegmentReversedVideoOriginalAudioIsM_80c671.rawValue)
                        if let message = request.reverseRetryMessage {
                            Text(FrameLocalization.text(message)).font(.caption).foregroundStyle(.orange)
                        }
                        Text(AppString.resolution.localized).font(.subheadline)
                        Picker(AppString.resolution.localized, selection: $reverseSettings.quality) {
                            Text(AppString.original.localized).tag(Optional<ExportQuality>.none)
                            ForEach(ExportQuality.allCases) { quality in Text(FrameLocalization.text(quality.title)).tag(Optional(quality)) }
                        }.pickerStyle(.menu)
                        Text(AppString.frameRate.localized).font(.subheadline)
                        Picker(AppString.frameRate.localized, selection: $reverseSettings.frameRate) {
                            ForEach(ReverseVideoSettings.frameRates, id: \.self) { fps in
                                Text(verbatim: fps == 0 ? AppString.original.localized : "\(fps) fps").tag(fps)
                            }
                        }.pickerStyle(.menu)
                        if request.reverseTooLong { Text(AppString.splitIntoSectionsOfNoMoreThan30SecondsAndTryAgain.localized).foregroundStyle(.orange).font(.footnote) }
                    case .freeze:
                        info("snowflake",AppString.insertsTheCurrentPlaybackFrameAsAStillVideo.rawValue,
                             AppString.noOriginalAudioIsAddedToTheFreezeSegmentFollowingEditsMoveBy_1d3e6c.rawValue)
                        HStack { Text(AppString.freezeDuration.localized);Spacer();Text(AppString.valueS_8dc5c1.format(freezeDuration)).foregroundStyle(AppTheme.accent) }
                        Slider(value:$freezeDuration,in:0.5...10,step:0.5).tint(AppTheme.accent)
                        HStack {
                            ForEach([1.0,2,3,5,10],id:\.self) { seconds in
                                Button(AppString.valueS_b61c48.format( String(describing: Int(seconds)))) {freezeDuration=seconds}
                                    .font(.caption).buttonStyle(.bordered).tint(freezeDuration==seconds ? AppTheme.accent : AppTheme.secondaryText)
                            }
                        }
                    }
                    Text(AppString.confirmationCreatesANewEditedVideoWhilePreservingTheOriginal_38e7ef.localized)
                        .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
                }.padding(16)
            }.tutorialTargetViewport().background(AppTheme.background)
                .navigationTitle(Text(request.action.titleKey.localized)).navigationBarTitleDisplayMode(.inline)
                .onAppear {
                    #if DEBUG && targetEnvironment(simulator)
                    if let session = StoreScreenshotSession.current, session.scene == .speed, request.action == .curve {
                        // 실제 UI 프리셋과 같은 값, 속도 처리 완료가 아닌 편집 초안 화면.
                        curve.rates = SpeedCurve.presets[1].1
                        session.ready(.speed)
                    }
                    #endif
                }
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { EditorHeaderActionButton(.cancel, label: AppString.cancelTimeEditing.rawValue) { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        EditorHeaderActionButton(.confirm, label: AppString.valueEditingComplete.format( request.action.titleKey.localized)) {
                            switch request.action {
                            case .curve: apply(.curve(curve))
                            case .reverse: apply(.reverse(reverseSettings))
                            case .freeze: apply(.freeze(freezeDuration))
                            }
                        }.disabled(request.action == .reverse && request.reverseTooLong)
                    }
                }
        }
    }

    private var curveControls: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(AppString.estimatedDuration.localized).font(.system(size:12,weight:.medium))
                Spacer()
                Text(AppString.valueSValueS.format(request.clip.duration,curve.duration(from:request.clip.start,to:request.clip.end)))
                    .font(.system(size:14,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
            }
            curveGraph.frame(height:200).tutorialHighlight(tutorialCurveTarget, priority: 10)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(SpeedCurve.presets.indices,id:\.self) { index in
                        let preset=SpeedCurve.presets[index]
                        Button(FrameLocalization.text(preset.0)){ curve.rates=preset.1 }
                            .font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                    }
                }
            }
            HStack { Text(AppString.controlPointValue5.format( Int64(selectedPoint + 1)));Spacer();Text(verbatim: String(format:"%.2f×",curve.rates[selectedPoint])).foregroundStyle(AppTheme.accent) }
                .font(.system(size:13,weight:.semibold))
            Slider(value:Binding(get:{curve.rates[selectedPoint]},set:{curve.rates[selectedPoint]=$0}),in:0.25...4,step:0.05)
                .tint(AppTheme.accent)
            Text(AppString.dragGraphPointsUpOrDownToChangeTheSpeedOfEachSegment.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }
    private var curveGraph: some View {
        GeometryReader { geo in
            let width=max(1,geo.size.width-38),height=max(1,geo.size.height-38)
            let plot=CGRect(x:19,y:19,width:width,height:height)
            ZStack(alignment:.topLeading) {
                RoundedRectangle(cornerRadius:12).fill(AppTheme.elevated)
                Path { path in
                    for speed in [0.25,1,2,3,4] {
                        let y=plot.minY+CGFloat((4-speed)/3.75)*plot.height
                        path.move(to:CGPoint(x:plot.minX,y:y));path.addLine(to:CGPoint(x:plot.maxX,y:y))
                    }
                }.stroke(AppTheme.secondaryText.opacity(0.25),style:StrokeStyle(lineWidth:1,dash:[3,4]))
                Path { path in
                    for i in 0...100 {
                        let fraction=Double(i)/100
                        let point=CGPoint(x:plot.minX+CGFloat(fraction)*plot.width,y:plot.minY+CGFloat((4-curve.rate(at:fraction))/3.75)*plot.height)
                        if i==0 {path.move(to:point)} else {path.addLine(to:point)}
                    }
                }.stroke(AppTheme.accent,style:StrokeStyle(lineWidth:3,lineCap:.round))
                ForEach(0..<5) { index in
                    Circle().fill(index==selectedPoint ? AppTheme.accent : .white).frame(width:16,height:16)
                        .overlay(Circle().strokeBorder(AppTheme.accent,lineWidth:2))
                        .frame(width:38,height:38).contentShape(Rectangle())
                        .position(x:plot.minX+CGFloat(index)/4*plot.width,
                                  y:plot.minY+CGFloat((4-curve.rates[index])/3.75)*plot.height)
                        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("speedCurvePlot")).onChanged { value in
                            selectedPoint=index
                            let y=min(1,max(0,Double((value.location.y-plot.minY)/plot.height)))
                            curve.rates[index]=min(4,max(0.25,((4-y*3.75)*20).rounded()/20))
                        })
                }
            }.coordinateSpace(name:"speedCurvePlot")
        }
    }
    private func info(_ icon:String,_ title:String,_ detail:String)->some View {
        VStack(alignment:.leading,spacing:12) {
            Image(systemName:icon).font(.system(size:30)).foregroundStyle(AppTheme.accent)
            Text(FrameLocalization.text(title)).font(.headline)
            Text(FrameLocalization.text(detail)).font(.subheadline).foregroundStyle(AppTheme.secondaryText)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:14))
    }
}

// 동일한 템플릿 카드를 시작, 적용, 기본값 설정, 사용자 관리에서 공유합니다.
enum TemplatePanelMode: Equatable { case create, editor, defaults, manage }

struct TemplateSelection {
    let id: String
    let choice: ProjectTemplateChoice?
    let addTitle: Bool
    let remember: Bool
}

struct EditingTemplatesPanel: View {
    @Environment(\.locale) private var frameDisplayLocale
    let mode: TemplatePanelMode
    let project: EditProject?
    let sourceClipID: UUID?
    let complete: (TemplateSelection) -> Void
    private let sharedBrowseMemory: Binding<EditorBrowseMemory>?
    @State private var localBrowseMemory = EditorBrowseMemory()
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ProjectLibrary
    @AppStorage(EditorRecentUsage.key) private var templateRecentUsageData = Data()
    @AppStorage(ProjectTemplateChoice.userTemplatesKey) private var userData = Data()
    @AppStorage(ProjectTemplateChoice.defaultKey) private var defaultID = ProjectTemplateChoice.askID
    @AppStorage(ProjectTemplateChoice.titleKey) private var defaultAddTitle = false
    @State private var selectedID: String
    @State private var addTitle: Bool
    @State private var remember = false
    @State private var showPreview = false
    @State private var showSave = false
    @State private var renameTarget: UUID?
    @State private var nameDraft = ""
    @State private var deleteTarget: UserEditTemplate?
    @State private var errorText: String?

    init(mode: TemplatePanelMode, initialID: String = ProjectTemplateChoice.basicID,
         initialAddTitle: Bool = false, project: EditProject? = nil, sourceClipID: UUID? = nil,
         browseMemory: Binding<EditorBrowseMemory>? = nil,
         complete: @escaping (TemplateSelection) -> Void) {
        self.mode = mode; self.project = project; self.sourceClipID = sourceClipID; self.complete = complete
        sharedBrowseMemory = browseMemory
        _selectedID = State(initialValue: initialID)
        _addTitle = State(initialValue: initialAddTitle)
    }

    private var users: [UserEditTemplate] { ProjectTemplateChoice.decodeUsers(userData) }
    private var builtInChoices: [ProjectTemplateChoice] { [.basic] + EditTemplate.catalog.map { .builtIn($0) } }
    private var recentTemplates: [ProjectTemplateChoice] {
        guard mode != .manage else { return [] }
        return EditorRecentUsage.ordered(builtInChoices + users.map { .user($0) },
            ids: EditorRecentUsage.ids(.template, in: templateRecentUsageData), id: \.id)
    }
    private var recentTemplateIDs: Set<String> { Set(recentTemplates.map(\.id)) }
    private var selected: ProjectTemplateChoice? { ProjectTemplateChoice.resolve(selectedID, users: users) }
    private var heading: String {
        switch mode {
        case .create: return AppString.newProjectTemplates.rawValue
        case .editor: return AppString.projectTemplate.rawValue
        case .defaults: return AppString.defaultTemplate.rawValue
        case .manage: return AppString.myTemplates.rawValue
        }
    }
    private var canConfirm: Bool { (mode == .defaults && selectedID == ProjectTemplateChoice.askID) || selected != nil }

    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if mode == .editor {
                            Text(AppString.replacesStylesSuchAsAspectRatioFilterTransitionsAndMotionExi_8aefad.localized)
                                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                            Button {
                                renameTarget = nil; nameDraft = ""; showSave = true
                            } label: {
                                Label(AppString.saveCurrentStyleAsTemplate.localized, systemImage: "plus.rectangle.on.rectangle")
                                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                                    .background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).disabled(project?.clips.isEmpty != false)
                        }
                        if mode == .create {
                            Text(AppString.chooseAStyleThenImportVideosOrPhotosBasicEditingStartsWithou_2676ee.localized)
                                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                        }
                        if mode == .defaults {
                            Button { selectedID = ProjectTemplateChoice.askID } label: {
                                HStack {
                                    Image(systemName: "list.bullet.rectangle").font(.title2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(AppString.askEveryTime.localized).font(.system(size: 14, weight: .semibold))
                                        Text(AppString.showTemplateSelectionForEveryNewProject.localized).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: selectedID == ProjectTemplateChoice.askID ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedID == ProjectTemplateChoice.askID ? AppTheme.accent : AppTheme.secondaryText)
                                }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).accessibilityAddTraits(selectedID == ProjectTemplateChoice.askID ? .isSelected : [])
                        }
                        if mode != .manage {
                            if !recentTemplates.isEmpty {
                                Text(AppString.recentlyUsed.localized).font(.system(size: 13, weight: .bold))
                                templateGrid(recentTemplates)
                            }
                            let remaining = builtInChoices.filter { !recentTemplateIDs.contains($0.id) }
                            if !remaining.isEmpty {
                                Text(AppString.builtInTemplates.localized).font(.system(size: 13, weight: .bold))
                                templateGrid(remaining)
                            }
                        }
                        if mode == .manage || users.contains(where: { !recentTemplateIDs.contains(ProjectTemplateChoice.user($0).id) }) {
                            Text(AppString.myTemplates.localized).font(.system(size: 13, weight: .bold))
                            if users.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "rectangle.stack").font(.title)
                                    Text(AppString.noSavedTemplates.localized)
                                    Text(AppString.saveTheCurrentStyleFromTheEditorsTemplateMenu.localized).font(.caption)
                                }.foregroundStyle(AppTheme.secondaryText)
                                    .frame(maxWidth: .infinity).padding(25)
                            } else { templateGrid(users.map { ProjectTemplateChoice.user($0) }.filter { !recentTemplateIDs.contains($0.id) }) }
                        }
                    }.padding(16)
                }.editorBrowsePosition(sharedBrowseMemory ?? $localBrowseMemory,
                                       key: EditorBrowseKey(page: "template.list", category: heading))
                if mode != .manage { selectionFooter }
            }.background(AppTheme.background)
                .navigationTitle(FrameLocalization.text(heading)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        EditorHeaderActionButton(.cancel, label: AppString.closeTemplates.rawValue) { dismiss() }
                    }
                    if mode == .editor || mode == .defaults {
                        ToolbarItem(placement: .confirmationAction) {
                            EditorHeaderActionButton(.confirm, label: AppString.confirmTemplateSelection.rawValue) {
                                complete(TemplateSelection(id: selectedID, choice: selected,
                                    addTitle: selected?.supportsIntro == true && addTitle, remember: remember))
                            }.disabled(!canConfirm)
                        }
                    }
                }
                .sheet(isPresented: $showPreview) {
                    if let project, let selected {
                        TemplateVideoPreview(project: selected.applying(to: project, addTitle: false), library: library)
                    }
                }
                .alert(FrameLocalization.text(renameTarget == nil ? AppString.saveMyTemplate.rawValue : AppString.renameTemplate.rawValue), isPresented: $showSave) {
                    TextField(AppString.templateName.localized, text: $nameDraft)
                    Button(AppString.cancel.localized, role: .cancel) { renameTarget = nil }
                    Button(AppString.save.localized) { saveOrRename() }
                } message: {
                    Text(verbatim: renameTarget != nil ? AppString.enterANewName.localized : AppString.savesTheSelectedClipStyleProjectRatioAndTransitionsSourceMed_fe8298.localized)
                }
                .confirmationDialog(AppString.deleteThisTemplate.localized, isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
                    Button(AppString.delete.localized, role: .destructive) { removeTemplate() }
                    Button(AppString.cancel.localized, role: .cancel) { deleteTarget = nil }
                } message: { Text(AppString.existingProjectsAreNotChanged.localized) }
                .alert(AppString.template.localized, isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                    Button(AppString.ok.localized, role: .cancel) {}
                } message: { Text(FrameLocalization.text(errorText ?? "")) }
                .onAppear {
                    if selected == nil && selectedID != ProjectTemplateChoice.askID { selectedID = ProjectTemplateChoice.basicID }
                }
        }.tint(AppTheme.accent)
    }

    private func templateGrid(_ choices: [ProjectTemplateChoice]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: EditorPlatformUI.sample(142)), spacing: 9)], spacing: 9) {
            ForEach(choices) { item in
                ZStack(alignment: .topTrailing) {
                    if mode == .manage {
                        templateCard(item)
                    } else {
                        Button { selectedID = item.id } label: { templateCard(item) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedID == item.id ? .isSelected : [])
                    }
                    if case .user(let user) = item {
                        Menu {
                            Button(AppString.rename.localized, systemImage: "pencil") { renameTarget = user.id; nameDraft = user.name; showSave = true }
                            Button(AppString.delete.localized, systemImage: "trash", role: .destructive) { deleteTarget = user }
                        } label: {
                            Image(systemName: "ellipsis.circle.fill").font(.system(size: 21))
                                .foregroundStyle(.white).shadow(radius: 3).frame(width: 44, height: 44)
                        }.accessibilityLabel(AppString.manageValue.format( user.name))
                    }
                }.id(item.id)
            }
        }.scrollTargetLayout()
    }

    private func templateCard(_ item: ProjectTemplateChoice) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            TemplateStyleThumbnail(item: item)
                .frame(height: EditorPlatformUI.sample(92)).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    Text(FrameLocalization.text(item.ratioLabel)).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.65), in: Capsule()).padding(5)
                }
            HStack(spacing: 3) {
                Text(verbatim: item.displayName()).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                Spacer(minLength: 0)
                if mode != .manage && selectedID == item.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                }
            }
            Text(FrameLocalization.text(item.detail)).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                .frame(minHeight: 25, alignment: .topLeading)
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(mode != .manage && selectedID == item.id ? AppTheme.accent : Color.clear, lineWidth: 2))
    }

    private var selectionFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let selected, selected.supportsIntro {
                Toggle(AppString.addNewIntroTitle.localized, isOn: $addTitle).font(.system(size: 12))
            }
            if mode == .create {
                Toggle(AppString.setTemplateAsDefault.localized, isOn: $remember).font(.system(size: 12))
            }
            if mode == .editor {
                if selectedID == ProjectTemplateChoice.basicID {
                    Text(AppString.basicEditingResetsAspectRatioFilterTransitionsAndVideoMotion.localized)
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Button {
                    showPreview = true
                } label: {
                    Label(AppString.previewMyVideoStyle.localized, systemImage: "play.rectangle")
                        .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 39)
                }.buttonStyle(.bordered).disabled(selected == nil || project?.clips.isEmpty != false)
            }
            if mode == .defaults {
                Text(verbatim: selectedID == ProjectTemplateChoice.askID ? AppString.youCanChooseEachTimeYouStartEditing.localized : AppString.automaticallyAppliesToTheNextNewProject.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            if mode == .create {
                Button {
                    complete(TemplateSelection(id: selectedID, choice: selected, addTitle: selected?.supportsIntro == true && addTitle, remember: remember))
                } label: {
                    Label(AppString.selectVideosAndPhotos.localized, systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain).disabled(!canConfirm)
            }
        }.tint(AppTheme.accent).padding(12).background(AppTheme.surface)
    }

    private func saveOrRename() {
        let name = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !name.isEmpty else { errorText = AppString.enterATemplateName.rawValue; return }
        var values = users
        if let id = renameTarget, let index = values.firstIndex(where: { $0.id == id }) {
            values[index].name = name
        } else if let project, !project.clips.isEmpty {
            let item = UserEditTemplate(name: name, project: project, clipID: sourceClipID)
            values.append(item); selectedID = ProjectTemplateChoice.user(item).id
        } else { return }
        guard let data = ProjectTemplateChoice.encodeUsers(values) else { errorText = AppString.couldNotSave.rawValue; return }
        userData = data; renameTarget = nil
    }

    private func removeTemplate() {
        guard let item = deleteTarget else { return }
        let id = ProjectTemplateChoice.user(item).id
        guard let data = ProjectTemplateChoice.encodeUsers(users.filter { $0.id != item.id }) else { errorText = AppString.couldNotDelete.rawValue; return }
        userData = data; deleteTarget = nil
        if defaultID == id { defaultID = ProjectTemplateChoice.askID; defaultAddTitle = false }
        if selectedID == id { selectedID = mode == .defaults ? ProjectTemplateChoice.askID : ProjectTemplateChoice.basicID }
    }
}

// 기존 내장 샘플 이미지에 실제 필터를 렌더링합니다. 음원·영상 리소스를 새로 추가하지 않습니다.
private struct TemplateStyleThumbnail: View {
    let item: ProjectTemplateChoice
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            AppTheme.surface
            if let image {
                GeometryReader { proxy in
                    Image(decorative: image, scale: 1, orientation: .up)
                        .resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped()
                }
            } else {
                Image(systemName: "film.stack")
                    .font(.system(size: 24)).foregroundStyle(AppTheme.secondaryText)
            }
        }.clipped().task(id: item.id) {
            image = nil
            do {
                let rendered = try await ColorFilterThumbnailCache.shared.thumbnail(key: "template:" + item.id, grade: item.grade)
                try Task.checkCancellation(); image = rendered
            } catch {}
        }.accessibilityHidden(true)
    }
}

private struct TemplateVideoPreview: View {
    @Environment(\.locale) private var frameDisplayLocale
    let project: EditProject
    let library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer()
    @State private var loading = true
    @State private var errorText: String?
    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            VStack(spacing: 12) {
                if let errorText { Text(FrameLocalization.text(errorText)).font(.footnote).foregroundStyle(AppTheme.secondaryText) }
                else if loading { ProgressView(AppString.preparingPreview_328741.localized).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { VideoPlayer(player: player).frame(maxWidth: .infinity, maxHeight: .infinity) }
                Text(AppString.videoStylePreviewSeeTextAndStickersInTheEditor.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }.padding(12).background(AppTheme.background)
                .navigationTitle(AppString.previewBeforeApplying.localized).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        EditorHeaderActionButton(.cancel, label: AppString.closePreview.rawValue) { player.pause(); dismiss() }
                    }
                }
                .task {
                    do {
                        let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480,
                                                                       forceCustomVideoComposition: true)
                        try Task.checkCancellation()
                        let item = AVPlayerItem(asset: result.composition)
                        item.videoComposition = result.videoComposition; item.audioMix = result.audioMix
                        player.replaceCurrentItem(with: item); loading = false
                    } catch {
                        guard !Task.isCancelled else { return }
                        errorText = error.localizedDescription; loading = false
                    }
                }
                .onDisappear { player.pause(); player.replaceCurrentItem(with: nil) }
        }
    }
}


// 분석 옵션과 검토는 기존 프로젝트 데이터와 분리된 임시 초안입니다.
struct SmartClipAnalysisPanel: View {
    @Environment(\.locale) private var frameDisplayLocale
    let mode: SmartClipEditMode
    let onAnalyze: (SmartClipAnalysisOptions) -> Void
    let onCancel: () -> Void
    @State private var options = SmartClipAnalysisOptions()

    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            Form {
                Section {
                    if mode == .silence {
                        parameter(AppString.silenceThreshold.rawValue, value: $options.silenceThresholdDB, range: -60 ... -24, step: 1, format: "%.0f dBFS")
                        parameter(AppString.minimumSilenceDuration.rawValue, value: $options.minimumSilence, range: 0.4 ... 2, step: 0.05, format: AppString.valueS_ea3f2f.rawValue)
                        parameter(AppString.speechProtectionPadding.rawValue, value: $options.silencePadding, range: 0.05 ... 0.3, step: 0.01, format: AppString.valueS_ea3f2f.rawValue)
                    } else if mode == .transients {
                        parameter(AppString.minimumSplitInterval.rawValue, value: $options.transientSpacing, range: 0.2 ... 2, step: 0.05, format: AppString.valueS_ea3f2f.rawValue)
                    } else if mode == .highlights {
                        parameter(AppString.targetRetainedRatio.rawValue, value: $options.highlightFraction, range: 0.2 ... 0.8, step: 0.05, format: "%.2f")
                        Text(AppString.prioritizesSectionsWithSignificantVisualMotionAndVolumeChang_2b9cdb.localized)
                    } else {
                        Text(AppString.estimatesRepeatingRhythmsFromTheSelectedAudioMixReviewTheBea_710166.localized)
                    }
                    Text(AppString.originalFilesAreNotChangedApplyOnlyTheCandidatesYouWantAfter_8e991e.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(AppString.restoreDefaults.localized) { options = SmartClipAnalysisOptions() }
                }
            }
            .navigationTitle(Text(mode.titleKey.localized))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized, action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button(AppString.startAnalysis.localized) { onAnalyze(options.validated) } }
            }
        }
    }

    private func parameter(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           step: Double, format: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(FrameLocalization.text(title))
                Spacer()
                Text(FrameLocalization.format(format, value.wrappedValue)).monospacedDigit()
            }
            Slider(value: value, in: range, step: step) {
                Text(FrameLocalization.text(title))
            }
        }
    }
}

struct SmartClipReviewPanel: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.locale) private var frameDisplayLocale
    let plan: SmartClipEditPlan
    let project: EditProject
    let library: ProjectLibrary
    @StateObject private var playback = EditorReviewPlayback()
    let onApply: (SmartClipEditPlan) -> Void
    let onCancel: () -> Void
    @State private var included: Set<Int>

    init(plan: SmartClipEditPlan, project: EditProject, library: ProjectLibrary, onApply: @escaping (SmartClipEditPlan) -> Void, onCancel: @escaping () -> Void) {
        self.plan = plan; self.project = project; self.library = library
        self.onApply = onApply
        self.onCancel = onCancel
        _included = State(initialValue: Set(plan.reviewCandidates.indices))
    }

    var body: some View {
        let _ = frameDisplayLocale
        let candidates = plan.reviewCandidates
        let reviewed = plan.reviewed(including: included)
        NavigationStack {
            VStack(spacing: 0) {
                let layout = verticalSizeClass == .compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                VStack(spacing: 6) {
                EditorReviewPreview(project: project, library: library, playback: playback).padding(.horizontal, 12)
                Canvas { context, size in
                    let duration = max(0.001, project.duration)
                    for index in candidates.indices where included.contains(index) {
                        let range = candidates[index]
                        let x = max(0, min(size.width, CGFloat(range.lowerBound / duration) * size.width))
                        let width = max(2, min(size.width - x, CGFloat((range.upperBound - range.lowerBound) / duration) * size.width))
                        context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(plan.mode.removesTime ? .orange : AppTheme.accent))
                    }
                    let x = min(size.width, max(0, CGFloat(playback.time / duration) * size.width))
                    context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.white))
                }.frame(height: 12).background(AppTheme.elevated).clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(.horizontal, 16).accessibilityHidden(true)
                }.frame(maxWidth: verticalSizeClass == .compact ? 320 : .infinity)
                List {
                Section(AppString.analysisResults.localized) {
                    if let reviewed {
                        if plan.mode.removesTime {
                            Text(AppString.selectionRemoveValueSKeepValueSegments.format( reviewed.removedDuration, reviewed.ranges.count))
                        } else {
                            Text(AppString.selectionSplitAtValueBoundaries.format( reviewed.ranges.count - 1))
                        }
                    } else {
                        Text(AppString.selectCandidatesToApply.localized)
                    }
                    Text(AppString.lockedLayersRetainTheirTimePositionsAndOriginalFilesArePrese_9616f8.localized)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(plan.mode.removesTime ? AppString.removalCandidates.localized : AppString.splitCandidates.localized) {
                    HStack {
                        Button(AppString.selectAll.localized) { included = Set(candidates.indices) }
                        Spacer()
                        Button(AppString.deselectAll.localized) { included.removeAll() }
                    }.buttonStyle(.borderless)
                    ForEach(candidates.indices, id: \.self) { index in
                        let candidate = candidates[index]
                        HStack(spacing: 8) {
                        Toggle(isOn: Binding(get: { included.contains(index) }, set: { enabled in
                            if enabled { included.insert(index) } else { included.remove(index) }
                        })) {
                            HStack {
                                Text(verbatim: candidate.lowerBound.timeLabel + (plan.mode.removesTime ? " – " + candidate.upperBound.timeLabel : ""))
                            }.monospacedDigit()
                        }
                        Button {
                            let end = plan.mode.removesTime ? candidate.upperBound : min(project.duration, candidate.lowerBound + 2)
                            playback.seek(candidate.lowerBound, playUntil: end, autoplay: true)
                        } label: {
                            Image(systemName: "play.circle").frame(width: 44, height: 44)
                                .foregroundStyle(AppTheme.accent)
                        }.buttonStyle(.borderless).disabled(!playback.ready || playback.loading)
                            .accessibilityLabel(AppString.previewBeforeApplying.localized)
                        }.listRowBackground(playback.time >= candidate.lowerBound && playback.time < max(candidate.lowerBound + 0.05, candidate.upperBound) ? AppTheme.accent.opacity(0.13) : Color.clear)
                    }
                }
            }
                }
                Divider()
                Button {
                    playback.pause(); if let reviewed { onApply(reviewed) }
                } label: {
                    Text(AppString.apply.localized).font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(reviewed == nil).padding(12)
            }.background(AppTheme.background)
            .navigationTitle(Text(plan.mode.titleKey.localized))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) { playback.pause(); onCancel() }
                }
            }
        }
    }
}


// 영상·텍스트·스티커 애니메이션의 선택 타일을 공유합니다.
struct EditorAnimationChoiceTile: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19))
                Text(FrameLocalization.text(title)).font(.system(size: EditorPlatformUI.label(11), weight: selected ? .semibold : .regular)).lineLimit(1)
            }.padding(.horizontal, 10)
                .frame(minWidth: EditorPlatformUI.sample(58), minHeight: EditorPlatformUI.sample(58))
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SubjectTrackingReview: Identifiable {
    let id = UUID()
    let target: TrackKind
    let base: EditProject
    let result: EditProject
    let range: ClosedRange<Double>
}

struct SubjectTrackingReviewPanel: View {
    let review: SubjectTrackingReview
    let library: ProjectLibrary
    let onApply: () -> Bool
    let onCancel: () -> Void
    @StateObject private var playback = EditorReviewPlayback()
    @State private var saveFailed = false
    var body: some View {
        VStack(spacing: 12) {
            EditorWorkspaceHeader(title: AppString.uxReviewResults.rawValue) {
                EditorHeaderActionButton(.cancel, label: AppString.cancel.rawValue) { playback.pause(); onCancel() }
            } trailing: { EmptyView() }
            EditorReviewPreview(project: review.result, library: library, playback: playback)
            Text(verbatim: review.range.lowerBound.timeLabel + " – " + review.range.upperBound.timeLabel).font(.caption.monospacedDigit())
            Button { playback.seek(review.range.lowerBound, playUntil: review.range.upperBound, autoplay: true) } label: {
                Label(AppString.previewBeforeApplying.localized, systemImage: "play.circle").frame(minHeight: 44)
            }.buttonStyle(.bordered).disabled(!playback.ready || playback.loading)
            if saveFailed { Text(AppString.saveFailedRetry.localized).font(.caption).foregroundStyle(.orange) }
            Spacer(minLength: 0)
            Button {
                playback.pause(); saveFailed = !onApply()
            } label: { Text(AppString.apply.localized).font(.headline).frame(maxWidth: .infinity, minHeight:48) }
                .buttonStyle(.borderedProminent).tint(AppTheme.accent)
        }.padding(12).background(AppTheme.background)
    }
}
