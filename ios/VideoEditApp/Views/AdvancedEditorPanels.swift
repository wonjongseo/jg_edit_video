import SwiftUI
import UIKit
import AVKit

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
                EditorResetRow(title: "위치 및 크기 초기화") {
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
                layerSlider("크기", value: value, range: range, step: 0.01, format: "%.0f%%", multiplier: 100) {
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
                    layerSlider("회전", value: rotation, range: range, step: 1, format: "%.0f°") {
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
                Text(FrameLocalization.text("중앙 0% · 화면 너비/높이 기준 · 화면 밖 이동 가능"))
                    .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                EditorLayerValueSlider(title: "가로 위치", value: EditorPositionCoordinates.offset(point.x), range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) {
                    let current = draft.adjustmentPosition(at: time)
                    draft.setAdjustmentPosition(CGPoint(x: EditorPositionCoordinates.stored($0), y: current.y), at: time)
                }
                EditorLayerValueSlider(title: "세로 위치", value: EditorPositionCoordinates.offset(point.y), range: EditorPositionCoordinates.offsetRange, step: 0.005, format: "%+.0f%%", multiplier: 100, resetValue: 0) {
                    let current = draft.adjustmentPosition(at: time)
                    draft.setAdjustmentPosition(CGPoint(x: current.x, y: EditorPositionCoordinates.stored($0)), at: time)
                }
                Button(FrameLocalization.text("화면 중앙으로 이동")) { draft.setAdjustmentPosition(CGPoint(x: 0.5, y: 0.5), at: time) }.buttonStyle(.bordered)

            case .opacity:
                let value = draft.adjustmentOpacity(at: time)
                layerSlider("불투명도", value: value, range: 0...1, step: 0.01, format: "%.0f%%", multiplier: 100) {
                    draft.setAdjustmentOpacity($0, at: time)
                }
                layerPresets([0.25, 0.5, 0.75, 1], value: value, format: "%.0f%%", multiplier: 100) {
                    draft.setAdjustmentOpacity($0, at: time)
                }

            case .volume:
                layerSlider("음량", value: draft.adjustmentVolume, range: 0...1, step: 0.01, format: "%.0f%%", multiplier: 100) {
                    draft.clip.volume = Float($0)
                }
                layerPresets([0, 0.25, 0.5, 1], value: draft.adjustmentVolume, format: "%.0f%%", multiplier: 100) {
                    draft.clip.volume = Float($0)
                }
                if draft.layer != nil {
                    AllClipsScopeButton(isOn: draft.allLayerVolumes, title: "모든 영상 레이어에 적용") { draft.allLayerVolumes.toggle() }
                }

            case .speed:
                EditorRateControls(rate: draft.clip.speed, range: 0.25...2, presets: [0.25, 0.5, 1, 1.5, 2]) { draft.setLayerSpeed($0) }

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
                valueSlider("크기",value:maskBinding(\.scale),range:0.1...1)
                valueSlider("가로 위치",value:maskBinding(\.x),range:0...1)
                valueSlider("세로 위치",value:maskBinding(\.y),range:0...1)
                valueSlider("가장자리 부드럽게",value:maskBinding(\.feather),range:0...0.2)
                Toggle(FrameLocalization.text("마스크 반전"),isOn:Binding(get:{draft.mask.inverted},set:{ var v=draft.mask;v.inverted=$0;draft.mask=v }))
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
            Toggle(FrameLocalization.text("크로마키 사용"),isOn:Binding(get:{draft.chromaEnabled},set:{ enabled in
                if enabled { let current = draft.chroma; draft.chroma = current } else { draft.disableChroma() }
            })).tint(AppTheme.accent).font(.system(size:13,weight:.semibold))
            if draft.chromaEnabled {
                HStack(spacing:10) {
                    chromaSwatch(.green,r:0,g:1,b:0)
                    chromaSwatch(.blue,r:0,g:0,b:1)
                    chromaSwatch(.red,r:1,g:0,b:0)
                    Spacer()
                    ColorPicker(FrameLocalization.text("사용자 지정"),selection:Binding(get:{
                        let key=draft.chroma
                        return Color(red:key.red,green:key.green,blue:key.blue)
                    },set:{ color in
                        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
                        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else { return }
                        var key=draft.chroma;key.red=Double(r);key.green=Double(g);key.blue=Double(b);draft.chroma=key
                    }),supportsOpacity:false).font(.system(size:12))
                }
                valueSlider("색상 허용 범위",value:chromaBinding(\.tolerance),range:0.01...0.8)
                valueSlider("가장자리",value:chromaBinding(\.softness),range:0.005...0.5)
                valueSlider("색 번짐 억제",value:chromaBinding(\.spill),range:0...1)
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
        }.buttonStyle(.plain).accessibilityLabel(r==1 ? FrameLocalization.text("빨간색") : g==1 ? FrameLocalization.text("초록색") : FrameLocalization.text("파란색"))
    }

    private var cutoutControls: some View {
        VStack(alignment:.leading,spacing:10) {
            choice("끄기",icon:"nosign",selected:draft.clip.automaticCutout == nil) { draft.clip.automaticCutout=nil }
            choice("인물 자동 분리",icon:"person.crop.rectangle",selected:draft.clip.automaticCutout=="person") { draft.clip.automaticCutout="person" }
            choice("피사체 자동 분리",icon:"viewfinder",selected:draft.clip.automaticCutout=="foreground") { draft.clip.automaticCutout="foreground" }
            Text(FrameLocalization.text("기기 내 영상 분석으로 배경을 제거합니다. 피사체·조명에 따라 결과가 달라지며 미리보기와 출력이 느려질 수 있어요. 메인 영상의 배경은 캔버스에서, 영상 레이어의 배경은 아래쪽 영상에서 확인하세요."))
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
            Text(FrameLocalization.text("선택한 영상 자체의 크기·위치·투명도를 움직입니다. 영상 사이를 연결하는 화면 전환과는 달라요."))
                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
            Text(FrameLocalization.text("프리셋을 적용하면 해당 클립의 기존 키프레임을 교체합니다."))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            EditorAnimationChoiceTile(title: "없음", icon: "slash.circle", selected: draft.animationPreset == ClipAnimationPreset.none) {
                selectAnimation(.none)
            }
            ForEach((recent.isEmpty ? [] : [("최근 사용", recent)]) + remaining, id: \.0) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(FrameLocalization.format("%@ · %lld종", FrameLocalization.text(section.0), Int64(section.1.count)))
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
                    EditorLayerValueSlider(title: "애니메이션 길이", value: min(maximum, draft.animationSeconds),
                        range: 0.2...maximum, step: 0.05, format: "%.2f초", resetValue: min(0.8, maximum)) {
                        draft.animate(animation, seconds: $0)
                    }
                } else {
                    Text(FrameLocalization.format("%.2f초", maximum)).foregroundStyle(AppTheme.accent).monospacedDigit()
                }
            }
            Text(FrameLocalization.text("선택하면 자동 재생됩니다. 정지 버튼을 누르거나 프로젝트가 끝날 때까지 이어서 재생하고, 재생 버튼으로 다시 확인할 수 있어요."))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            if draft.originalLayer == nil {
                Text(FrameLocalization.text("시작 효과는 바로 이전 영상의 마지막 최대 2초부터, 종료 효과는 사라지기 시작하는 시점부터 다음 영상까지 이어집니다. 실제 영상 연결은 변경하지 않아요."))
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

enum AdvancedTimeAction: String, Identifiable {
    case curve = "속도 곡선", reverse = "역재생", freeze = "정지 프레임"
    var id:String {rawValue}
}
struct AdvancedTimeRequest: Identifiable {
    let id=UUID()
    let clip:EditClip
    let action:AdvancedTimeAction
    let localTime:Double
    var reverseRetry: ReverseVideoSettings? = nil
    var reverseRetryMessage: String? = nil
}
enum AdvancedTimeChoice {
    case curve(SpeedCurve), reverse(ReverseVideoSettings), freeze(Double)
}

struct AdvancedTimePanel: View {
    @Environment(\.locale) private var frameDisplayLocale
    let request:AdvancedTimeRequest
    let apply:(AdvancedTimeChoice)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var curve:SpeedCurve
    @State private var freezeDuration=2.0
    @State private var selectedPoint=2
    @State private var reverseSettings = ReverseVideoSettings()
    init(request:AdvancedTimeRequest,apply:@escaping (AdvancedTimeChoice)->Void) {
        self.request=request;self.apply=apply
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
                        info("arrow.uturn.backward","영상을 뒤에서 앞으로 재생합니다.",
                             "한 구간 30초까지 지원합니다. 역재생 영상의 원본 소리는 음소거되며 독립 오디오 트랙은 유지됩니다.")
                        if let message = request.reverseRetryMessage {
                            Text(FrameLocalization.text(message)).font(.caption).foregroundStyle(.orange)
                        }
                        Text(FrameLocalization.text("해상도")).font(.subheadline)
                        Picker(FrameLocalization.text("해상도"), selection: $reverseSettings.quality) {
                            Text(FrameLocalization.text("원본")).tag(Optional<ExportQuality>.none)
                            ForEach(ExportQuality.allCases) { quality in Text(FrameLocalization.text(quality.title)).tag(Optional(quality)) }
                        }.pickerStyle(.menu)
                        Text(FrameLocalization.text("프레임 속도")).font(.subheadline)
                        Picker(FrameLocalization.text("프레임 속도"), selection: $reverseSettings.frameRate) {
                            ForEach(ReverseVideoSettings.frameRates, id: \.self) { fps in
                                Text(verbatim: fps == 0 ? FrameLocalization.text("원본") : "\(fps) fps").tag(fps)
                            }
                        }.pickerStyle(.menu)
                        if request.clip.duration>30 { Text(FrameLocalization.text("30초 이하로 분할한 뒤 다시 시도해 주세요.")).foregroundStyle(.orange).font(.footnote) }
                    case .freeze:
                        info("snowflake","현재 재생 위치의 프레임을 정지 영상으로 삽입합니다.",
                             "정지 구간에는 원본 소리가 추가되지 않으며 뒤쪽 편집 구간은 정지 길이만큼 이동합니다.")
                        HStack { Text(FrameLocalization.text("정지 길이"));Spacer();Text(FrameLocalization.format("%.1f초",freezeDuration)).foregroundStyle(AppTheme.accent) }
                        Slider(value:$freezeDuration,in:0.5...10,step:0.5).tint(AppTheme.accent)
                        HStack {
                            ForEach([1.0,2,3,5,10],id:\.self) { seconds in
                                Button(FrameLocalization.format("%@초", String(describing: Int(seconds)))) {freezeDuration=seconds}
                                    .font(.caption).buttonStyle(.bordered).tint(freezeDuration==seconds ? AppTheme.accent : AppTheme.secondaryText)
                            }
                        }
                    }
                    Text(FrameLocalization.text("확정 시 원본을 보존하고 새 편집 영상을 생성합니다. 실행 취소로 이전 상태로 돌아갈 수 있습니다."))
                        .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
                }.padding(16)
            }.background(AppTheme.background)
                .navigationTitle(Text(FrameLocalization.text(request.action.rawValue))).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { EditorHeaderActionButton(.cancel, label: "시간 편집 취소") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        EditorHeaderActionButton(.confirm, label: FrameLocalization.format("%@ 편집 완료", FrameLocalization.text(request.action.rawValue))) {
                            switch request.action {
                            case .curve: apply(.curve(curve))
                            case .reverse: apply(.reverse(reverseSettings))
                            case .freeze: apply(.freeze(freezeDuration))
                            }
                        }.disabled(request.action == .reverse && request.clip.duration > 30.0001)
                    }
                }
        }
    }

    private var curveControls: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(FrameLocalization.text("예상 길이")).font(.system(size:12,weight:.medium))
                Spacer()
                Text(FrameLocalization.format("%.2f초 → %.2f초",request.clip.duration,curve.duration(from:request.clip.start,to:request.clip.end)))
                    .font(.system(size:14,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
            }
            curveGraph.frame(height:200)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(SpeedCurve.presets.indices,id:\.self) { index in
                        let preset=SpeedCurve.presets[index]
                        Button(FrameLocalization.text(preset.0)){ curve.rates=preset.1 }
                            .font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                    }
                }
            }
            HStack { Text(FrameLocalization.format("제어점 %lld/5", Int64(selectedPoint + 1)));Spacer();Text(verbatim: String(format:"%.2f×",curve.rates[selectedPoint])).foregroundStyle(AppTheme.accent) }
                .font(.system(size:13,weight:.semibold))
            Slider(value:Binding(get:{curve.rates[selectedPoint]},set:{curve.rates[selectedPoint]=$0}),in:0.25...4,step:0.05)
                .tint(AppTheme.accent)
            Text(FrameLocalization.text("그래프의 점을 위아래로 끌어 각 구간 속도를 바꿔 보세요.")).font(.caption).foregroundStyle(AppTheme.secondaryText)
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
        case .create: return "새 프로젝트 · 템플릿"
        case .editor: return "프로젝트 템플릿"
        case .defaults: return "기본 템플릿"
        case .manage: return "나만의 템플릿"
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
                            Text(FrameLocalization.text("화면 비율·필터·전환·움직임 등 스타일을 교체합니다. 기존 미디어·오디오·텍스트·스티커는 유지되며 실행 취소할 수 있어요."))
                                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                            Button {
                                renameTarget = nil; nameDraft = ""; showSave = true
                            } label: {
                                Label(FrameLocalization.text("현재 스타일을 내 템플릿으로 저장"), systemImage: "plus.rectangle.on.rectangle")
                                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                                    .background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).disabled(project?.clips.isEmpty != false)
                        }
                        if mode == .create {
                            Text(FrameLocalization.text("원하는 스타일을 선택한 다음 영상·사진을 가져오세요. 기본 편집은 효과 없이 시작합니다."))
                                .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText)
                        }
                        if mode == .defaults {
                            Button { selectedID = ProjectTemplateChoice.askID } label: {
                                HStack {
                                    Image(systemName: "list.bullet.rectangle").font(.title2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(FrameLocalization.text("매번 선택")).font(.system(size: 14, weight: .semibold))
                                        Text(FrameLocalization.text("새 프로젝트마다 템플릿 선택 화면 표시")).font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: selectedID == ProjectTemplateChoice.askID ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedID == ProjectTemplateChoice.askID ? AppTheme.accent : AppTheme.secondaryText)
                                }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).accessibilityAddTraits(selectedID == ProjectTemplateChoice.askID ? .isSelected : [])
                        }
                        if mode != .manage {
                            if !recentTemplates.isEmpty {
                                Text(FrameLocalization.text("최근 사용")).font(.system(size: 13, weight: .bold))
                                templateGrid(recentTemplates)
                            }
                            let remaining = builtInChoices.filter { !recentTemplateIDs.contains($0.id) }
                            if !remaining.isEmpty {
                                Text(FrameLocalization.text("기본 제공 템플릿")).font(.system(size: 13, weight: .bold))
                                templateGrid(remaining)
                            }
                        }
                        if mode == .manage || users.contains(where: { !recentTemplateIDs.contains(ProjectTemplateChoice.user($0).id) }) {
                            Text(FrameLocalization.text("나만의 템플릿")).font(.system(size: 13, weight: .bold))
                            if users.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "rectangle.stack").font(.title)
                                    Text(FrameLocalization.text("저장된 템플릿이 없어요"))
                                    Text(FrameLocalization.text("편집 화면의 템플릿 메뉴에서 현재 스타일을 저장할 수 있습니다.")).font(.caption)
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
                        EditorHeaderActionButton(.cancel, label: "템플릿 닫기") { dismiss() }
                    }
                    if mode == .editor || mode == .defaults {
                        ToolbarItem(placement: .confirmationAction) {
                            EditorHeaderActionButton(.confirm, label: "템플릿 선택 완료") {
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
                .alert(FrameLocalization.text(renameTarget == nil ? "내 템플릿 저장" : "템플릿 이름 변경"), isPresented: $showSave) {
                    TextField(FrameLocalization.text("템플릿 이름"), text: $nameDraft)
                    Button(FrameLocalization.text("취소"), role: .cancel) { renameTarget = nil }
                    Button(FrameLocalization.text("저장")) { saveOrRename() }
                } message: {
                    Text(verbatim: renameTarget != nil ? FrameLocalization.text("새 이름을 입력하세요.") : FrameLocalization.text("선택한 클립의 스타일과 프로젝트 비율·전환을 저장합니다. 원본 미디어, 사용자 LUT, 사진 배경은 저장하지 않습니다."))
                }
                .confirmationDialog(FrameLocalization.text("템플릿을 삭제할까요?"), isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
                    Button(FrameLocalization.text("삭제"), role: .destructive) { removeTemplate() }
                    Button(FrameLocalization.text("취소"), role: .cancel) { deleteTarget = nil }
                } message: { Text(FrameLocalization.text("기존 프로젝트는 변경되지 않습니다.")) }
                .alert(FrameLocalization.text("템플릿"), isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                    Button(FrameLocalization.text("확인"), role: .cancel) {}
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
                            Button(FrameLocalization.text("이름 변경"), systemImage: "pencil") { renameTarget = user.id; nameDraft = user.name; showSave = true }
                            Button(FrameLocalization.text("삭제"), systemImage: "trash", role: .destructive) { deleteTarget = user }
                        } label: {
                            Image(systemName: "ellipsis.circle.fill").font(.system(size: 21))
                                .foregroundStyle(.white).shadow(radius: 3).frame(width: 44, height: 44)
                        }.accessibilityLabel(FrameLocalization.format("%@ 관리", user.name))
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
                Toggle(FrameLocalization.text("인트로 타이틀 새로 추가"), isOn: $addTitle).font(.system(size: 12))
            }
            if mode == .create {
                Toggle(FrameLocalization.text("이 템플릿을 기본값으로 설정"), isOn: $remember).font(.system(size: 12))
            }
            if mode == .editor {
                if selectedID == ProjectTemplateChoice.basicID {
                    Text(FrameLocalization.text("기본 편집은 화면 비율·필터·전환·영상 움직임을 초기화합니다."))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Button {
                    showPreview = true
                } label: {
                    Label(FrameLocalization.text("내 영상 스타일 미리보기"), systemImage: "play.rectangle")
                        .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 39)
                }.buttonStyle(.bordered).disabled(selected == nil || project?.clips.isEmpty != false)
            }
            if mode == .defaults {
                Text(verbatim: selectedID == ProjectTemplateChoice.askID ? FrameLocalization.text("편집 시작 시 매번 선택할 수 있어요.") : FrameLocalization.text("다음 새 프로젝트에 자동 적용됩니다."))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            }
            if mode == .create {
                Button {
                    complete(TemplateSelection(id: selectedID, choice: selected, addTitle: selected?.supportsIntro == true && addTitle, remember: remember))
                } label: {
                    Label(FrameLocalization.text("영상·사진 선택"), systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain).disabled(!canConfirm)
            }
        }.tint(AppTheme.accent).padding(12).background(AppTheme.surface)
    }

    private func saveOrRename() {
        let name = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !name.isEmpty else { errorText = "템플릿 이름을 입력해 주세요."; return }
        var values = users
        if let id = renameTarget, let index = values.firstIndex(where: { $0.id == id }) {
            values[index].name = name
        } else if let project, !project.clips.isEmpty {
            let item = UserEditTemplate(name: name, project: project, clipID: sourceClipID)
            values.append(item); selectedID = ProjectTemplateChoice.user(item).id
        } else { return }
        guard let data = ProjectTemplateChoice.encodeUsers(values) else { errorText = "저장하지 못했어요."; return }
        userData = data; renameTarget = nil
    }

    private func removeTemplate() {
        guard let item = deleteTarget else { return }
        let id = ProjectTemplateChoice.user(item).id
        guard let data = ProjectTemplateChoice.encodeUsers(users.filter { $0.id != item.id }) else { errorText = "삭제하지 못했어요."; return }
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
                else if loading { ProgressView(FrameLocalization.text("미리보기 준비 중…")).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { VideoPlayer(player: player).frame(maxWidth: .infinity, maxHeight: .infinity) }
                Text(FrameLocalization.text("영상 스타일 미리보기 · 텍스트·스티커는 편집 화면에서 확인할 수 있습니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }.padding(12).background(AppTheme.background)
                .navigationTitle(FrameLocalization.text("적용 전 미리보기")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        EditorHeaderActionButton(.cancel, label: "미리보기 닫기") { player.pause(); dismiss() }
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
                        parameter("무음 기준", value: $options.silenceThresholdDB, range: -60 ... -24, step: 1, format: "%.0f dBFS")
                        parameter("최소 무음 길이", value: $options.minimumSilence, range: 0.4 ... 2, step: 0.05, format: "%.2f초")
                        parameter("음성 보호 여백", value: $options.silencePadding, range: 0.05 ... 0.3, step: 0.01, format: "%.2f초")
                    } else if mode == .transients {
                        parameter("최소 분할 간격", value: $options.transientSpacing, range: 0.2 ... 2, step: 0.05, format: "%.2f초")
                    } else if mode == .highlights {
                        parameter("목표 유지 비율", value: $options.highlightFraction, range: 0.2 ... 0.8, step: 0.05, format: "%.2f")
                        Text(FrameLocalization.text("화면 움직임과 음량 변화가 큰 구간을 우선 선택합니다. 실제 남는 길이는 후보에 따라 달라집니다."))
                    } else {
                        Text(FrameLocalization.text("선택 구간의 실제 오디오 믹스에서 반복 리듬을 추정합니다. 박자는 검토 후 적용할 수 있습니다."))
                    }
                    Text(FrameLocalization.text("원본 파일은 변경하지 않습니다. 분석 후 원하는 후보만 적용하세요."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(FrameLocalization.text("기본값 복원")) { options = SmartClipAnalysisOptions() }
                }
            }
            .navigationTitle(Text(FrameLocalization.text(mode.rawValue)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(FrameLocalization.text("취소"), action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button(FrameLocalization.text("분석 시작")) { onAnalyze(options.validated) } }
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
    @Environment(\.locale) private var frameDisplayLocale
    let plan: SmartClipEditPlan
    let onApply: (SmartClipEditPlan) -> Void
    let onCancel: () -> Void
    @State private var included: Set<Int>

    init(plan: SmartClipEditPlan, onApply: @escaping (SmartClipEditPlan) -> Void, onCancel: @escaping () -> Void) {
        self.plan = plan
        self.onApply = onApply
        self.onCancel = onCancel
        _included = State(initialValue: Set(plan.reviewCandidates.indices))
    }

    var body: some View {
        let _ = frameDisplayLocale
        let candidates = plan.reviewCandidates
        let reviewed = plan.reviewed(including: included)
        NavigationStack {
            List {
                Section(FrameLocalization.text("분석 결과")) {
                    if let reviewed {
                        if plan.mode.removesTime {
                            Text(FrameLocalization.format("선택 결과 · %.2f초 제거 · %lld개 구간 유지", reviewed.removedDuration, reviewed.ranges.count))
                        } else {
                            Text(FrameLocalization.format("선택 결과 · %lld개 경계에서 분할", reviewed.ranges.count - 1))
                        }
                    } else {
                        Text(FrameLocalization.text("적용할 후보를 선택해 주세요."))
                    }
                    Text(FrameLocalization.text("잠긴 레이어의 시간 위치와 원본 파일은 보존합니다. 선택만으로 프로젝트를 변경하지 않습니다."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(plan.mode.removesTime ? FrameLocalization.text("제거 후보") : FrameLocalization.text("분할 후보")) {
                    HStack {
                        Button(FrameLocalization.text("전체 선택")) { included = Set(candidates.indices) }
                        Spacer()
                        Button(FrameLocalization.text("전체 해제")) { included.removeAll() }
                    }.buttonStyle(.borderless)
                    ForEach(candidates.indices, id: \.self) { index in
                        let candidate = candidates[index]
                        Toggle(isOn: Binding(get: { included.contains(index) }, set: { enabled in
                            if enabled { included.insert(index) } else { included.remove(index) }
                        })) {
                            HStack {
                                Text(verbatim: candidate.lowerBound.timeLabel + (plan.mode.removesTime ? " – " + candidate.upperBound.timeLabel : ""))
                            }.monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle(Text(FrameLocalization.text(plan.mode.rawValue)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(FrameLocalization.text("취소"), action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(FrameLocalization.text("적용")) { if let reviewed { onApply(reviewed) } }.disabled(reviewed == nil)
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
