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

// 속도는 패널에 진입한 시점의 클립을 기준으로 계산하고 완료 버튼에서만 저장합니다.
// 배속 바 전체를 터치 영역으로 사용하고 터치 절대 위치에서 배속을 계산합니다.
struct MainClipRateSlider: View {
    let rate: Double
    let onChange: (Double) -> Void
    private let thumbDiameter: CGFloat = 24

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - thumbDiameter)
            let inset = thumbDiameter / 2
            let fraction = CGFloat(MainClipSpeedDraft.normalizedPosition(forRate: rate))
            ZStack(alignment: .leading) {
                Capsule().fill(AppTheme.elevated)
                    .frame(width: width, height: 6)
                    .offset(x: inset)
                Capsule().fill(AppTheme.accent)
                    .frame(width: width * fraction, height: 6)
                    .offset(x: inset)
                Circle().fill(AppTheme.accent)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay(Circle().strokeBorder(AppTheme.accentForeground.opacity(0.7), lineWidth: 1))
                    .offset(x: width * fraction)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { touch in
                    update(at: touch.location.x, width: width)
                }
                .onEnded { touch in
                    // 손을 뗀 마지막 좌표도 반영하여 마지막 값이 누락되지 않게 합니다.
                    update(at: touch.location.x, width: width)
                })
            .transaction { $0.animation = nil }
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("영상 속도")
        .accessibilityValue(String(format: "%.2f배", rate))
        .accessibilityAdjustableAction { direction in
            let next: Double
            switch direction {
            case .increment: next = rate + MainClipSpeedDraft.rateStep
            case .decrement: next = rate - MainClipSpeedDraft.rateStep
            @unknown default: return
            }
            onChange(MainClipSpeedDraft.rate(atNormalizedPosition: MainClipSpeedDraft.normalizedPosition(forRate: next)))
        }
        .accessibilityIdentifier("editor.mainClipSpeed.slider")
    }

    private func update(at x: CGFloat, width: CGFloat) {
        guard width > 0, x.isFinite else { return }
        onChange(MainClipSpeedDraft.rate(atNormalizedPosition: Double((x - thumbDiameter / 2) / width)))
    }
}

// 원본 프레임 위에서만 크롭 초안을 수정합니다. 완료하기 전에는 프로젝트를 변경하지 않습니다.
struct MainClipCropEditor: View {
    let url: URL
    let time: Double
    let finish: (EditClip?, Bool) -> Void
    let canApplyAll: Bool
    @State private var allClips = false
    @State private var draft: ClipCropDraft
    @State private var frame: UIImage?
    @State private var sourceSize: CGSize = .zero
    @State private var loadError: String?
    @State private var loadRevision = 0
    @State private var dragOrigin: ClipCrop?
    @State private var pinchOrigin: ClipCrop?
    @GestureState private var dragging = false
    @GestureState private var pinching = false

    init(clip: EditClip, url: URL, time: Double, canApplyAll: Bool, finish: @escaping (EditClip?, Bool) -> Void) {
        self.url = url; self.time = time; self.finish = finish; self.canApplyAll = canApplyAll
        _draft = State(initialValue: ClipCropDraft(clip: clip))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                Divider()
                if geometry.size.width > geometry.size.height {
                    HStack(spacing: 0) {
                        stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: 0) {
                            ScrollView { controls }
                            scopeFooter
                        }.frame(width: max(240, geometry.size.width * 0.43))
                    }
                } else {
                    stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if geometry.size.height < 530 {
                        ScrollView { controls }.frame(height: min(220, geometry.size.height * 0.47))
                    } else {
                        controls
                    }
                    scopeFooter
                }
            }
        }
        .background(AppTheme.background)
        .task(id: loadRevision) { await loadFrame() }
        .onChange(of: dragging) { _, active in if !active { dragOrigin = nil } }
        .onChange(of: pinching) { _, active in if !active { pinchOrigin = nil } }
        .accessibilityIdentifier("editor.crop")
    }

    private var header: some View {
        HStack {
            EditorHeaderActionButton(.cancel, label: "크롭 편집 취소") { finish(nil, false) }
            Spacer()
            VStack(spacing: 2) {
                Text("영상 크롭").font(.system(size: 16, weight: .bold))
                Text("원본 영상 영역 자르기").font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
            }
            Spacer()
            EditorHeaderActionButton(.confirm, label: "크롭 편집 완료") { finish(draft.renderedClip(), allClips) }
                .disabled(frame == nil)
                .accessibilityIdentifier("editor.crop.done")
        }.padding(.horizontal, 16).foregroundStyle(AppTheme.primaryText)
    }

    private var scopeFooter: some View {
        HStack(spacing: 8) {
            Text(allClips ? "모든 클립 · 상대 위치" : "현재 클립")
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 0)
            AllClipsScopeButton(isOn: allClips) { allClips.toggle() }
                .disabled(!canApplyAll)
        }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
    }

    @ViewBuilder private var stage: some View {
        if let frame, sourceSize.width > 0, sourceSize.height > 0 {
            GeometryReader { geometry in
                let pixels = draft.stageSize(source: sourceSize)
                let factor = max(0.001, min(max(1, geometry.size.width - 48) / pixels.width,
                                            max(1, geometry.size.height - 48) / pixels.height))
                let size = CGSize(width: pixels.width * factor, height: pixels.height * factor)
                cropSurface(frame, pixels: pixels, size: size)
                    .frame(width: size.width, height: size.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }.background(Color.black.opacity(0.88))
        } else if let loadError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.title2)
                Text(loadError).font(.footnote).multilineTextAlignment(.center)
                Button("다시 시도") { self.loadError = nil; loadRevision += 1 }
                    .buttonStyle(.bordered).tint(AppTheme.accent)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("영상 프레임 불러오는 중…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cropSurface(_ frame: UIImage, pixels: CGSize, size: CGSize) -> some View {
        let rect = draft.region.rect(in: size)
        return ZStack(alignment: .topLeading) {
            // 출력과 동일한 방향/반전/각도 변환을 좌상단 좌표계에서 사용합니다.
            Canvas { context, canvasSize in
                let transform = ClipCropGeometry.stageTransform(source: sourceSize, degrees: draft.degrees,
                                                                mirrored: draft.mirrored, straighten: draft.region.straighten)
                    .concatenating(CGAffineTransform(scaleX: canvasSize.width / pixels.width,
                                                     y: canvasSize.height / pixels.height))
                var drawing = context
                drawing.clip(to: Path(CGRect(origin: .zero, size: canvasSize)))
                drawing.concatenate(transform)
                drawing.draw(Image(uiImage: frame), in: CGRect(origin: .zero, size: sourceSize))
            }
            .frame(width: size.width, height: size.height)
            .background(.black)
            .allowsHitTesting(false)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            Path { path in
                path.addRect(rect)
                for index in 1...2 {
                    let fraction = CGFloat(index) / 3
                    path.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
                }
            }.stroke(.white.opacity(0.9), lineWidth: 1)
                .allowsHitTesting(false)
            Rectangle().fill(.white.opacity(0.001))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .contentShape(Rectangle())
                .gesture(cropDrag(horizontal: 0, vertical: 0, size: size, pixels: pixels))
                .accessibilityLabel("크롭 영역 이동")
            ForEach(0..<4) { index in
                let horizontal = index % 2 == 0 ? -1 : 1
                let vertical = index < 2 ? -1 : 1
                corner(horizontal: horizontal, vertical: vertical)
                    .position(x: horizontal < 0 ? rect.minX : rect.maxX,
                              y: vertical < 0 ? rect.minY : rect.maxY)
                    .highPriorityGesture(cropDrag(horizontal: horizontal, vertical: vertical, size: size, pixels: pixels))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(MagnificationGesture()
            .updating($pinching) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }
            .onChanged { scale in
                if pinchOrigin == nil { pinchOrigin = draft.region; dragOrigin = nil }
                if let origin = pinchOrigin { draft.region = origin.zoomed(by: Double(scale)) }
            }
            .onEnded { scale in
                if let origin = pinchOrigin { draft.region = origin.zoomed(by: Double(scale)) }
                pinchOrigin = nil
            })
        .transaction { $0.animation = nil }
    }

    private func corner(horizontal: Int, vertical: Int) -> some View {
        Path { path in
            let center = CGPoint(x: 22, y: 22)
            path.move(to: CGPoint(x: center.x - CGFloat(horizontal) * 14, y: center.y))
            path.addLine(to: center)
            path.addLine(to: CGPoint(x: center.x, y: center.y - CGFloat(vertical) * 14))
        }.stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.5), radius: 1)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel((vertical < 0 ? "위" : "아래") + (horizontal < 0 ? " 왼쪽 모서리" : " 오른쪽 모서리"))
    }

    private func cropDrag(horizontal: Int, vertical: Int, size: CGSize, pixels: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($dragging) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }
            .onChanged { value in
                guard !pinching, pinchOrigin == nil else { return }
                if dragOrigin == nil { dragOrigin = draft.region }
                if let origin = dragOrigin {
                    let dx = Double(value.translation.width / size.width)
                    let dy = Double(value.translation.height / size.height)
                    draft.region = horizontal == 0 ? origin.moved(dx: dx, dy: dy)
                        : origin.resized(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy,
                                         aspect: draft.preset.aspect(in: pixels), in: pixels)
                }
            }
            .onEnded { value in
                if !pinching, pinchOrigin == nil, let origin = dragOrigin {
                    let dx = Double(value.translation.width / size.width)
                    let dy = Double(value.translation.height / size.height)
                    draft.region = horizontal == 0 ? origin.moved(dx: dx, dy: dy)
                        : origin.resized(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy,
                                         aspect: draft.preset.aspect(in: pixels), in: pixels)
                }
                dragOrigin = nil
            }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("비율").font(.system(size: 12, weight: .semibold))
                Spacer()
                let pixels = draft.region.rect(in: draft.stageSize(source: sourceSize))
                if pixels.width > 0, pixels.height > 0 {
                    Text("\(Int(pixels.width.rounded())) × \(Int(pixels.height.rounded()))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ClipCropPreset.allCases) { preset in
                        presetButton(preset)
                    }
                }
            }
            HStack {
                Text("각도 보정").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { draft.region.straighten = 0 } label: {
                    Text(String(format: "%+.1f°", draft.region.straighten))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                }.buttonStyle(.plain).accessibilityLabel("각도 보정값, 눌러서 초기화")
            }
            Slider(value: $draft.region.straighten, in: -45...45, step: 0.5)
                .tint(AppTheme.accent).accessibilityLabel("크롭 각도 보정")
            HStack(spacing: 5) {
                action("왼쪽 90°", icon: "rotate.left") { draft.turn(clockwise: false) }
                action("오른쪽 90°", icon: "rotate.right") { draft.turn(clockwise: true) }
                action("좌우 반전", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") { draft.flip() }
                action("초기화", icon: "arrow.counterclockwise") { draft.reset() }
            }
            Text("모서리로 영역 조절 · 안쪽을 드래그해 이동 · 두 손가락으로 확대/축소")
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(AppTheme.background)
        .disabled(frame == nil)
    }

    private func presetButton(_ preset: ClipCropPreset) -> some View {
        let selected = draft.preset == preset
        let aspect = preset.aspect(in: draft.stageSize(source: sourceSize)) ?? 1.2
        let ratio = CGFloat(max(0.15, min(6, aspect)))
        let width = ratio >= 1 ? 27 : 27 * ratio
        let height = ratio >= 1 ? 27 / ratio : 27
        return Button {
            draft.choosePreset(preset, source: sourceSize)
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText,
                                  style: StrokeStyle(lineWidth: 1.5, dash: preset == .free ? [3, 2] : []))
                    .frame(width: width, height: height)
                    .frame(width: 30, height: 29)
                Text(preset.rawValue).font(.system(size: 11, weight: .semibold))
            }.foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .frame(width: 58, height: 60)
                .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.foregroundStyle(AppTheme.primaryText)
                .frame(maxWidth: .infinity).frame(height: 47)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    @MainActor private func loadFrame() async {
        do {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                loadError = "영상 프레임을 찾을 수 없습니다."; return
            }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let oriented = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            guard oriented.width.isFinite, oriented.height.isFinite, oriented.width > 0, oriented.height > 0 else {
                loadError = "영상 크기를 확인할 수 없습니다."; return
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            guard !Task.isCancelled else { return }
            sourceSize = oriented
            frame = UIImage(cgImage: image)
        } catch {
            if !Task.isCancelled { loadError = "영상을 불러올 수 없습니다. 다시 시도해 주세요." }
        }
    }
}
