import SwiftUI
import UIKit

struct AdvancedVisualControls: View {
    @Binding var draft: AdvancedVisualDraft
    @Binding var tab: AdvancedVisualTab
    @State private var animation: ClipAnimationPreset?
    @State private var animationDuration = 0.8

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {
                    ForEach(AdvancedVisualTab.allCases.filter { $0 != .blend || draft.layer != nil }) { item in
                        Button { tab = item } label:{
                            Text(item.rawValue).font(.system(size:12,weight:.semibold)).padding(.horizontal,12).frame(height:36)
                                .foregroundStyle(tab == item ? AppTheme.accentForeground : AppTheme.primaryText)
                                .background(tab == item ? AppTheme.accent : AppTheme.elevated,in:RoundedRectangle(cornerRadius:9))
                        }.buttonStyle(.plain)
                    }
                }
            }
            switch tab {
            case .mask: maskControls
            case .chroma: chromaControls
            case .cutout: cutoutControls
            case .blend: blendControls
            case .animation: animationControls
            }
        }.padding(12).foregroundStyle(AppTheme.primaryText)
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
                Toggle("마스크 반전",isOn:Binding(get:{draft.mask.inverted},set:{ var v=draft.mask;v.inverted=$0;draft.mask=v }))
                    .tint(AppTheme.accent).font(.system(size:13,weight:.medium))
                Button("위치 및 크기 초기화") { var v=AdvancedMask();v.shape=draft.mask.shape;draft.mask=v }
                    .font(.system(size:12,weight:.medium)).foregroundStyle(AppTheme.accent)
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
            Toggle("크로마키 사용",isOn:Binding(get:{draft.chromaEnabled},set:{ enabled in
                if enabled { let current = draft.chroma; draft.chroma = current } else { draft.disableChroma() }
            })).tint(AppTheme.accent).font(.system(size:13,weight:.semibold))
            if draft.chromaEnabled {
                HStack(spacing:10) {
                    chromaSwatch(.green,r:0,g:1,b:0)
                    chromaSwatch(.blue,r:0,g:0,b:1)
                    chromaSwatch(.red,r:1,g:0,b:0)
                    Spacer()
                    ColorPicker("사용자 지정",selection:Binding(get:{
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
        }.buttonStyle(.plain).accessibilityLabel(r==1 ? "빨간색" : g==1 ? "초록색" : "파란색")
    }

    private var cutoutControls: some View {
        VStack(alignment:.leading,spacing:10) {
            choice("끄기",icon:"nosign",selected:draft.clip.automaticCutout == nil) { draft.clip.automaticCutout=nil }
            choice("인물 자동 분리",icon:"person.crop.rectangle",selected:draft.clip.automaticCutout=="person") { draft.clip.automaticCutout="person" }
            choice("피사체 자동 분리",icon:"viewfinder",selected:draft.clip.automaticCutout=="foreground") { draft.clip.automaticCutout="foreground" }
            Text("기기 내 영상 분석으로 배경을 제거합니다. 피사체·조명에 따라 결과가 달라지며 미리보기와 출력이 느려질 수 있어요. 메인 영상의 배경은 캔버스에서, 영상 레이어의 배경은 아래쪽 영상에서 확인하세요.")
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
            valueSlider("레이어 불투명도",value:Binding(get:{draft.layer?.opacity ?? 1},set:{
                draft.layer?.opacity=$0; draft.layer?.opacityMotion=nil
            }),range:0...1)
        }
    }

    private var animationControls: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("프리셋을 적용하면 해당 클립의 기존 키프레임을 교체합니다.").font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
                ForEach(ClipAnimationPreset.allCases) { item in
                    choice(item.rawValue,icon:"sparkles",selected:animation==item) {
                        animation=item;draft.animate(item,seconds:animationDuration)
                    }
                }
            }
            HStack {
                Text("애니메이션 길이")
                Spacer()
                Text(String(format:"%.1f초",animationDuration)).foregroundStyle(AppTheme.accent).monospacedDigit()
            }.font(.system(size:12,weight:.medium))
            Slider(value:$animationDuration,in:0.2...3,step:0.1)
                .tint(AppTheme.accent)
                .onChange(of:animationDuration) { _, value in
                    if let animation { draft.animate(animation,seconds:value) }
                }
        }
    }

    private func valueSlider(_ title:String,value:Binding<Double>,range:ClosedRange<Double>) -> some View {
        VStack(spacing:3) {
            HStack {
                Text(title).font(.system(size:12,weight:.medium))
                Spacer()
                Text(String(format:"%.0f%%",value.wrappedValue*100))
                    .font(.system(size:12,weight:.semibold,design:.monospaced)).foregroundStyle(AppTheme.accent)
            }
            Slider(value:value,in:range,step:0.005).tint(AppTheme.accent)
        }
    }

    private func choice(_ title:String,icon:String,selected:Bool,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(spacing:5) {
                Image(systemName:icon).font(.system(size:18,weight:.medium))
                Text(title).font(.system(size:11,weight:.medium)).lineLimit(1).minimumScaleFactor(0.7)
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
}
enum AdvancedTimeChoice {
    case curve(SpeedCurve), reverse, freeze(Double)
}

struct AdvancedTimePanel: View {
    let request:AdvancedTimeRequest
    let apply:(AdvancedTimeChoice)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var curve:SpeedCurve
    @State private var freezeDuration=2.0
    @State private var selectedPoint=2
    init(request:AdvancedTimeRequest,apply:@escaping (AdvancedTimeChoice)->Void) {
        self.request=request;self.apply=apply
        _curve=State(initialValue:SpeedCurve(rates:Array(repeating:min(2,max(0.25,request.clip.speed)),count:5)))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    switch request.action {
                    case .curve: curveControls
                    case .reverse:
                        info("arrow.uturn.backward","영상을 뒤에서 앞으로 재생합니다.",
                             "최대 1080p · 30fps · 한 구간 30초까지. 역재생 영상의 원본 소리는 음소거되며 독립 오디오 트랙은 그대로 유지됩니다.")
                        if request.clip.duration>30 { Text("30초 이하로 분할한 뒤 다시 시도해 주세요.").foregroundStyle(.orange).font(.footnote) }
                    case .freeze:
                        info("snowflake","현재 재생 위치의 프레임을 정지 영상으로 삽입합니다.",
                             "정지 구간에는 원본 소리가 추가되지 않으며 뒤쪽 편집 구간은 정지 길이만큼 이동합니다.")
                        HStack { Text("정지 길이");Spacer();Text(String(format:"%.1f초",freezeDuration)).foregroundStyle(AppTheme.accent) }
                        Slider(value:$freezeDuration,in:0.5...10,step:0.5).tint(AppTheme.accent)
                        HStack {
                            ForEach([1.0,2,3,5,10],id:\.self) { seconds in
                                Button("\(Int(seconds))초") {freezeDuration=seconds}
                                    .font(.caption).buttonStyle(.bordered).tint(freezeDuration==seconds ? AppTheme.accent : AppTheme.secondaryText)
                            }
                        }
                    }
                    Text("확정 시 원본을 보존하고 새 편집 영상을 생성합니다. 실행 취소로 이전 상태로 돌아갈 수 있습니다.")
                        .font(.system(size:11)).foregroundStyle(AppTheme.secondaryText)
                }.padding(16)
            }.background(AppTheme.background)
                .navigationTitle(request.action.rawValue).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { EditorHeaderActionButton(.cancel, label: "시간 편집 취소") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        EditorHeaderActionButton(.confirm, label: request.action.rawValue + " 편집 완료") {
                            switch request.action {
                            case .curve: apply(.curve(curve))
                            case .reverse: apply(.reverse)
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
                Text("예상 길이").font(.system(size:12,weight:.medium))
                Spacer()
                Text(String(format:"%.2f초 → %.2f초",request.clip.duration,curve.duration(from:request.clip.start,to:request.clip.end)))
                    .font(.system(size:14,weight:.bold,design:.monospaced)).foregroundStyle(AppTheme.accent)
            }
            curveGraph.frame(height:200)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(SpeedCurve.presets.indices,id:\.self) { index in
                        let preset=SpeedCurve.presets[index]
                        Button(preset.0){ curve.rates=preset.1 }
                            .font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                    }
                }
            }
            HStack { Text("제어점 \(selectedPoint+1)/5");Spacer();Text(String(format:"%.2f×",curve.rates[selectedPoint])).foregroundStyle(AppTheme.accent) }
                .font(.system(size:13,weight:.semibold))
            Slider(value:Binding(get:{curve.rates[selectedPoint]},set:{curve.rates[selectedPoint]=$0}),in:0.25...4,step:0.05)
                .tint(AppTheme.accent)
            Text("그래프의 점을 위아래로 끌어 각 구간 속도를 바꿔 보세요.").font(.caption).foregroundStyle(AppTheme.secondaryText)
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
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(AppTheme.secondaryText)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:14))
    }
}

struct EditingTemplatesPanel: View {
    let apply:(EditTemplate,Bool)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected:EditTemplate?
    @State private var addTitle=true
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text("프로젝트의 화면 비율, 필터, 전환, 영상 애니메이션을 한 번에 적용합니다. 기존 수동 설정은 교체되지만 실행 취소로 복원할 수 있어요.")
                        .font(.system(size:12)).foregroundStyle(AppTheme.secondaryText)
                    LazyVGrid(columns:[GridItem(.flexible(),spacing:8),GridItem(.flexible(),spacing:8)],spacing:8) {
                        ForEach(EditTemplate.catalog) { item in
                            Button {selected=item} label:{
                                VStack(alignment:.leading,spacing:8) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius:9).fill(LinearGradient(colors:[AppTheme.accent.opacity(0.45),AppTheme.surface],startPoint:.topLeading,endPoint:.bottomTrailing))
                                        VStack { Image(systemName:"film.stack").font(.system(size:25));Text(item.ratio).font(.system(size:11,weight:.bold)) }
                                            .foregroundStyle(AppTheme.primaryText)
                                    }.frame(height:75)
                                    Text(item.name).font(.system(size:13,weight:.semibold))
                                    Text(item.detail).font(.system(size:10)).foregroundStyle(AppTheme.secondaryText).lineLimit(2)
                                }.padding(8).frame(maxWidth:.infinity,alignment:.leading)
                                    .background(AppTheme.elevated,in:RoundedRectangle(cornerRadius:10))
                                    .overlay(RoundedRectangle(cornerRadius:10).stroke(selected==item ? AppTheme.accent : .clear,lineWidth:2))
                            }.buttonStyle(.plain)
                        }
                    }
                    Toggle("인트로 타이틀 추가",isOn:$addTitle).tint(AppTheme.accent)
                }.padding(16)
            }.background(AppTheme.background).navigationTitle("편집 템플릿").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { EditorHeaderActionButton(.cancel, label: "템플릿 선택 취소") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) { EditorHeaderActionButton(.confirm, label: "템플릿 적용") { if let selected { apply(selected,addTitle) } }.disabled(selected==nil) }
                }
        }
    }
}
