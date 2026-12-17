import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

// 스티커 편집 패널의 크기는 화면 크기에 비례하고, 작은 화면에서는 양쪽의 최소 공간을 우선합니다.
enum StickerPanelLayout {
    static func fraction(_ stored: Double, available: CGFloat, landscape: Bool, translation: CGFloat = 0,
                         catalogPriority: Bool = false) -> CGFloat {
        let fallback = landscape ? 0.55 : 0.65
        let defaultValue = CGFloat(fallback)
        let safe = stored.isFinite ? CGFloat(stored) : defaultValue
        guard available.isFinite, available > 0 else { return defaultValue }
        let minimumPanel: CGFloat = landscape ? 280 : 220
        let minimumPreview: CGFloat = landscape ? 160 : 125
        let minimum = min(defaultValue, max(0.4, minimumPanel / available))
        let upperLimit: CGFloat = catalogPriority ? 0.88 : (landscape ? 0.75 : 0.8)
        let maximum = max(minimum, min(upperLimit, 1 - minimumPreview / available))
        let base = min(maximum, max(minimum, safe))
        let movement = translation.isFinite ? translation / available : 0
        return min(maximum, max(minimum, base - movement))
    }
}

// 오디오 추가 경로와 타임라인에서 선택한 트랙의 편집 도구를 분리합니다.
enum AudioEditorTab: String, CaseIterable {
    case home, music, effects, record
    case importFile, extract, favorites, speech
    var titleKey: AppString {
        switch self {
        case .home: return .addAudio
        case .music: return .music
        case .effects: return .soundEffects
        case .record: return .record_4dc843
        case .importFile: return .importText
        case .extract: return .extractAudio
        case .favorites: return .favorites
        case .speech: return .textToSpeech
        }
    }
    var displayKey: String { titleKey.rawValue }

    static let sources: [Self] = [.music, .effects, .speech, .record, .importFile, .favorites]

    // Preserve old internal routing while consolidating extraction under import.
    var addDestination: Self { self == .extract ? .importFile : self }

    var icon: String {
        switch self {
        case .home: "plus"
        case .music: "music.note"
        case .effects: "waveform"
        case .record: "mic.fill"
        case .importFile: "folder"
        case .extract: "film"
        case .favorites: "star"
        case .speech: "text.bubble"
        }
    }

    var subtitle: String {
        switch self {
        case .home: ""
        case .music: AppString.addBackgroundMusic.rawValue
        case .effects: AppString.soundsForEveryMood.rawValue
        case .record: AppString.recordMyVoice.rawValue
        case .importFile: AppString.useAudioFromDevice.rawValue
        case .extract: AppString.extractAudioFromVideo.rawValue
        case .favorites: AppString.savedAudio.rawValue
        case .speech: AppString.voiceNarration.rawValue
        }
    }
}

enum AudioEditTool: String {
    case volume, fade, speed
    case voice, keyframe
    var titleKey: AppString {
        switch self {
        case .volume: return .volume
        case .fade: return .fade
        case .speed: return .speed
        case .voice: return .voiceEffectsNoiseReduction
        case .keyframe: return .volumeBySegment
        }
    }
    var displayKey: String { titleKey.rawValue }
}

// 파형 자체는 실제 진폭을 표시하고, 페이드와 키프레임을 별도의 선/표식으로 그립니다.
struct TimelineAudioAnnotationsView: View {
    let annotations: TimelineAudioAnnotations
    let slice: TimelineAudioSlice
    var activeFraction: Double? = nil
    var snappedFraction: Double? = nil

    var body: some View {
        Canvas { context, size in
            let start = slice.startFraction
            let end = slice.endFraction
            let fractionSpan = end - start
            guard fractionSpan > 0, size.width > 0, size.height > 0 else { return }
            let top: CGFloat = 4
            let bottom = max(top, size.height - 4)
            func x(_ fraction: Double) -> CGFloat {
                size.width * CGFloat((fraction - start) / fractionSpan)
            }
            func y(_ level: Double) -> CGFloat {
                bottom - CGFloat(level) * (bottom - top)
            }
            if annotations.fadeInFraction > 0 || annotations.fadeOutFraction > 0 {
                let corners = [annotations.fadeInFraction, 1 - annotations.fadeOutFraction]
                    .filter { $0 > start && $0 < end }.sorted()
                let positions = ([start] + corners + (1..<48).map { start+(end-start)*Double($0)/48 } + [end]).sorted()
                let line = Path { path in
                    path.move(to: CGPoint(x: 0, y: y(annotations.fadeLevel(at: start))))
                    for fraction in positions.dropFirst() {
                        path.addLine(to: CGPoint(x: x(fraction), y: y(annotations.fadeLevel(at: fraction))))
                    }
                }
                let shade = Path { path in
                    path.move(to: CGPoint(x: 0, y: top))
                    for fraction in positions {
                        path.addLine(to: CGPoint(x: x(fraction), y: y(annotations.fadeLevel(at: fraction))))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: top))
                    path.closeSubpath()
                }
                context.fill(shade, with: .color(AppTheme.background.opacity(0.40)))
                context.stroke(line, with: .color(AppTheme.accent), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            for marker in annotations.keyframes where marker.fraction >= start && marker.fraction <= end {
                let center = slice.markerCenter(marker, in: size)
                let centerX = center.x
                let centerY = center.y
                let snapped = snappedFraction.map { abs($0 - marker.fraction) <= 0.000001 } == true
                let radius: CGFloat = snapped ? 6 : 4
                let diamond = Path { path in
                    path.move(to: CGPoint(x: centerX, y: centerY - radius))
                    path.addLine(to: CGPoint(x: centerX + radius, y: centerY))
                    path.addLine(to: CGPoint(x: centerX, y: centerY + radius))
                    path.addLine(to: CGPoint(x: centerX - radius, y: centerY))
                    path.closeSubpath()
                }
                let active = activeFraction.map { CGFloat(abs($0 - marker.fraction)) * size.width / CGFloat(fractionSpan) <= 3 } == true
                context.fill(diamond, with: .color(active || snapped ? AppTheme.accent : Color.orange))
                context.stroke(diamond, with: .color(AppTheme.background), lineWidth: 1)
            }
        }.allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// 재생 위치에 따라 실제 파형의 색상과 커서를 갱신합니다.
struct AudioWaveformScrubber: View {
    @AppStorage(TimelineWaveformDisplay.preferenceKey) private var waveformDisplayEnabled = TimelineWaveformDisplay.defaultEnabled
    @Environment(\.locale) private var frameDisplayLocale
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    let progress: Double
    var height: CGFloat = 54
    var gain: ((Double) -> Double)? = nil
    var onScrubbingChanged: (Bool) -> Void = { _ in }
    let seek: (Double) -> Void
    @State private var lastSeek: TimeInterval = 0
    @State private var dragProgress: Double?
    @GestureState private var dragging = false

    private var displayedProgress: Double {
        let value = dragProgress ?? progress
        return min(1, max(0, value.isFinite ? value : 0))
    }

    private func drag(to fraction: Double) {
        if dragProgress == nil { onScrubbingChanged(true) }
        dragProgress = fraction
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSeek >= 0.075 else { return }
        lastSeek = now
        seek(fraction)
    }

    private func finish(at fraction: Double) {
        if dragProgress == nil { onScrubbingChanged(true) }
        seek(fraction)
        dragProgress = nil
        lastSeek = 0
        onScrubbingChanged(false)
    }

    var body: some View {
        let _ = frameDisplayLocale
        GeometryReader { geometry in
            let p = displayedProgress
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 9).fill(AppTheme.background)
                if waveformDisplayEnabled {
                    AudioWaveformView(url: url, sourceStart: sourceStart, sourceLength: sourceLength,
                                      progress: p, showsStatus: true, gain: gain)
                } else {
                    // 파형 없이도 현재 위치와 진행 구간을 동일한 탐색 영역에서 표시합니다.
                    Capsule().fill(AppTheme.secondaryText.opacity(0.2)).frame(height: 3)
                    Capsule().fill(AppTheme.accent).frame(width: geometry.size.width * p, height: 3)
                        .allowsHitTesting(false)
                }
                Rectangle().fill(AppTheme.accent).frame(width: 2)
                    .offset(x: max(0, min(geometry.size.width - 2, geometry.size.width * p)))
                    .allowsHitTesting(false)
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, active, transaction in
                        active = true; transaction.disablesAnimations = true
                    }
                    .onChanged { value in
                        guard geometry.size.width > 0 else { return }
                        drag(to: Double(min(1, max(0, value.location.x / geometry.size.width))))
                    }
                    .onEnded { value in
                        guard geometry.size.width > 0 else { return }
                        finish(at: Double(min(1, max(0, value.location.x / geometry.size.width))))
                    })
        }.frame(height: height)
            .onChange(of: dragging) { _, active in
                guard !active else { return }
                // 시스템이 제스처를 취소하더라도 마지막 위치를 반영하고 재생 상태를 복구합니다.
                DispatchQueue.main.async {
                    if !dragging, let fraction = dragProgress { finish(at: fraction) }
                }
            }
            .onDisappear {
                if dragProgress != nil {
                    dragProgress = nil
                    lastSeek = 0
                    onScrubbingChanged(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((waveformDisplayEnabled ? AppString.audioWaveformPlayhead : AppString.previewPlayhead).localized)
            .accessibilityValue(AppString.valuePercent.format( String(describing: Int(displayedProgress * 100))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: finish(at: min(1, displayedProgress + 0.05))
                case .decrement: finish(at: max(0, displayedProgress - 0.05))
                @unknown default: break
                }
            }
    }
}

// 슬라이더를 움직이는 동안 수치만 갱신하고 손을 뗄 때 한 번만 프로젝트를 수정합니다.
struct AudioValueSlider: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    var resetValue: Double = 1
    var showReset = true
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var editing = false

    private var displayed: Double {
        let candidate = draft ?? value
        return min(bounds.upperBound, max(bounds.lowerBound, candidate.isFinite ? candidate : bounds.lowerBound))
    }
    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: 4) {
            if showReset {
                EditorResetRow {
                    draft = nil; editing = false
                    commit(min(bounds.upperBound, max(bounds.lowerBound, resetValue)))
                }
            }
            HStack {
                Text(FrameLocalization.text(title)).font(.system(size: 12, weight: .medium))
                Spacer()
                EditorNumericValueButton(label: title,value: displayed,range: bounds,format: "%.0f%%",multiplier: 100,
                    displayText: format(displayed),resetValue: resetValue,onChange: { next in
                        let snapped = min(bounds.upperBound,max(bounds.lowerBound,(next/step).rounded()*step))
                        if abs(snapped-value)>0.0001 { commit(snapped) }
                    })
            }
            Slider(value: Binding(get: { displayed }, set: { next in
                if editing { draft = next }
                else { commit(next) }
            }), in: bounds, step: step, onEditingChanged: { active in
                if active { draft = displayed; editing = true }
                else {
                    let next = displayed
                    editing = false; draft = nil
                    if abs(next - value) > 0.0001 { commit(next) }
                }
            }).tint(AppTheme.accent).accessibilityLabel(Text(FrameLocalization.text(title)))
        }
    }
}

// 실제 파형 위에 음량의 시작/끝 변화 구간을 표시합니다.
struct AudioFadeSettings: View {
    @AppStorage(TimelineWaveformDisplay.preferenceKey) private var waveformDisplayEnabled = TimelineWaveformDisplay.defaultEnabled
    @Environment(\.locale) private var frameDisplayLocale
    let range: AudioEditorRange
    let url: URL
    let playhead: Double
    let fadeIn: Double
    let fadeOut: Double
    let inCurve: AudioFadeCurve
    let outCurve: AudioFadeCurve
    let solo: Bool
    let playbackReady: Bool
    let seek: (Double) -> Void
    let audition: (Bool) -> Void
    let toggleSolo: () -> Void
    let preview: (Double, Double) -> Void
    let commit: (Double, Double, AudioFadeCurve, AudioFadeCurve) -> Void
    @State private var draftIn: Double?
    @State private var draftOut: Double?
    @State private var editingIn = false
    @State private var editingOut = false
    @GestureState private var handleDragging = false

    private var envelope: AudioFadeEnvelope {
        AudioFadeEnvelope(incoming: draftIn ?? fadeIn, outgoing: draftOut ?? fadeOut, duration: range.duration,
                          inCurve: inCurve, outCurve: outCurve)
    }
    private var incoming: Double { envelope.incoming }
    private var outgoing: Double { envelope.outgoing }
    private func maximum(_ leading: Bool) -> Double {
        max(0, range.duration - (leading ? outgoing : incoming))
    }
    private func normalized(_ value: Double, leading: Bool) -> Double {
        // 0.01초 단위, 마지막 정확한 클립 경계는 사용할 수 있습니다.
        let limit = maximum(leading)
        return min(limit, max(0, (value * 100).rounded() / 100))
    }
    private func update(_ value: Double, leading: Bool) {
        let next = normalized(value, leading: leading)
        if leading { draftIn = next } else { draftOut = next }
        preview(incoming, outgoing)
    }
    private func finish(_ leading: Bool) {
        let a = incoming, b = outgoing
        draftIn = nil; draftOut = nil
        editingIn = false; editingOut = false
        commit(a, b, inCurve, outCurve)
    }
    private func apply(_ value: Double, leading: Bool) {
        update(value, leading: leading); finish(leading)
    }

    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: EditorInlinePanelMetrics.controlSpacing) {
            Text((waveformDisplayEnabled ? AppString.fadeWaveform : AppString.fade).localized).font(.system(size: 13, weight: .semibold))
            waveform
            HStack {
                Text(verbatim: range.start.timeLabel); Spacer(); Text(verbatim: range.end.timeLabel)
            }.font(.caption2.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
            Text((waveformDisplayEnabled ? AppString.grayOriginalColorFadeAppliedDragHandlesHorizontally : AppString.fadeHandlesHint).localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
            HStack(spacing: 8) {
                Button(AppString.listenToStart.localized, systemImage: "play.circle") { audition(true) }
                Button(AppString.listenToEnd.localized, systemImage: "play.circle") { audition(false) }
                Spacer(minLength: 0)
            }.font(.system(size: 12, weight: .medium)).buttonStyle(.bordered)
             .tint(AppTheme.accent).disabled(!playbackReady || draftIn != nil || draftOut != nil)
            Toggle(AppString.soloSelectedAudio.localized, isOn: Binding(get: { solo }, set: { _ in toggleSolo() }))
                .tint(AppTheme.accent).disabled(!playbackReady)
            Divider()
            fadeSlider(leading: true)
            Divider()
            fadeSlider(leading: false)
            Text(AppString.lengthAndCurveAreAppliedToAudioWhenYouReleaseTheControlOrCon_57b0a1.localized)
                .font(.caption2).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
         .onChange(of: handleDragging) { _, active in
             guard !active else { return }
             // 시스템 제스처 취소는 onEnded가 호출되지 않습니다. 저장하지 않고 원래 값을 표시합니다.
             DispatchQueue.main.async {
                 guard !handleDragging, !editingIn, !editingOut, draftIn != nil || draftOut != nil else { return }
                 draftIn = nil; draftOut = nil
                 preview(fadeIn, fadeOut)
             }
         }
    }

    private var waveform: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width), height = geometry.size.height
            let length = max(0.001, range.duration)
            let env = envelope
            let a = CGFloat(incoming/length), b = CGFloat(1-outgoing/length)
            ZStack(alignment: .topLeading) {
                AudioWaveformScrubber(url: url, sourceStart: range.sourceStart, sourceLength: range.sourceLength,
                    progress: range.fraction(at: playhead), height: height,
                    gain: { env.gain(at: $0*length) }, seek: { seek(range.time(at: $0)) })
                Canvas { context, size in
                    let samples = ([0.0, incoming/length, 1-outgoing/length, 1] +
                        (1..<120).map { Double($0)/120 }).sorted()
                    let line = Path { path in
                        for (index, t) in samples.enumerated() {
                            let point = CGPoint(x: size.width * t, y: (size.height-16)*(1-env.gain(at:t*length))+8)
                            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                    }
                    context.stroke(line, with: .color(AppTheme.accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }.allowsHitTesting(false)
                fadeHandle(leading: true, width: width, fraction: a, y: 16)
                fadeHandle(leading: false, width: width, fraction: b, y: abs(a-b)*width < 34 ? 45 : 16)
            }.coordinateSpace(name: "fade.waveform")
        }.frame(height: 108).clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func fadeHandle(leading: Bool, width: CGFloat, fraction: CGFloat, y: CGFloat) -> some View {
        Circle().fill(AppTheme.accent).overlay(Circle().stroke(AppTheme.background, lineWidth: 2))
            .frame(width: 15, height: 15).frame(width: 32, height: 32)
            .contentShape(Rectangle()).position(x: min(max(16, width-16), max(16, width*fraction)), y: y)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("fade.waveform"))
                .updating($handleDragging) { _, state, _ in state = true }
                .onChanged { event in
                    let part = Double(min(1, max(0, event.location.x/width)))
                    update(range.duration * (leading ? part : 1-part), leading: leading)
                }.onEnded { event in
                    let part = Double(min(1, max(0, event.location.x/width)))
                    update(range.duration * (leading ? part : 1-part), leading: leading); finish(leading)
                })
            .accessibilityLabel(leading ? AppString.fadeInHandle.localized : AppString.fadeOutHandle.localized)
            .accessibilityValue(AppString.valueS_ea3f2f.format( leading ? incoming : outgoing))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: apply((leading ? incoming : outgoing)+0.1, leading: leading)
                case .decrement: apply((leading ? incoming : outgoing)-0.1, leading: leading)
                @unknown default: break
                }
            }
    }

    private func fadeSlider(leading: Bool) -> some View {
        let title = leading ? AppString.fadeIn_225400.rawValue : AppString.fadeOut_70ff15.rawValue
        let limit = max(0.001, maximum(leading))
        let value = leading ? incoming : outgoing
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(FrameLocalization.text(title)).font(.system(size: 12, weight: .semibold))
                Spacer()
                EditorNumericValueButton(label: title, value: value, range: 0...limit,
                    format: AppString.valueS_ea3f2f.rawValue, multiplier: 1, resetValue: 0, onChange: { apply($0, leading: leading) })
                    .disabled(maximum(leading) <= 0)
            }
            Slider(value: Binding(get: { value }, set: { next in
                if leading ? editingIn : editingOut { update(next, leading: leading) }
                else { apply(next, leading: leading) }
            }), in: 0...limit, step: min(0.01,limit), onEditingChanged: { active in
                if leading { editingIn = active } else { editingOut = active }
                if !active { finish(leading) }
            }).tint(AppTheme.accent).disabled(maximum(leading) <= 0).accessibilityLabel(Text(FrameLocalization.text(title)))
            Picker(AppString.curve.localized, selection: Binding(get: { leading ? inCurve : outCurve }, set: { curve in
                commit(incoming, outgoing, leading ? curve : inCurve, leading ? outCurve : curve)
            })) {
                ForEach(AudioFadeCurve.allCases) { curve in Text(FrameLocalization.text(curve.title)).tag(curve) }
            }.pickerStyle(.segmented)
        }
    }
}

// 크기 조절은 편집기 전체의 GestureState가 아니라 이 분할 뷰가 소유합니다.
private struct EditorPanelResizingKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var editorPanelResizing: Bool {
        get { self[EditorPanelResizingKey.self] }
        set { self[EditorPanelResizingKey.self] = newValue }
    }
}

struct EditorResizableSplit<Preview: View, Panel: View>: View {
    @Environment(\.locale) private var frameDisplayLocale
    let size: CGSize
    let landscapeOverride: Bool?
    let catalogPriority: Bool
    let storedFraction: Double
    let defaultFraction: Double
    let label: String
    let save: (CGFloat) -> Void
    let preview: Preview
    let panel: Panel

    @GestureState private var translation: CGFloat? = nil

    init(size: CGSize, storedFraction: Double, defaultFraction: Double, label: String,
         save: @escaping (CGFloat) -> Void, preview: Preview, panel: Panel, landscapeOverride: Bool? = nil,
         catalogPriority: Bool = false) {
        self.size = size
        self.landscapeOverride = landscapeOverride
        self.catalogPriority = catalogPriority
        self.storedFraction = storedFraction
        self.defaultFraction = defaultFraction
        self.label = label
        self.save = save
        self.preview = preview
        self.panel = panel
    }

    private var landscape: Bool { landscapeOverride ?? EditorAdaptiveLayout.isLandscape(size) }
    private var available: CGFloat { max(1, (landscape ? size.width : size.height) - EditorWorkspaceHeights.handleHeight) }
    private var resizing: Bool { translation != nil }
    private func fraction(_ movement: CGFloat = 0) -> CGFloat {
        StickerPanelLayout.fraction(storedFraction.isFinite ? storedFraction : defaultFraction,
                                    available: available, landscape: landscape, translation: movement, catalogPriority: catalogPriority)
    }
    private func commit(_ value: CGFloat) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { save(value) }
    }

    var body: some View {
        let _ = frameDisplayLocale
        let panelSize = available * fraction(translation ?? 0)
        let axis = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        // 동일한 preview/panel identity로 회전 중 선택·스크롤·초안 유지.
        axis {
            preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(width: landscape ? available - panelSize : nil, height: landscape ? nil : available - panelSize)
                .clipped()
            handle
            panel.frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(width: landscape ? panelSize : nil, height: landscape ? nil : panelSize)
                .clipped()
                .environment(\.editorPanelResizing, resizing)
        }
        .transaction { transaction in
            if resizing { transaction.animation = nil; transaction.disablesAnimations = true }
        }
    }

    private var handle: some View {
        EditorWorkspaceResizeHandle(label: label, vertical: landscape)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($translation) { value, state, transaction in
                    transaction.disablesAnimations = true
                    let along = landscape ? value.translation.width : value.translation.height
                    let across = landscape ? value.translation.height : value.translation.width
                    if abs(along) >= abs(across) { state = along }
                }
                .onEnded { value in
                    let along = landscape ? value.translation.width : value.translation.height
                    let across = landscape ? value.translation.height : value.translation.width
                    guard abs(along) >= abs(across) else { return }
                    commit(fraction(along))
                })
            .onTapGesture(count: 2) { commit(CGFloat(defaultFraction)) }
            .accessibilityValue(AppString.valuePercent.format( String(describing: Int((fraction(translation ?? 0) * 100).rounded()))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: commit(fraction(-available * 0.05))
                case .decrement: commit(fraction(available * 0.05))
                @unknown default: break
                }
            }
            .accessibilityAction(named: Text(AppString.resetSize.localized)) { commit(CGFloat(defaultFraction)) }
    }
}


// 상세 편집 진입의 명칭과 아이콘을 모든 문맥에서 동일하게 유지합니다.
struct EditorDetailEntry: View {
    @Environment(\.locale) private var frameDisplayLocale
    var title = AppString.detailedEditing.rawValue
    let action: () -> Void

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            Label(FrameLocalization.text(title), systemImage: "slider.horizontal.3")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 8).frame(minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(FrameLocalization.text(title)))
    }
}

// 숫자 입력은 확정한 값만 편집 초안으로 전달합니다.
struct EditorNumericValueButton: View {
    @Environment(\.locale) private var frameDisplayLocale
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let format: String
    let multiplier: Double
    var displayText: String? = nil
    let resetValue: Double
    let onChange: (Double) -> Void
    @State private var editing = false
    @State private var input = ""

    private var parsed: Double? {
        EditorDetailWorkspaceMath.number(input, range: range, multiplier: multiplier)
    }

    var body: some View {
        let _ = frameDisplayLocale
        Button {
            input = String(format: "%.3f", value * multiplier)
            editing = true
        } label: {
            Text(verbatim: displayText ?? FrameLocalization.format(format, value * multiplier))
                .font(.system(size: EditorPlatformUI.label(13), weight: .semibold, design: .monospaced))
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 8).frame(minHeight: EditorPlatformUI.control(34, 40))
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
        .accessibilityLabel(AppString.enterValueValue.format( FrameLocalization.text(label)))
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 16) {
                EditorWorkspaceHeader(title: FrameLocalization.text(label) + " · " + AppString.directInput.localized) {
                    EditorHeaderActionButton(.cancel, label: AppString.cancelValueChange.rawValue) { editing = false }
                } trailing: {
                    EditorHeaderActionButton(.confirm, label: AppString.applyValue_8285d7.rawValue) {
                        if let parsed, abs(parsed-value)>0.000001 { onChange(parsed) }
                        editing = false
                    }.disabled(parsed == nil)
                }
                EditorResetRow {
                    input = String(format: "%.3f", min(range.upperBound,max(range.lowerBound,resetValue))*multiplier)
                }
                TextField(FrameLocalization.text(label), text: $input).keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        guard EditorPlatformUI.isDesktop, let parsed else { return }
                        if abs(parsed - value) > 0.000001 { onChange(parsed) }
                        editing = false
                    }
                Text(AppString.inputRangeValueValue.format( range.lowerBound * multiplier, range.upperBound * multiplier))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
            }.padding(16)
            #if targetEnvironment(macCatalyst)
            .frame(minWidth: 360, minHeight: 260)
            #else
            .presentationDetents([.height(260), .medium])
            #endif
        }
    }
}


// 선택한 대상의 시간 범위만 표시합니다. 프로젝트 시간은 그대로 사용합니다.
// 기본은 종료 시 한 번 탐색하며, 실시간 미리보기가 필요한 문맥은 스크럽 콜백을 연결합니다.
struct EditorSelectionTimeStrip: View {
    @Environment(\.locale) private var frameDisplayLocale
    let range: ClosedRange<Double>
    let time: Double
    var keys: [Double] = []
    var snapEnabled = true
    var snapStrength: TimelineKeyframeSnapStrength = .defaultValue
    var onScrub: ((Double) -> Void)? = nil
    var onScrubCancelled: (() -> Void)? = nil
    let onSeek: (Double) -> Void
    @State private var liveScrubbing = false
    @State private var snappedDragTime: Double?
    @State private var snap = TimelineKeyframeSnap()
    @GestureState private var dragFraction: Double? = nil

    private var duration: Double { max(0.000001, range.upperBound - range.lowerBound) }
    private func fraction(_ value: Double) -> Double {
        EditorDetailWorkspaceMath.fraction(time: value, range: range)
    }
    private func position(_ x: CGFloat,width: CGFloat) -> Double {
        EditorDetailWorkspaceMath.fraction(time: Double(x), range: 0...Double(max(1,width)))
    }

    private var displayedTime: Double { snappedDragTime ?? time }

    private func resolveDrag(_ x: CGFloat, width: CGFloat, sampleTime: Double, isEnding: Bool = false) -> Double {
        let raw = range.lowerBound + Double(x / max(1, width)) * duration
        var next = snap
        let previous = next.latched
        let result = next.resolve(raw, pixelsPerSecond: Double(width) / duration, enabled: snapEnabled, sampleTime: sampleTime, samplePosition: Double(x), isEnding: isEnding)
        snap = next
        if next.latched != nil, next.latched != previous { UISelectionFeedbackGenerator().selectionChanged() }
        return min(range.upperBound, max(range.lowerBound, result))
    }

    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: 3) {
            GeometryReader { geo in
                let f = fraction(displayedTime)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(AppTheme.elevated)
                    Rectangle().fill(AppTheme.accent.opacity(0.12))
                        .frame(width: geo.size.width * CGFloat(f))
                    Canvas { context,size in
                        let visible = keys.filter { $0.isFinite && range.contains($0) }.sorted()
                        let displayed = TimelineVisualKeyTimes.displayMarkers(visible, pointsPerSecond: size.width / CGFloat(duration),
                            preferred: [displayedTime] + (snap.latched.map { [$0] } ?? []))
                        for key in displayed {
                            let x = size.width * CGFloat(fraction(key))
                            let radius: CGFloat = snap.latched == key ? 6 : 4
                            let y = size.height / 2
                            var path = Path()
                            path.move(to: CGPoint(x: x,y: y-radius))
                            path.addLine(to: CGPoint(x: x+radius,y: y))
                            path.addLine(to: CGPoint(x: x,y: y+radius))
                            path.addLine(to: CGPoint(x: x-radius,y: y))
                            path.closeSubpath()
                            context.fill(path,with: .color(AppTheme.accent))
                        }
                    }.allowsHitTesting(false)
                    Rectangle().fill(snap.latched == nil ? AppTheme.primaryText : AppTheme.accent)
                        .frame(width: snap.latched == nil ? 2 : 4,height: 27)
                        .position(x: geo.size.width*CGFloat(f),y: geo.size.height/2)
                }.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .updating($dragFraction) { value,state,transaction in
                            transaction.disablesAnimations = true
                            state = position(value.location.x,width: geo.size.width)
                        }
                        .onChanged { value in
                            if !liveScrubbing {
                                snap = TimelineKeyframeSnap.editor(keys: keys.filter { range.contains($0) }, strength: snapStrength)
                                liveScrubbing = true
                            }
                            let target = resolveDrag(value.location.x, width: geo.size.width, sampleTime: value.time.timeIntervalSinceReferenceDate)
                            snappedDragTime = target
                            onScrub?(target)
                        }
                        .onEnded { value in
                            if !liveScrubbing { snap = TimelineKeyframeSnap.editor(keys: keys.filter { range.contains($0) }, strength: snapStrength) }
                            let target = resolveDrag(value.location.x, width: geo.size.width, sampleTime: value.time.timeIntervalSinceReferenceDate, isEnding: true)
                            liveScrubbing = false; snappedDragTime = nil; snap = TimelineKeyframeSnap()
                            onSeek(target)
                        })
            }.frame(height: 28)
            HStack {
                Text(verbatim: range.lowerBound.timeLabel)
                Spacer()
                Text(verbatim: displayedTime.timeLabel)
                    .foregroundStyle(AppTheme.accent)
                Spacer()
                Text(verbatim: range.upperBound.timeLabel)
            }.font(.system(size: 10,design: .monospaced))
        }.padding(.horizontal,10).padding(.vertical,4)
            .onChange(of: dragFraction != nil) { _, active in
                guard !active, liveScrubbing else { return }
                DispatchQueue.main.async {
                    if liveScrubbing, dragFraction == nil {
                        liveScrubbing = false; snappedDragTime = nil; snap = TimelineKeyframeSnap()
                        onScrubCancelled?()
                    }
                }
            }
            .onDisappear {
                if liveScrubbing {
                    liveScrubbing = false; snappedDragTime = nil; snap = TimelineKeyframeSnap()
                    onScrubCancelled?()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppString.selectedRangeDuration.localized)
            .accessibilityValue(time.timeLabel)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onSeek(min(range.upperBound,max(range.lowerBound,time+duration*0.05)))
                case .decrement: onSeek(min(range.upperBound,max(range.lowerBound,time-duration*0.05)))
                @unknown default: break
                }
            }
    }
}


enum EditorDetailWorkspaceMath {
    static func base(stored: Double, fallback: Double, expanded: Bool) -> Double {
        expanded ? 1 : (stored.isFinite ? stored : fallback)
    }
    static func fraction(time: Double, range: ClosedRange<Double>) -> Double {
        guard time.isFinite, range.lowerBound.isFinite, range.upperBound.isFinite,
              range.upperBound > range.lowerBound else { return 0 }
        return min(1,max(0,(time-range.lowerBound)/(range.upperBound-range.lowerBound)))
    }
    static func number(_ input: String, range: ClosedRange<Double>, multiplier: Double) -> Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let raw = Double(text), raw.isFinite, multiplier.isFinite, multiplier != 0 else { return nil }
        let candidate = raw / multiplier
        return range.contains(candidate) ? candidate : nil
    }
}


// 일반 트랙의 버튼과 더보기 그리드가 같은 시각 규칙을 사용합니다.
enum EditorToolbarMetrics {
    static let width: CGFloat = EditorPlatformUI.control(64, 80)
    static let height: CGFloat = EditorPlatformUI.control(44, 52)
    static let iconSize: CGFloat = EditorPlatformUI.control(15, 20)
    static let labelSize: CGFloat = EditorPlatformUI.control(9, 12)
    static let spacing: CGFloat = EditorPlatformUI.control(6, 8)
    static let contentSpacing: CGFloat = 3
    static var rowHeight: CGFloat { height + 8 }
}

enum EditorActionLayout {
    static let columns = 4
    static let tileHeight: CGFloat = EditorPlatformUI.control(46, 54)
    static let spacing: CGFloat = 3
    static var standardGridHeight: CGFloat { tileHeight * 2 + spacing }
    static let copyIndex = 4
    static let deleteIndex = 6
    static let moreIndex = 7
}

private struct EditorSingleRowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var editorSingleRowActions: Bool {
        get { self[EditorSingleRowKey.self] }
        set { self[EditorSingleRowKey.self] = newValue }
    }
}

struct EditorSingleRowActions<Content: View>: View {
    let back: () -> Void
    var memory: EditorBrowseMemory? = nil
    var scope: String = ""
    @AppStorage("editor.tools.rememberScroll") var rememberToolScroll = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 4) {
            EditorBackButton(label: AppString.allTools.rawValue, action: back).frame(width: 44, height: 44)
            ScrollView(.horizontal, showsIndicators: EditorPlatformUI.isDesktop) {
                HStack(spacing: EditorToolbarMetrics.spacing) {
                    content()
                }.fixedSize(horizontal: true, vertical: false)
                    .environment(\.editorSingleRowActions, true)
                    .padding(.trailing, 8)
                    .background {
                        if rememberToolScroll, let memory {
                            EditorToolScrollMemoryBridge(memory: memory, scope: scope)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }.tutorialTargetViewport().id(scope)
        }.padding(.leading, 4).frame(height: EditorToolbarMetrics.rowHeight)
            .background(AppTheme.background)
    }
}

struct EditorActionTile: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let icon: String
    var emphasized = false
    var destructive = false
    var status: String? = nil
    var toolbar: Bool = false
    var multilineTitle: Bool = false
    var applied = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.editorSingleRowActions) private var singleRow

    var body: some View {
        let _ = frameDisplayLocale
        let flat = toolbar || singleRow
        return VStack(spacing: flat ? EditorToolbarMetrics.contentSpacing : 4) {
            Image(systemName: icon).font(.system(size: flat ? EditorToolbarMetrics.iconSize : EditorPlatformUI.label(17), weight: .semibold))
                .overlay(alignment: .topTrailing) {
                    if applied {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .offset(x: 9, y: -3)
                            .accessibilityHidden(true)
                    }
                }
            Text(FrameLocalization.text(title)).font(.system(size: flat ? EditorToolbarMetrics.labelSize : EditorPlatformUI.label(10), weight: .medium))
                .lineLimit(!flat && (multilineTitle || status != nil) ? 2 : 1).minimumScaleFactor(0.75)
                .multilineTextAlignment(.center)
            if let status, !flat {
                Text(FrameLocalization.text(status)).font(.system(size: EditorPlatformUI.label(9), weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(destructive ? Color.red : (emphasized || applied) ? AppTheme.accent : flat ? AppTheme.secondaryText : AppTheme.primaryText)
        .frame(width: flat ? EditorToolbarMetrics.width : nil)
        .frame(maxWidth: flat ? nil : .infinity)
        .frame(height: flat ? EditorToolbarMetrics.height : (status == nil ? EditorActionLayout.tileHeight : EditorPlatformUI.control(66, 76)))
        .background(flat ? Color.clear : emphasized ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                    in: RoundedRectangle(cornerRadius: 10))
        .opacity(enabled ? 1 : 0.4)
        .contentShape(Rectangle())
        .editorPointerHelp(title)
    }
}

struct EditorActionGrid<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: EditorActionLayout.spacing), count: EditorActionLayout.columns), spacing: EditorActionLayout.spacing) {
            content()
        }
    }
}

struct EditorActionSection<Content: View>: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: 8) {
            Text(FrameLocalization.text(title)).font(.system(size: EditorPlatformUI.label(12), weight: .semibold))
                .foregroundStyle(AppTheme.secondaryText)
            EditorActionGrid(content: content)
        }
    }
}

struct EditorTrackPanelHeader<Trailing: View>: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let subtitle: String
    var backTitle = AppString.allTools.rawValue
    let back: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let _ = frameDisplayLocale
        HStack(spacing: 8) {
            if backTitle == AppString.cancel.rawValue {
                EditorHeaderActionButton(.cancel, label: backTitle, action: back)
            } else {
                EditorBackButton(label: backTitle, action: back)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(FrameLocalization.text(title)).font(.system(size: EditorPlatformUI.label(13), weight: .semibold)).lineLimit(1)
                Text(verbatim: subtitle).font(.system(size: EditorPlatformUI.label(10)))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }.frame(minHeight: 44)
    }
}


struct EditorControlTab: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    var icon: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(FrameLocalization.text(title))
            }.font(.system(size: EditorPlatformUI.label(12), weight: selected ? .bold : .medium))
                .lineLimit(2).minimumScaleFactor(0.9)
                .frame(maxWidth: .infinity, minHeight: EditorPlatformUI.control(44, 48))
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).editorPointerHelp(title)
    }
}


// 작업 진행 상태를 공통 글자 크기와 간격으로 표시합니다. 취소 가능한 작업만 별도 취소 동작을 제공합니다.
struct EditorProgressStatus: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    var vertical = false
    var body: some View {
        let _ = frameDisplayLocale
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ProgressView().tint(AppTheme.accent)
            Text(FrameLocalization.text(title)).font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
        }.accessibilityElement(children: .combine)
    }
}
