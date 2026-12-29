import SwiftUI
import UIKit
import Photos
import AVFoundation
import CoreGraphics
import UniformTypeIdentifiers
import ImageIO

struct FrameArtworkRequest: Identifiable {
    let id = UUID()
    let revision: EditorProjectState
    let time: Double
    let drawing: Bool
    let item: CanvasOverlay?
    var initialFreeze = false
    var project: EditProject { revision.project }
}

// 합성 프레임은 UI/선택 테두리를 포함하지 않는다. 임시 파일만 공유하고 원본은 보존한다.
struct FrameCaptureWorkspace: View {
    let request: FrameArtworkRequest
    let library: ProjectLibrary
    let insert: (URL, Bool, Double, Double?) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var quality: ExportQuality = .p1080
    @State private var jpeg = false
    @State private var sourceOnly = false
    @State private var freezeMode = false
    @State private var freezeSeconds = 3.0
    @State private var selectedTime: Double?
    private var captureTime: Double { selectedTime ?? request.time }
    private var freezeClip: EditClip? {
        guard let clip = request.revision.mainClipIndex.clip(at: captureTime), !clip.isStillImage,
              clip.compoundGroupID == nil, clip.subjectMosaic == nil, clip.subjectReframe == nil,
              clip.stabilization == nil, clip.interpolationOriginalFile == nil, clip.multicam == nil else { return nil }
        return clip
    }
    @State private var image: CGImage?
    @State private var error: String?
    @State private var busy = false
    @State private var rendering = true
    @State private var retry = UUID()
    @State private var snackbar: EditorSnackbarNotice?
    @State private var shareURL: URL?
    @State private var actionTask: Task<Void,Never>?
    @State private var temporaryFiles: [URL] = []
    var body: some View {
        VStack(spacing:12) {
            EditorWorkspaceHeader(title:AppString.frameTools.rawValue) {
                EditorHeaderActionButton(.cancel, label:AppString.close.rawValue) { dismiss() }.disabled(busy)
            } trailing: { EmptyView() }
            ScrollView {
                VStack(spacing:12) {
                    ZStack {
                        Color.black
                        if let image { Image(decorative:image,scale:1).resizable().scaledToFit() }
                        else if rendering { ProgressView().tint(.white) }
                    }.frame(height:260).clipShape(RoundedRectangle(cornerRadius:12))
                    Picker(AppString.frameTools.localized, selection: $freezeMode) {
                        Text(AppString.frameCapture.localized).tag(false)
                        Text(AppString.freezeFrame.localized).tag(true).disabled(freezeClip == nil)
                    }.pickerStyle(.segmented).disabled(busy || freezeClip == nil)
                    HStack { Text(AppString.captureTime.localized); Spacer(); Text(verbatim:captureTime.timeLabel).monospacedDigit() }
                    if freezeMode, let clip = freezeClip, let start = request.revision.mainClipIndex.start(of: clip.id) {
                        Slider(value: Binding(get: { captureTime }, set: { selectedTime = $0 }),
                               in: start...max(start + 0.000001, start + clip.duration - 0.000001))
                            .disabled(busy)
                        HStack {
                            Text(AppString.freezeDuration.localized); Spacer()
                            EditorNumericValueButton(label: AppString.freezeDuration.rawValue, value: freezeSeconds,
                                range: 0.5...60, format: "%.1f", multiplier: 1, resetValue: 3, onChange: { freezeSeconds = $0 })
                        }
                        Slider(value: $freezeSeconds, in: 0.5...60, step: 0.5).disabled(busy)
                        HStack { ForEach([1.0,3,5,10,30,60], id: \.self) { value in
                            Button { freezeSeconds = value } label: { Text(verbatim: String(Int(value))) }
                                .buttonStyle(.bordered)
                        } }.disabled(busy)
                    }
                    HStack {
                        Text(AppString.resolution.localized); Spacer()
                        Picker(AppString.resolution.localized,selection:$quality) {
                            ForEach(ExportQuality.allCases) { q in Text(verbatim:q.title).tag(q) }
                        }.disabled(busy)
                    }
                    if let image {
                        Text(verbatim:"\(image.width) × \(image.height)").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                    if !freezeMode { Picker(AppString.frameCapture.localized, selection: $sourceOnly) {
                        Text(AppString.captureCompositeFrame.localized).tag(false)
                        Text(AppString.captureSourceFrame.localized).tag(true)
                    }.pickerStyle(.segmented).disabled(busy) }
                    Picker(AppString.captureFormat.localized,selection:$jpeg) {
                        Text(verbatim:"PNG").tag(false); Text(verbatim:"JPEG").tag(true) // l10n-ignore: standard image format names
                    }.pickerStyle(.segmented).disabled(busy)
                    if let error {
                        Text(verbatim:error).font(.footnote).foregroundStyle(.orange)
                        if image == nil { Button(AppString.retry.localized) { retry = UUID() } }
                    }
                    if busy { ProgressView() }
                }.padding(.horizontal,12)
            }
            HStack(spacing:4) {
                if freezeMode {
                    action(.freezeFrame, "snowflake") { url in
                        if await insert(url, true, captureTime, freezeSeconds) { dismiss() } else { throw ExportError.exportFailed }
                    }
                } else {
                action(.saveToPhotos, "square.and.arrow.down") { url in
                    let status = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
                    guard status == .authorized || status == .limited else { throw ExportError.exportFailed }
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL:url)
                    }
                    showCaptureSnackbar(AppString.savedToPhotos.localized, icon: "checkmark.circle.fill")
                }
                action(.captureInsertMain,"film") { url in
                    if await insert(url, true, captureTime, nil) { dismiss() } else { throw ExportError.exportFailed }
                }
                action(.addVideoLayer,"plus.rectangle.on.rectangle") { url in
                    if await insert(url, false, captureTime, nil) { dismiss() } else { throw ExportError.exportFailed }
                }
                action(.share_ab8864,"square.and.arrow.up") { url in shareURL = url }
                }
            }.padding(.horizontal,12).padding(.bottom,8)
        }.background(AppTheme.background).interactiveDismissDisabled(busy)
            .overlay(alignment: .top) {
                if let snackbar {
                    EditorSnackbarBanner(notice: snackbar)
                        .padding(.horizontal, 16).padding(.top, 62)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .task(id: snackbar?.id) {
                guard let id = snackbar?.id else { return }
                do { try await Task.sleep(for: .milliseconds(2000)) } catch { return }
                guard !Task.isCancelled, snackbar?.id == id else { return }
                withAnimation(.easeOut(duration: 0.18)) { snackbar = nil }
            }
            .onAppear { freezeMode = request.initialFreeze && freezeClip != nil }
            .task(id: "\(quality.rawValue)|\(retry.uuidString)|\(sourceOnly)|\(freezeMode)|\(captureTime)") {
                image = nil; error = nil; snackbar = nil; rendering = true
                do {
                    let rendered: CGImage
                    if sourceOnly || freezeMode { rendered = try await renderSource() }
                    else { rendered = try await FrameCaptureService.render(project:request.project,library:library,time:captureTime,quality:quality,full:true) }
                    try Task.checkCancellation()
                    image = rendered; rendering = false
                } catch is CancellationError {} catch { self.error = error.localizedDescription; rendering = false }
            }
            .sheet(isPresented:Binding(get:{ shareURL != nil },set:{ if !$0 { shareURL=nil } })) {
                if let shareURL { CaptureShareView(url:shareURL) }
            }
            .onDisappear { actionTask?.cancel(); for file in temporaryFiles { try? FileManager.default.removeItem(at:file) } }
    }

    private func renderSource() async throws -> CGImage {
        var start = 0.0
        for (index, clip) in request.project.clips.enumerated() {
            let end = start + clip.duration
            if captureTime < end || index == request.project.clips.count - 1 {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: library.mediaURL(for: clip, projectID: request.project.id)))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: CGFloat(quality.longEdge), height: CGFloat(quality.longEdge))
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                let local = min(clip.duration, max(0, captureTime - start))
                let source = clip.isStillImage ? 0 : min(max(clip.start, clip.end - 0.001), clip.start + local * min(10, max(0.1, clip.speed)))
                let (frame, _) = try await generator.image(at: CMTime(seconds: source, preferredTimescale: 60000))
                return frame
            }
            start = end
        }
        throw ExportError.exportFailed
    }

    private func showCaptureSnackbar(_ message: String, icon: String) {
        withAnimation(.easeOut(duration: 0.18)) { snackbar = EditorSnackbarNotice(message: message, icon: icon) }
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func action(_ title:AppString,_ icon:String, perform:@escaping @MainActor (URL) async throws -> Void) -> some View {
        Button {
            guard let image, !busy else { return }
            busy = true; error = nil
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("FRAME-\(UUID().uuidString).\(jpeg ? "jpg" : "png")")
            temporaryFiles.append(url)
            let type = jpeg ? UTType.jpeg : UTType.png
            actionTask = Task { @MainActor in
                defer { busy=false; actionTask=nil }
                do {
                    let work = Task.detached(priority:.userInitiated) {
                        guard let out = CGImageDestinationCreateWithURL(url as CFURL,type.identifier as CFString,1,nil) else { throw ExportError.exportFailed }
                        CGImageDestinationAddImage(out,image,[kCGImageDestinationLossyCompressionQuality:0.95] as CFDictionary)
                        guard CGImageDestinationFinalize(out) else { throw ExportError.exportFailed }
                    }
                    try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                    try Task.checkCancellation()
                    try await perform(url)
                } catch is CancellationError {} catch {
                    self.error=error.localizedDescription
                    if title == .saveToPhotos { showCaptureSnackbar(AppString.saveFailedRetry.localized, icon: "exclamationmark.triangle") }
                }
            }
        } label: { EditorActionTile(title:title.rawValue,icon:icon) }
            .buttonStyle(.plain).frame(maxWidth:.infinity).disabled(image == nil || busy || rendering)
    }
}

private struct CaptureShareView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems:[url],applicationActivities:nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// 직접 입력은 완성된 획만 상태로 넘긴다. 펜 압력/마우스/손가락은 같은 좌표 모델을 사용.
private struct DrawingInputSurface: UIViewRepresentable {
    let document: DrawingDocument
    let tool: DrawingTool
    let color: String
    let width: Double
    let opacity: Double
    let onStroke: (DrawingStroke) -> Void
    let onErase: (DrawingPoint,CGSize) -> Void
    let onSample: (DrawingPoint) -> Void
    let onLimit: () -> Void

    func makeUIView(context: Context) -> Surface { Surface(frame:.zero) }
    func updateUIView(_ view: Surface, context: Context) {
        if view.document != document { view.document = document; view.base = nil }
        view.tool=tool; view.color=color; view.width=width; view.opacityValue=opacity
        view.onStroke=onStroke; view.onErase=onErase; view.onSample=onSample; view.onLimit=onLimit
        view.setNeedsDisplay()
    }

    final class Surface: UIView {
        var document = DrawingDocument()
        var tool = DrawingTool.pen
        var color = "FFCD38"
        var width = 0.008
        var opacityValue = 1.0
        var live: DrawingStroke?
        var base: CGImage?
        var baseSize: CGSize = .zero
        var onStroke: ((DrawingStroke)->Void)?
        var onErase: ((DrawingPoint,CGSize)->Void)?
        var onSample: ((DrawingPoint)->Void)?
        var onLimit: (() -> Void)?
        override init(frame:CGRect) {
            super.init(frame:frame); isOpaque=false; backgroundColor = .clear
            isMultipleTouchEnabled=false; isUserInteractionEnabled=true; contentMode = .redraw
            accessibilityTraits = .allowsDirectInteraction
            accessibilityLabel=AppString.freehandDrawing.localized
            isAccessibilityElement=true
        }
        required init?(coder:NSCoder) { fatalError("init(coder:)") }

        private func point(_ touch: UITouch) -> DrawingPoint {
            let p = touch.location(in:self)
            return DrawingPoint(x:Double(min(1,max(0,p.x/max(1,bounds.width)))),
                y:Double(min(1,max(0,p.y/max(1,bounds.height)))),
                pressure:touch.type == .pencil && touch.maximumPossibleForce>0 ?
                    Double(min(1,max(0.2,touch.force/touch.maximumPossibleForce))) : 1)
        }
        override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
            guard let touch=touches.first else { return }
            let p=point(touch)
            if tool == .eyedropper { onSample?(p); return }
            if tool == .eraseStroke { onErase?(p,bounds.size); return }
            guard document.strokes.count < DrawingDocument.maximumStrokes,
                  document.pointCount < DrawingDocument.maximumPoints else { onLimit?(); return }
            live=DrawingStroke(tool:tool,color:color,width:width,opacity:opacityValue,points:[p],renderStyleVersion:DrawingStroke.currentRenderStyleVersion)
            setNeedsDisplay()
        }
        override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
            guard let touch=touches.first,var stroke=live else { return }
            let points=(event?.coalescedTouches(for:touch) ?? [touch]).map(point)
            if stroke.tool.isShape,let first=stroke.points.first,let last=points.last {
                stroke.points=[first,last]
            } else {
                let allowed=max(0,DrawingDocument.maximumPoints-document.pointCount-stroke.points.count)
                if allowed == 0 { onLimit?(); return }
                for p in points.prefix(allowed) {
                    if let last=stroke.points.last,
                       hypot((last.x-p.x)*bounds.width,(last.y-p.y)*bounds.height) < 0.6 { continue }
                    stroke.points.append(p)
                }
            }
            live=stroke; setNeedsDisplay()
        }
        override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
            touchesMoved(touches,with:event)
            if let stroke=live {
                // Keep the completed stroke visible until SwiftUI delivers the updated document.
                document.strokes.append(stroke); document.changed(); base=nil
                live=nil; onStroke?(stroke)
            }
            setNeedsDisplay()
        }
        override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) { live=nil; setNeedsDisplay() }
        override func draw(_ rect:CGRect) {
            guard let context=UIGraphicsGetCurrentContext(),bounds.width>0,bounds.height>0 else { return }
            let size=CGSize(width:bounds.width*min(2,contentScaleFactor),height:bounds.height*min(2,contentScaleFactor))
            if base == nil || baseSize != size {
                base=DrawingArtworkRenderer.image(document,size:size); baseSize=size
            }
            if let live, live.tool == .eraser {
                // Clear only drawing pixels, never the underlying video frame.
                var preview=document; preview.strokes.append(live); preview.changed()
                if let image=DrawingArtworkRenderer.image(preview,size:size,cached:false) { UIImage(cgImage:image).draw(in:bounds) }
            } else {
                if let base { UIImage(cgImage:base).draw(in:bounds) }
                if let live { DrawingArtworkRenderer.draw(live,in:context,rect:bounds) }
            }
        }
    }
}

struct DrawingWorkspace: View {
    let request: FrameArtworkRequest
    let library: ProjectLibrary
    let commit: (DrawingDocument) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var document: DrawingDocument
    @State private var undo: [DrawingDocument] = []
    @State private var redo: [DrawingDocument] = []
    @State private var tool = DrawingTool.pen
    @State private var color = "FFCD38"
    @State private var width = 8.0
    @State private var opacity = 1.0
    @State private var frame: CGImage?
    @State private var error: String?
    @State private var retry = UUID()
    @State private var loading = true
    @State private var confirmClear = false
    @State private var showHexColor = false
    @State private var hexColorDraft = ""
    private let defaultColor = "FFCD38"

    init(request: FrameArtworkRequest,library:ProjectLibrary,commit:@escaping (DrawingDocument)->Bool) {
        self.request=request; self.library=library; self.commit=commit
        _document=State(initialValue:request.item?.drawing ?? DrawingDocument())
    }
    private var pose: VisualMotionValue? { request.item?.motionValue(at:request.time) }
    private var dirty: Bool { document != (request.item?.drawing ?? document) || !undo.isEmpty }
    private var canCommit: Bool { frame != nil && (document.hasContent || request.item != nil) }
    var body: some View {
        VStack(spacing:0) {
            EditorWorkspaceHeader(title:AppString.freehandDrawing.rawValue) {
                EditorHeaderActionButton(.cancel,label:AppString.cancel.rawValue) { dismiss() }
            } trailing: {
                EditorHeaderActionButton(.confirm,label:AppString.check.rawValue) {
                    if commit(document) { dismiss() } else { error=AppString.saveFailedRetry.localized }
                }.disabled(!canCommit)
            }
            // Input stays outside the scroll view so vertical pen strokes cannot become scroll gestures.
            VStack(spacing:8) {
                    GeometryReader { geometry in
                        let size=fittedSize(geometry.size)
                        ZStack {
                            Color.black
                            if let frame {
                                Image(decorative:frame,scale:1).resizable().frame(width:size.width,height:size.height)
                                    .allowsHitTesting(false)
                                DrawingInputSurface(document:document,tool:tool,color:color,width:width/1080,opacity:opacity,
                                    onStroke:append,onErase:erase,onSample:sample,onLimit:{error=AppString.drawLimit.localized})
                                    .frame(width:size.width,height:size.height)
                                    .contentShape(Rectangle())
                                    .allowsHitTesting(true)
                                    .scaleEffect(x:(pose?.scale ?? 1)*(pose?.axisScale.width ?? 1),
                                                 y:(pose?.scale ?? 1)*(pose?.axisScale.height ?? 1),
                                                 anchor:UnitPoint(x:pose?.anchor.x ?? 0.5,y:pose?.anchor.y ?? 0.5))
                                    .rotationEffect(.degrees(pose?.rotation ?? 0),anchor:UnitPoint(x:pose?.anchor.x ?? 0.5,y:pose?.anchor.y ?? 0.5))
                                    .position(x:(geometry.size.width-size.width)/2+(pose?.position.x ?? 0.5)*size.width,
                                              y:(geometry.size.height-size.height)/2+(pose?.position.y ?? 0.5)*size.height)
                            } else if loading { ProgressView().tint(.white) }
                        }.clipped().clipShape(RoundedRectangle(cornerRadius:12))
                    }.frame(minHeight:140,idealHeight:300,maxHeight:300)
                    HStack {
                        Button { if let prev=undo.popLast(){redo.append(document);document=prev} } label: {
                            Image(systemName:"arrow.uturn.backward").frame(width:44,height:44)
                        }.disabled(undo.isEmpty).accessibilityLabel(AppString.undo_ce7064.localized)
                        Button { if let next=redo.popLast(){undo.append(document);document=next} } label: {
                            Image(systemName:"arrow.uturn.forward").frame(width:44,height:44)
                        }.disabled(redo.isEmpty).accessibilityLabel(AppString.redo_078c44.localized)
                        Spacer()
                        Text(verbatim:request.time.timeLabel).monospacedDigit().font(.caption)
                        Spacer()
                        Button { confirmClear=true } label: {
                            Label(AppString.drawClear.localized,systemImage:"trash").font(.caption).frame(minHeight:44)
                        }.disabled(document.strokes.isEmpty)
                    }
            }.padding(.horizontal,12)
            ScrollView {
                VStack(spacing:12) {
                    Divider()
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:4) {
                            ForEach(DrawingTool.allCases,id:\.self) { t in
                                Button { tool=t } label: {
                                    EditorActionTile(title:t.title.rawValue,icon:t.icon,emphasized:tool == t,multilineTitle:true)
                                        .frame(width:EditorPlatformUI.control(54,64))
                                        .frame(minHeight:44)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityAddTraits(tool == t ? .isSelected : [])
                            }
                        }
                    }
                    SharedTextColorControls(current:OverlayArtwork.color(hex:color) ?? .white,
                        transparent:false,selectedHex:color,resetLabel:AppString.defaultText.rawValue,
                        isReset:color == defaultColor,onColor:{ color=$0 },
                        onHex:{ hexColorDraft=color; showHexColor=true },
                        onReset:{ color=defaultColor })
                    SharedTextColorSwatches(selectedHex:color,label:AppString.color.rawValue,
                        allowsTransparent:false,transparent:false,onColor:{ color=$0 })
                        .frame(height:83)
                        .accessibilityIdentifier("editor.drawing.colors")
                    HStack { Text(AppString.drawWidth.localized); Slider(value:$width,in:1...60,step:1); Text(verbatim:String(Int(width))).monospacedDigit() }
                    HStack { Text(AppString.opacity.localized); Slider(value:$opacity,in:0.05...1,step:0.05); Text(verbatim:"\(Int(opacity*100))%").monospacedDigit() }
                    if let error {
                        Text(verbatim:error).foregroundStyle(.orange).font(.caption)
                        if frame == nil { Button(AppString.retry.localized){retry=UUID()} }
                    }
                }.padding(12)
            }
        }.background(AppTheme.background).foregroundStyle(AppTheme.primaryText)
            .interactiveDismissDisabled(true)
            .alert(AppString.valueHexColor.format(AppString.color.localized),isPresented:$showHexColor) {
                TextField("RRGGBB",text:$hexColorDraft).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button(AppString.cancel.localized,role:.cancel) {}
                Button(AppString.apply.localized) {
                    if let hex=OverlayArtwork.normalizedHex(hexColorDraft) { color=hex }
                }.disabled(OverlayArtwork.normalizedHex(hexColorDraft) == nil)
            } message: {
                Text(AppString.enterA6DigitHexColorCodeEGFf6347.localized)
            }
            .confirmationDialog(AppString.drawClear.localized,isPresented:$confirmClear,titleVisibility:.visible) {
                Button(AppString.drawClear.localized,role:.destructive) { var next=document; next.strokes=[]; replace(next) }
            }
            .task(id:retry) {
                loading=true; error=nil
                do {
                    var scene=request.project
                    if let id=request.item?.id { scene.overlays=scene.canvasOverlays.filter{$0.id != id} }
                    let result=try await FrameCaptureService.render(project:scene,library:library,time:request.time,quality:.p720,full:false)
                    try Task.checkCancellation()
                    frame=result; loading=false
                } catch is CancellationError {} catch { self.error=error.localizedDescription; loading=false }
            }
    }
    private func fittedSize(_ available: CGSize) -> CGSize {
        guard let frame else { return available }
        let scale=min(available.width/CGFloat(frame.width),available.height/CGFloat(frame.height))
        return CGSize(width:CGFloat(frame.width)*scale,height:CGFloat(frame.height)*scale)
    }
    private func replace(_ next: DrawingDocument) {
        if next == document { return }
        undo.append(document); if undo.count>24 {undo.removeFirst()}; redo=[]
        document=next; document.changed()
    }
    private func append(_ stroke:DrawingStroke) {
        guard !stroke.points.isEmpty,document.strokes.count < DrawingDocument.maximumStrokes,
              document.pointCount+stroke.points.count <= DrawingDocument.maximumPoints else {error=AppString.drawLimit.localized;return}
        var next=document; next.strokes.append(stroke); replace(next)
    }
    private func erase(_ point:DrawingPoint,_ size:CGSize) {
        guard let i=document.strokeIndex(at:point,size:size) else{return}
        var next=document; next.strokes.remove(at:i); replace(next)
    }
    private func sample(_ point:DrawingPoint) {
        guard let frame else{return}
        // 같은 레이어 변환을 사용해 실제 합성 배경에서 색을 읽는다.
        let w=CGFloat(frame.width),h=CGFloat(frame.height)
        let anchor=pose?.anchor ?? CGPoint(x:0.5,y:0.5)
        let center=pose?.position ?? CGPoint(x:0.5,y:0.5)
        let sx=(pose?.scale ?? 1)*(pose?.axisScale.width ?? 1),sy=(pose?.scale ?? 1)*(pose?.axisScale.height ?? 1)
        let angle=(pose?.rotation ?? 0)*Double.pi/180
        let dx=(point.x-anchor.x)*w*sx,dy=(point.y-anchor.y)*h*sy
        let x=center.x*w+(anchor.x-0.5)*w+dx*cos(angle)-dy*sin(angle)
        let y=center.y*h+(anchor.y-0.5)*h+dx*sin(angle)+dy*cos(angle)
        guard x>=0,y>=0,x<w,y<h,let pixel=frame.cropping(to:CGRect(x:Int(x),y:Int(y),width:1,height:1)) else{return}
        var bytes=[UInt8](repeating:0,count:4)
        let success=bytes.withUnsafeMutableBytes { data -> Bool in
            guard let space=CGColorSpace(name:CGColorSpace.sRGB),
                  let ctx=CGContext(data:data.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:space,
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            ctx.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1));return true
        }
        if success { color=String(format:"%02X%02X%02X",Int(bytes[0]),Int(bytes[1]),Int(bytes[2]));tool = .pen }
    }
}

extension EditorView {
    var frameArtworkAvailable: Bool {
        project.duration>0.02 && !importing && !audioBusy && advancedTask==nil && !trackingOverlay &&
        !overlayDraftMode && motionDraft == nil && advancedVisualDraft == nil && compoundInternalGroup == nil &&
        frameArtworkRequest==nil && previewObjectDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil &&
        !timelineScrubActive && trackDrag == nil && trimDragClipID == nil && mainClipSpeedDraft == nil
    }

    func beginFrameArtwork(drawing:Bool,item:CanvasOverlay?=nil,freeze:Bool=false) {
        guard frameArtworkAvailable,item?.locked != true,item?.hidden != true else{return}
        pausePlayback()
        var time=min(max(0,playhead),max(0,project.duration-1.0/600))
        if let item {
            let range=item.interval(duration:project.duration)
            if time<range.lowerBound || time>=range.upperBound {time=range.lowerBound}
        }
        frameArtworkRequest=FrameArtworkRequest(revision:editorProject,time:time,drawing:drawing,item:item,initialFreeze:freeze)
    }

    @ViewBuilder func frameArtworkWorkspace(_ request:FrameArtworkRequest) -> some View {
        if request.drawing {
            DrawingWorkspace(request:request,library:library) { document in
                commitDrawing(document,request:request)
            }
        } else {
            FrameCaptureWorkspace(request:request,library:library) { url, main, time, seconds in
                await insertCapturedFrame(url,request:request,main:main,time:time,freezeSeconds:seconds)
            }
        }
    }

    private func commitDrawing(_ document:DrawingDocument,request:FrameArtworkRequest)->Bool {
        guard editorProject == request.revision,document.hasContent || request.item != nil else{return false}
        var next=project
        var items=next.canvasOverlays
        var item:CanvasOverlay
        if let old=request.item {
            guard let i=items.firstIndex(where:{$0.id==old.id}),items[i].locked != true else{return false}
            item=items[i]
            if !document.hasContent {
                items.remove(at:i); next.overlays=items
                guard commitEditorChange(next) else{return false}
                selectedTrack=nil;overlaySelection=nil;activeTool = .trim;inspectorOpen=false
                refreshPreview();return true
            }
            var final=document
            if let d=final.revealDuration { let r=item.animationInterval(duration:next.duration); final.revealDuration=min(d,max(0.01,r.upperBound-r.lowerBound)); if final.revealDuration != d { final.changed() } }
            item.drawing=final; items[i]=item
        } else {
            let start=min(request.time,max(0,next.duration-0.05))
            item=CanvasOverlay(x:0.5,y:0.5,visibleFrom:start,visibleUntil:min(next.duration,start+3))
            var final=document
            if let d=final.revealDuration { final.revealDuration=min(d,max(0.01,(item.visibleUntil ?? start)-start)); final.changed() }
            item.drawing=final;item=next.placingNewOverlay(item);items.append(item)
        }
        if items != next.canvasOverlays {
            next.overlays=items;guard commitEditorChange(next) else{return false}
        }
        selectedTrack = .overlay(item.id); overlaySelection=item.id; pipSelection=nil
        selectedClipID=nil; mainClipTool=nil; activeTool = .sticker; inspectorOpen=true
        contextualMoreTrack=nil
        refreshPreview(); return true
    }

    private func insertCapturedFrame(_ url:URL,request:FrameArtworkRequest,main:Bool,time:Double,freezeSeconds:Double?) async -> Bool {
        guard editorProject == request.revision else{return false}
        var imported:[EditClip]=[];var committed=false
        defer { if !committed { for clip in imported {try? FileManager.default.removeItem(at:library.mediaURL(for:clip,projectID:request.project.id))} } }
        do {
            guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=properties[kCGImagePropertyPixelWidth] as? Int,
                  let h=properties[kCGImagePropertyPixelHeight] as? Int else{return false}
            imported=try await library.importClips(from:[url],projectID:request.project.id,maximumStillDimension:min(3840,max(w,h)))
            try Task.checkCancellation()
            guard editorProject==request.revision else { return false }
            if main {
                guard var still = imported.first else { return false }
                still = still.settingPhotoDuration(3) ?? still
                var next = project
                var start = 0.0
                for (index, clip) in project.clips.enumerated() {
                    let end = start + clip.duration
                    if time < end || index == project.clips.count - 1 {
                        let local = min(clip.duration,max(0,time-start))
                        if let seconds = freezeSeconds {
                            guard !clip.isStillImage, clip.compoundGroupID == nil, (0.5...60).contains(seconds),
                                  clip.subjectMosaic == nil, clip.subjectReframe == nil, clip.stabilization == nil,
                                  clip.interpolationOriginalFile == nil, clip.multicam == nil else { return false }
                            still = DerivedClipEdit.freeze(clip, file: still.fileName, seconds: local, duration: seconds)
                        }
                        guard next.insertFreeze(original: clip, frozen: still, at: local),
                              commitEditorChange(next) else { return false }
                        committed = true
                        selectedClipID = still.id; selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                        activeTool = .trim; mainClipTool = nil; inspectorOpen = true
                        refreshPreview(); return true
                    }
                    start = end
                }
                return false
            }
            guard let layers=VideoLayoutPreset.free.layers(from:imported,start:min(time,max(0,project.duration-0.05)),projectDuration:project.duration),
                  let first=layers.first else{return false}
            var next=project;next.videoLayers=(next.videoLayers ?? [])+layers
            guard commitEditorChange(next) else{return false}
            committed=true;selectedTrack = .pip(first.id);pipSelection=first.id;overlaySelection=nil
            selectedClipID=nil;mainClipTool=nil;activeTool = .videoLayer;inspectorOpen=true;contextualMoreTrack=nil
            refreshPreview();return true
        } catch {return false}
    }

    func splitDrawingOverlay(_ item:CanvasOverlay) {
        guard !overlayDraftMode, !trackingOverlay, !timelineScrubActive, scrubStart == nil,
              trackDrag == nil, timelineHeldClip == nil, timelinePanTrim == nil else { return }
        var next = project
        guard let second = next.splitNonTextOverlay(id: item.id, at: playhead) else { return }
        pausePlayback(); guard commitEditorChange(next) else { return }
        selectedTrack = .overlay(second.id); overlaySelection = second.id; refreshPreview()
    }
}
