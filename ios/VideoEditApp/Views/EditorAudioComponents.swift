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
    static func fraction(_ stored: Double, available: CGFloat, landscape: Bool, translation: CGFloat = 0) -> CGFloat {
        let fallback = landscape ? 0.55 : 0.65
        let defaultValue = CGFloat(fallback)
        let safe = stored.isFinite ? CGFloat(stored) : defaultValue
        guard available.isFinite, available > 0 else { return defaultValue }
        let minimumPanel: CGFloat = landscape ? 280 : 220
        let minimumPreview: CGFloat = landscape ? 160 : 125
        let minimum = min(defaultValue, max(0.4, minimumPanel / available))
        let maximum = max(minimum, min(landscape ? 0.75 : 0.8, 1 - minimumPreview / available))
        let base = min(maximum, max(minimum, safe))
        let movement = translation.isFinite ? translation / available : 0
        return min(maximum, max(minimum, base - movement))
    }
}

// 오디오 추가 경로와 타임라인에서 선택한 트랙의 편집 도구를 분리합니다.
enum AudioEditorTab: String, CaseIterable {
    case home = "오디오 추가", music = "음악", effects = "효과음", record = "녹음"
    case importFile = "가져오기", extract = "오디오 추출", favorites = "즐겨찾기"

    static let sources: [Self] = [.music, .effects, .record, .importFile, .extract, .favorites]

    var icon: String {
        switch self {
        case .home: "plus"
        case .music: "music.note"
        case .effects: "waveform"
        case .record: "mic.fill"
        case .importFile: "folder"
        case .extract: "film"
        case .favorites: "star"
        }
    }

    var subtitle: String {
        switch self {
        case .home: ""
        case .music: "배경 음악 추가"
        case .effects: "상황에 맞는 소리"
        case .record: "내 목소리 녹음"
        case .importFile: "기기의 음원 사용"
        case .extract: "영상에서 소리 추출"
        case .favorites: "저장한 음원"
        }
    }
}

enum AudioEditTool: String {
    case volume = "음량", fade = "페이드", speed = "속도"
    case voice = "음성 변조 · 소음 완화", keyframe = "구간별 음량"
    case more = "오디오 더보기"
}

// 파형 자체는 실제 진폭을 표시하고, 페이드와 키프레임을 별도의 선/표식으로 그립니다.
struct TimelineAudioAnnotationsView: View {
    let annotations: TimelineAudioAnnotations
    let slice: TimelineAudioSlice
    var activeFraction: Double? = nil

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
                let positions = [start] + corners + [end]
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
                let radius: CGFloat = 4
                let diamond = Path { path in
                    path.move(to: CGPoint(x: centerX, y: centerY - radius))
                    path.addLine(to: CGPoint(x: centerX + radius, y: centerY))
                    path.addLine(to: CGPoint(x: centerX, y: centerY + radius))
                    path.addLine(to: CGPoint(x: centerX - radius, y: centerY))
                    path.closeSubpath()
                }
                let active = activeFraction.map { CGFloat(abs($0 - marker.fraction)) * size.width / CGFloat(fractionSpan) <= 3 } == true
                context.fill(diamond, with: .color(active ? AppTheme.accent : Color.orange))
                context.stroke(diamond, with: .color(AppTheme.background), lineWidth: 1)
            }
        }.allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// 재생 위치에 따라 실제 파형의 색상과 커서를 갱신합니다.
struct AudioWaveformScrubber: View {
    let url: URL
    let sourceStart: Double
    let sourceLength: Double
    let progress: Double
    var height: CGFloat = 54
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
        GeometryReader { geometry in
            let p = displayedProgress
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 9).fill(AppTheme.background)
                AudioWaveformView(url: url, sourceStart: sourceStart, sourceLength: sourceLength,
                                  progress: p, showsStatus: true)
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
            .accessibilityLabel("오디오 파형 재생 위치")
            .accessibilityValue("\(Int(displayedProgress * 100))퍼센트")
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
    let title: String
    let value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    var resetValue: Double = 1
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var editing = false

    private var displayed: Double {
        let candidate = draft ?? value
        return min(bounds.upperBound, max(bounds.lowerBound, candidate.isFinite ? candidate : bounds.lowerBound))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Button {
                    commit(min(bounds.upperBound, max(bounds.lowerBound, resetValue)))
                } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 34,height: 34)
                }.buttonStyle(.plain).accessibilityLabel("음량 기본값")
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
            }).tint(AppTheme.accent).accessibilityLabel(title)
        }
    }
}

// 실제 파형 위에 음량의 시작/끝 변화 구간을 표시합니다.
struct AudioFadeSettings: View {
    let range: AudioEditorRange
    let fadeIn: Double
    let fadeOut: Double
    let preview: (Double, Double) -> Void
    let commit: (Double, Double) -> Void
    @State private var draftIn: Double?
    @State private var draftOut: Double?
    @State private var editingIn = false
    @State private var editingOut = false

    private var limit: Double { max(0.001, min(10, range.duration / 2)) }
    private var incoming: Double { min(limit, max(0, draftIn ?? fadeIn)) }
    private var outgoing: Double { min(limit, max(0, draftOut ?? fadeOut)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("시작 / 끝 음량 변화").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    draftIn = nil; draftOut = nil
                    commit(0, 0)
                } label: {
                    Label("초기화", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                        .frame(minHeight: 36)
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            fadeSlider(leading: true)
            fadeSlider(leading: false)
            Text("타임라인에서 변화를 바로 확인하세요. 손을 떼면 소리에 적용됩니다. 각 길이는 클립의 절반, 최대 10초까지 가능합니다.")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
        }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    private func fadeSlider(leading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(leading ? "페이드 인 · 서서히 커지기" : "페이드 아웃 · 서서히 작아지기")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                EditorNumericValueButton(label: leading ? "페이드 인" : "페이드 아웃",
                    value: leading ? incoming : outgoing,range: 0...limit,format: "%.2f초",multiplier: 1,
                    onChange: { value in
                        draftIn = nil; draftOut = nil
                        if leading { commit(value, outgoing) } else { commit(incoming, value) }
                    })
            }
            Slider(value: Binding(
                get: { leading ? incoming : outgoing },
                set: { value in
                    if leading {
                        if editingIn { draftIn = value; preview(value, outgoing) } else { commit(value, outgoing) }
                    } else {
                        if editingOut { draftOut = value; preview(incoming, value) } else { commit(incoming, value) }
                    }
                }), in: 0...limit, onEditingChanged: { active in
                    if leading {
                        if active { draftIn = incoming; editingIn = true }
                        else {
                            let value = incoming
                            editingIn = false; draftIn = nil
                            commit(value, outgoing)
                        }
                    } else {
                        if active { draftOut = outgoing; editingOut = true }
                        else {
                            let value = outgoing
                            editingOut = false; draftOut = nil
                            commit(incoming, value)
                        }
                    }
                }).tint(AppTheme.accent)
                .accessibilityLabel(leading ? "페이드 인" : "페이드 아웃")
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
    let size: CGSize
    let storedFraction: Double
    let defaultFraction: Double
    let label: String
    let save: (CGFloat) -> Void
    let preview: Preview
    let panel: Panel

    @GestureState private var translation: CGFloat? = nil

    init(size: CGSize, storedFraction: Double, defaultFraction: Double, label: String,
         save: @escaping (CGFloat) -> Void, preview: Preview, panel: Panel) {
        self.size = size
        self.storedFraction = storedFraction
        self.defaultFraction = defaultFraction
        self.label = label
        self.save = save
        self.preview = preview
        self.panel = panel
    }

    private var landscape: Bool { EditorAdaptiveLayout.isLandscape(size) }
    private var available: CGFloat { max(1, (landscape ? size.width : size.height) - EditorWorkspaceHeights.handleHeight) }
    private var resizing: Bool { translation != nil }
    private func fraction(_ movement: CGFloat = 0) -> CGFloat {
        StickerPanelLayout.fraction(storedFraction.isFinite ? storedFraction : defaultFraction,
                                    available: available, landscape: landscape, translation: movement)
    }
    private func commit(_ value: CGFloat) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { save(value) }
    }

    var body: some View {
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
            .accessibilityValue("\(Int((fraction(translation ?? 0) * 100).rounded()))퍼센트")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: commit(fraction(-available * 0.05))
                case .decrement: commit(fraction(available * 0.05))
                @unknown default: break
                }
            }
            .accessibilityAction(named: Text("기본 크기로 복원")) { commit(CGFloat(defaultFraction)) }
    }
}


// 상세 편집 진입의 명칭과 아이콘을 모든 문맥에서 동일하게 유지합니다.
struct EditorDetailEntry: View {
    var title = "상세 편집"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "slider.horizontal.3")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 8).frame(minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

// 숫자 입력은 확정한 값만 편집 초안으로 전달합니다.
struct EditorNumericValueButton: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let format: String
    let multiplier: Double
    var displayText: String? = nil
    var resetValue: Double? = nil
    let onChange: (Double) -> Void
    @State private var editing = false
    @State private var input = ""

    private var parsed: Double? {
        EditorDetailWorkspaceMath.number(input, range: range, multiplier: multiplier)
    }

    var body: some View {
        Button {
            input = String(format: "%.3f", value * multiplier)
            editing = true
        } label: {
            Text(displayText ?? String(format: format, value * multiplier))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 8).frame(minHeight: 34)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
        .accessibilityLabel(label + " 값 직접 입력")
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 16) {
                EditorWorkspaceHeader(title: label + " 직접 입력") {
                    EditorHeaderActionButton(.cancel, label: "값 변경 취소") { editing = false }
                } trailing: {
                    EditorHeaderActionButton(.confirm, label: "값 적용") {
                        if let parsed, abs(parsed-value)>0.000001 { onChange(parsed) }
                        editing = false
                    }.disabled(parsed == nil)
                }
                TextField(label, text: $input).keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
                Text(String(format: "입력 범위 %.2f ~ %.2f", range.lowerBound * multiplier, range.upperBound * multiplier))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
                if let resetValue {
                    Button("초기화", systemImage: "arrow.counterclockwise") {
                        input = String(format: "%.3f", min(range.upperBound,max(range.lowerBound,resetValue))*multiplier)
                    }.buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            }.padding(16).presentationDetents([.height(260), .medium])
        }
    }
}


// 선택한 대상의 시간 범위만 표시합니다. 프로젝트 시간은 그대로 사용합니다.
// 기본은 종료 시 한 번 탐색하며, 실시간 미리보기가 필요한 문맥은 스크럽 콜백을 연결합니다.
struct EditorSelectionTimeStrip: View {
    let range: ClosedRange<Double>
    let time: Double
    var keys: [Double] = []
    var snapEnabled = true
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

    private func resolveDrag(_ x: CGFloat, width: CGFloat) -> Double {
        let raw = range.lowerBound + position(x, width: width) * duration
        var next = snap
        let previous = next.latched
        let result = next.resolve(raw, pixelsPerSecond: Double(width) / duration, enabled: snapEnabled)
        snap = next
        if next.latched != nil, next.latched != previous { UISelectionFeedbackGenerator().selectionChanged() }
        return result
    }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let f = fraction(displayedTime)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(AppTheme.elevated)
                    Rectangle().fill(AppTheme.accent.opacity(0.12))
                        .frame(width: geo.size.width * CGFloat(f))
                    Canvas { context,size in
                        for key in keys where key.isFinite && range.contains(key) {
                            let x = min(size.width-4,max(4,size.width * CGFloat(fraction(key))))
                            let y = size.height / 2
                            var path = Path()
                            path.move(to: CGPoint(x: x,y: y-4))
                            path.addLine(to: CGPoint(x: x+4,y: y))
                            path.addLine(to: CGPoint(x: x,y: y+4))
                            path.addLine(to: CGPoint(x: x-4,y: y))
                            path.closeSubpath()
                            context.fill(path,with: .color(AppTheme.accent))
                        }
                    }.allowsHitTesting(false)
                    Rectangle().fill(AppTheme.primaryText).frame(width: 2,height: 27)
                        .position(x: min(geo.size.width-1,max(1,geo.size.width*CGFloat(f))),y: geo.size.height/2)
                }.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .updating($dragFraction) { value,state,transaction in
                            transaction.disablesAnimations = true
                            state = position(value.location.x,width: geo.size.width)
                        }
                        .onChanged { value in
                            if !liveScrubbing {
                                snap = TimelineKeyframeSnap(keys: keys.filter { range.contains($0) })
                                liveScrubbing = true
                            }
                            let target = resolveDrag(value.location.x, width: geo.size.width)
                            snappedDragTime = target
                            onScrub?(target)
                        }
                        .onEnded { value in
                            if !liveScrubbing { snap = TimelineKeyframeSnap(keys: keys.filter { range.contains($0) }) }
                            let target = resolveDrag(value.location.x, width: geo.size.width)
                            liveScrubbing = false; snappedDragTime = nil; snap = TimelineKeyframeSnap()
                            onSeek(target)
                        })
            }.frame(height: 28)
            HStack {
                Text(range.lowerBound.timeLabel)
                Spacer()
                Text(displayedTime.timeLabel)
                    .foregroundStyle(AppTheme.accent)
                Spacer()
                Text(range.upperBound.timeLabel)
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
            .accessibilityLabel("선택 구간 시간")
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
    static let width: CGFloat = 64
    static let height: CGFloat = 44
    static let iconSize: CGFloat = 15
    static let labelSize: CGFloat = 9
    static let spacing: CGFloat = 6
    static let contentSpacing: CGFloat = 3
}

enum EditorActionLayout {
    static let columns = 4
    static let tileHeight: CGFloat = 46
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
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 4) {
            EditorBackButton(label: "전체 도구", action: back).frame(width: 44, height: 44)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: EditorToolbarMetrics.spacing) {
                    content()
                }.fixedSize(horizontal: true, vertical: false)
                    .environment(\.editorSingleRowActions, true)
                    .padding(.trailing, 8)
                    .background {
                        if let memory {
                            EditorToolScrollMemoryBridge(memory: memory, mode: scope)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }.id(scope)
        }.padding(.leading, 4).frame(height: 52)
            .background(AppTheme.background)
    }
}

struct EditorActionTile: View {
    let title: String
    let icon: String
    var emphasized = false
    var destructive = false
    var status: String? = nil
    var toolbar: Bool = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.editorSingleRowActions) private var singleRow

    var body: some View {
        let flat = toolbar || singleRow
        return VStack(spacing: flat ? EditorToolbarMetrics.contentSpacing : 4) {
            Image(systemName: icon).font(.system(size: flat ? EditorToolbarMetrics.iconSize : 17, weight: .semibold))
            Text(title).font(.system(size: flat ? EditorToolbarMetrics.labelSize : 10, weight: .medium))
                .lineLimit(status == nil ? 1 : 2).minimumScaleFactor(0.75)
                .multilineTextAlignment(.center)
            if let status, !flat {
                Text(status).font(.system(size: 9, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(destructive ? Color.red : emphasized ? AppTheme.accent : flat ? AppTheme.secondaryText : AppTheme.primaryText)
        .frame(width: flat ? EditorToolbarMetrics.width : nil)
        .frame(maxWidth: flat ? nil : .infinity)
        .frame(height: flat ? EditorToolbarMetrics.height : (status == nil ? EditorActionLayout.tileHeight : 66))
        .background(flat ? Color.clear : emphasized ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                    in: RoundedRectangle(cornerRadius: 10))
        .opacity(enabled ? 1 : 0.4)
        .contentShape(Rectangle())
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
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.secondaryText)
            EditorActionGrid(content: content)
        }
    }
}

struct EditorTrackPanelHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var backTitle = "전체 도구"
    let back: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            if backTitle == "취소" {
                EditorHeaderActionButton(.cancel, label: backTitle, action: back)
            } else {
                EditorBackButton(label: backTitle, action: back)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 10))
                    .foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }.frame(minHeight: 44)
    }
}


struct EditorControlTab: View {
    let title: String
    var icon: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }.font(.system(size: 12, weight: selected ? .bold : .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}


// 작업 진행 상태를 공통 글자 크기와 간격으로 표시합니다. 취소 가능한 작업만 별도 취소 동작을 제공합니다.
struct EditorProgressStatus: View {
    let title: String
    var vertical = false
    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ProgressView().tint(AppTheme.accent)
            Text(title).font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
        }.accessibilityElement(children: .combine)
    }
}
