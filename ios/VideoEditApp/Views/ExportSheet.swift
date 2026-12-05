import SwiftUI
import AVKit
import UIKit

struct ExportSheet: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var exporter = VideoExporter()
    let project: EditProject
    let library: ProjectLibrary
    @State private var outputURL: URL?
    @State private var error: String?
    @State private var showShare = false
    @State private var showFileSave = false
    @State private var saving = false
    @State private var savedToPhotos = false
    @State private var selectedQuality: ExportQuality?
    @State private var selectedFrameRate = 0
    @State private var analysis: ExportSourceAnalysis?
    @State private var analyzing = true
    @State private var analysisError: String?
    @State private var analysisID = UUID()
    @State private var settings = ExportVideoSettings()
    @State private var exportTask: Task<Void, Never>?
    @State private var adGate = FrameExportAdGate()
    @State private var adAnchor: UIViewController?
    @State private var finishingResult = false
    private enum ScrollAnchor: Hashable { case exportActions }

    init(project: EditProject, library: ProjectLibrary) {
        self.project = project; self.library = library
        _selectedQuality = State(initialValue: ExportQuality(rawValue: UserDefaults.standard.string(forKey: "defaultExportQuality") ?? ""))
    }

    private var plan: ExportPlan? {
        guard let analysis else { return nil }
        return try? ExportPlan.make(analysis: analysis, canvas: project.canvas, quality: selectedQuality,
                                    frameRate: selectedFrameRate, settings: settings)
    }
    private var controlsLocked: Bool { analyzing || analysis == nil || exporter.isExporting || exportTask != nil || outputURL != nil }
    private var fpsLabel: String {
        if let fps = plan?.fps { return fps.formatted(.number.precision(.fractionLength(0...2)).locale(FrameLocalization.currentLocale)) + " FPS" }
        return selectedFrameRate == 0 ? FrameLocalization.text("원본 FPS") : "\(selectedFrameRate) FPS"
    }

    var body: some View {
        let _ = frameDisplayLocale
        ZStack {
            AppTheme.background.ignoresSafeArea()
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 20) {
                        Capsule().fill(.white.opacity(0.2)).frame(width: 38, height: 5).padding(.top, 10)
                        EditorWorkspaceHeader(title: "영상 내보내기") {
                            EditorHeaderActionButton(.cancel, label: "내보내기 닫기") {
                                if exporter.isExporting || exportTask != nil { cancelExport() }
                                else if !saving { finishResult { dismiss() } }
                            }.disabled(saving || finishingResult || exporter.stage == .cancelling && exporter.isExporting)
                        } trailing: {
                            EmptyView()
                        }
                        HStack(spacing: 16) {
                            Image(systemName: "film.stack").font(.system(size: 26, weight: .light)).foregroundStyle(AppTheme.accent)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: project.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text("\(project.duration.timeLabel) · MP4 · \(settings.codec.title) · \(fpsLabel)").font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                            }
                            Spacer()
                            Text(verbatim: project.canvas ?? FrameLocalization.text("원본")).font(.system(size: 11, weight: .semibold)).padding(7).background(AppTheme.elevated, in: Capsule())
                        }.padding(14).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                        sourceInformation
                        geometryControls.disabled(controlsLocked)
                        ExportEncodingControls(settings: $settings, plan: plan, analysis: analysis)
                            .disabled(controlsLocked)
                        exportActions.id(ScrollAnchor.exportActions)
                    }.padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620)
                        .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.visible)
                .onChange(of: exporter.isExporting) { _, exporting in
                    guard exporting else { return }
                    // 상세 영역이 생성된 다음 한 번만 이동하며 이후 수동 스크롤을 존중한다.
                    Task { @MainActor in
                        await Task.yield()
                        guard exporter.isExporting || outputURL != nil else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            scrollProxy.scrollTo(ScrollAnchor.exportActions, anchor: .top)
                        }
                    }
                }
            }
        }
        .background(FrameAdAnchor { controller in
            Task { @MainActor in
                adAnchor = controller
                #if !targetEnvironment(macCatalyst)
                FrameAds.shared.prepareInterstitial()
                #endif
            }
        }.frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true))
        .task(id: analysisID) { await analyzeSource() }
        .interactiveDismissDisabled(exporter.isExporting || exportTask != nil || saving || finishingResult || (FrameAdConfiguration.mode != nil && adGate.delivered))
        .presentationDetents([.large]).presentationDragIndicator(.hidden)
        #if targetEnvironment(macCatalyst)
        .sheet(isPresented: $showFileSave) {
            if let outputURL { ExportFilePicker(url: outputURL) { showFileSave = false } }
        }
        #else
        .sheet(isPresented: $showShare) {
            if let outputURL {
                let resultID = adGate.resultID
                ShareView(items: [outputURL]) { completed in
                    if completed { adGate.recordDelivery(result: resultID) }
                }
            }
        }
        #endif
        .alert(FrameLocalization.text("내보내기 실패"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button(FrameLocalization.text("확인"), role: .cancel) {} } message: { Text(FrameLocalization.text(error ?? "")) }
    }

    private var exportActions: some View {
        VStack(spacing: 20) {
            if exporter.isExporting {
                if exporter.stage == .encoding {
                    ProgressView(value: exporter.progress).tint(AppTheme.accent)
                    Text(verbatim: exporter.progressLabel).font(.system(size: 20, weight: .semibold, design: .monospaced))
                } else {
                    ProgressView().tint(AppTheme.accent)
                }
                Text(verbatim: exporter.stage.title).font(.system(size: 13, weight: .semibold))
                Text(FrameLocalization.format("경과 %@ · 기록 %@", String(describing: elapsedLabel), String(describing: FrameLocalization.byteCount(exporter.writtenBytes, style: .file))))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                if exporter.composedRequests > 0 {
                    Text(FrameLocalization.format("합성 요청 완료 %lld회 · 위치 %@", Int64(exporter.composedRequests), exporter.composedTime.timeLabel))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Text(FrameLocalization.format("관측 최대 메모리 %@", exporter.benchmark.memoryLabel))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                if let estimate = exporter.estimatedBytes {
                    Text(FrameLocalization.format("예상 파일 크기 약 %@", String(describing: FrameLocalization.byteCount(estimate, style: .file))))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                if exporter.waitingForProgress {
                    Text(FrameLocalization.text("새 진행 상태를 기다리고 있습니다. 긴 영상이나 복잡한 효과는 준비에 시간이 걸릴 수 있습니다. 취소하고 다시 시도할 수 있습니다."))
                        .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                }
                ForEach([exporter.storageWarning, exporter.thermalWarning].compactMap { $0 }, id: \.self) { warning in
                    Text(FrameLocalization.text(warning)).font(.system(size: 12)).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Text(FrameLocalization.text("내보내기가 끝날 때까지 앱을 열어 두세요."))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Button(FrameLocalization.text("취소"), role: .cancel) { cancelExport() }.foregroundStyle(AppTheme.primaryText)
                    .disabled(exporter.stage == .cancelling)
            } else if let outputURL {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 46)).foregroundStyle(AppTheme.accent)
                Text(FrameLocalization.text("영상이 준비됐어요")).font(.system(size: 17, weight: .semibold))
                VStack(alignment: .leading, spacing: 8) {
                    Text(FrameLocalization.text("내보내기 실측 결과")).font(.system(size: 13, weight: .semibold))
                    Text(verbatim: exporter.benchmark.summary).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText).textSelection(.enabled)
                    if let source = exporter.benchmark.sourceBytes, source > 0 {
                        LabeledContent(FrameLocalization.text("원본 대비 실제 용량"), value: ExportSizeComparison.format(Double(exporter.benchmark.bytes) / Double(source) - 1))
                            .font(.caption)
                    }
                    if exporter.benchmark.targetSizeExceeded {
                        Text(FrameLocalization.text("실제 파일이 목표 용량을 초과했습니다. 더 낮은 목표 비트레이트로 다시 내보낼 수 있습니다."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Button(FrameLocalization.text("측정 결과 복사"), systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = exporter.benchmark.summary
                    }.buttonStyle(.bordered)
                }.frame(maxWidth: .infinity, alignment: .leading)
            #if targetEnvironment(macCatalyst)
                Button { showFileSave = true } label: {
                    Label(FrameLocalization.text("파일로 저장"), systemImage: "folder").frame(maxWidth: .infinity).padding(15)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 15))
                }
                ShareLink(item: outputURL) { Label(FrameLocalization.text("공유하기"), systemImage: "square.and.arrow.up") }
            #else
                Button { showShare = true } label: { Label(FrameLocalization.text("공유하기"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 15)) }.disabled(finishingResult || saving)
            #endif
                Button(FrameLocalization.text("설정 변경 후 다시 내보내기")) {
                    finishResult { self.outputURL = nil; savedToPhotos = false; adGate.reset() }
                }.buttonStyle(.bordered).disabled(saving || finishingResult)
                if FrameAdConfiguration.mode != nil && adGate.delivered {
                    Button(FrameLocalization.text("완료")) { finishResult { dismiss() } }
                        .buttonStyle(.borderedProminent).disabled(finishingResult || saving)
                }
                Button { Task { await save(outputURL) } } label: { Label(savedToPhotos ? FrameLocalization.text("사진 앱에 저장 완료") : (saving ? FrameLocalization.text("사진 앱에 저장 중…") : FrameLocalization.text("사진 앱에 저장")), systemImage: savedToPhotos ? "checkmark.circle.fill" : "arrow.down.to.line").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.primaryText).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 15)) }.disabled(saving || savedToPhotos || finishingResult)
            } else {
                Button { exportTask = Task { await render(); exportTask = nil } } label: { Text(FrameLocalization.text("내보내기 시작")).font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(16).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 16)) }.disabled(controlsLocked || plan == nil)
            }
        }
    }

    @ViewBuilder private var sourceInformation: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(FrameLocalization.text("원본 미디어 정보"), systemImage: "film")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if analyzing { ProgressView() }
            }
            if let analysis {
                Text(verbatim: String(Int(analysis.firstSize.width.rounded())) + " × " + String(Int(analysis.firstSize.height.rounded())) + " · " + (analysis.sourceFPS.map { $0.formatted(.number.precision(.fractionLength(0...2)).locale(FrameLocalization.currentLocale)) + " FPS" } ?? "—") + " · " + (analysis.sourceCodec?.title ?? "—"))
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                if let color = analysis.sourceColor {
                    LabeledContent(FrameLocalization.text("색상 범위"), value: FrameLocalization.text(color.title)).font(.caption)
                }
                if let bytes = analysis.sourceBytes {
                    LabeledContent(FrameLocalization.text(analysis.sourceCount > 1 ? "사용 원본 전체 파일 합계" : "원본 파일 크기"), value: FrameLocalization.byteCount(bytes, style: .file))
                        .font(.caption)
                }
                if let video = analysis.samples.first?.videoBitrate, analysis.sourceCount == 1 {
                    LabeledContent(FrameLocalization.text("원본 영상 비트레이트"), value: (video / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                        .font(.caption)
                }
                if let audio = analysis.samples.first?.audioBitrate, analysis.sourceCount == 1, audio > 0 {
                    LabeledContent(FrameLocalization.text("원본 오디오 비트레이트"), value: (audio / 1_000).formatted(.number.precision(.fractionLength(0...1)).locale(FrameLocalization.currentLocale)) + " kbps")
                        .font(.caption)
                }
                if analysis.sourceCount > 1 {
                    Text(FrameLocalization.text("혼합 원본은 첫 메인 영상의 해상도와 메인 영상의 가장 높은 FPS를 원본 기준으로 사용합니다."))
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                if analysis.sourceFPS == nil {
                    Text(FrameLocalization.text("원본 FPS를 확인하지 못했습니다. 프레임 속도를 직접 선택해 주세요."))
                        .font(.caption).foregroundStyle(.orange)
                }
                if analysis.samples.contains(where: { !$0.still && ($0.fps == nil || $0.codec == nil || $0.color == nil) }) {
                    Text(FrameLocalization.text("일부 원본 형식을 확인하지 못했습니다. 확인되지 않은 항목은 H.264·SDR·30fps 참조값을 사용합니다."))
                        .font(.caption).foregroundStyle(.orange)
                }
                if analysis.incompleteBitrate {
                    Text(FrameLocalization.text("일부 원본의 비트레이트를 확인하지 못해 일반 추정값을 함께 사용합니다."))
                        .font(.caption).foregroundStyle(.orange)
                }
                Button(FrameLocalization.text("원본 설정 사용")) {
                    selectedQuality = nil; selectedFrameRate = 0
                    settings.mode = .original; settings.megabitsPerSecond = nil; settings.targetMegabytes = nil
                    if let codec = analysis.sourceCodec { settings.codec = codec }
                    if let color = analysis.sourceColor { settings.color = color }
                }.buttonStyle(.bordered).disabled(controlsLocked || analysis.sourceFPS == nil)
            } else if let failure = analysisError {
                Text(FrameLocalization.text(failure)).font(.caption).foregroundStyle(.orange)
                Button(FrameLocalization.text("다시 시도")) { analysisID = UUID() }.buttonStyle(.bordered)
            } else {
                Text(FrameLocalization.text("원본 영상 정보 확인 중…")).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var geometryControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FrameLocalization.text("해상도")).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3), spacing: 8) {
                Button { selectedQuality = nil } label: {
                    qualityCard("원본", selected: selectedQuality == nil)
                }.buttonStyle(.plain).accessibilityAddTraits(selectedQuality == nil ? .isSelected : [])
                ForEach(ExportQuality.allCases) { quality in
                    Button { selectedQuality = quality } label: {
                        qualityCard(quality.title, selected: selectedQuality == quality)
                    }.buttonStyle(.plain).accessibilityAddTraits(selectedQuality == quality ? .isSelected : [])
                }
            }
            Text(FrameLocalization.text("프레임 속도")).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker(FrameLocalization.text("프레임 속도"), selection: $selectedFrameRate) {
                Text(FrameLocalization.text("원본")).tag(0)
                ForEach([24, 25, 30, 50, 60], id: \.self) { fps in Text("\(fps)").tag(fps) }
            }.pickerStyle(.segmented)
            if let plan {
                Text("\(Int(plan.size.width)) × \(Int(plan.size.height)) · \(fpsLabel)")
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                if plan.expandsResolution {
                    Text(FrameLocalization.text("원본보다 큰 해상도입니다. 확대해도 원본에 없는 세부 정보는 복원되지 않습니다."))
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    @MainActor private func analyzeSource() async {
        analyzing = true; analysisError = nil
        defer { analyzing = false }
        do {
            let value = try await ExportSourceAnalyzer.analyze(project: project, library: library)
            try Task.checkCancellation()
            analysis = value
            if let codec = value.sourceCodec { settings.codec = codec }
            if let color = value.sourceColor { settings.color = color }
            if value.sourceFPS == nil { selectedFrameRate = 30 }
        } catch is CancellationError {}
        catch { analysisError = compositionErrorDetails(error) }
    }

    private var elapsedLabel: String {
        let seconds = Int(max(0, exporter.elapsed))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    private func qualityCard(_ title: String, selected: Bool) -> some View {
        Text(FrameLocalization.text(title)).font(.system(size: 14, weight: .semibold))
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.surface, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
    }

    private func render() async {
        adGate.reset()
        do {
            let url = try await exporter.export(project: project, library: library, quality: selectedQuality, frameRate: selectedFrameRate, settings: settings, sourceAnalysis: analysis)
            guard !Task.isCancelled else { return }
            adGate.rendered()
            outputURL = url
            #if !targetEnvironment(macCatalyst)
            FrameAds.shared.prepareInterstitial()
            #endif
        } catch is CancellationError { return }
        catch { if !Task.isCancelled { self.error = compositionErrorDetails(error) } }
    }

    // 렌더링/저장/공유 중에는 광고를 표시하지 않으며 성공한 결과를 닫는 자연스러운 전환에서만 요청합니다.
    private func finishResult(_ completion: @escaping () -> Void) {
        guard !finishingResult else { return }
        #if !targetEnvironment(macCatalyst)
        if adGate.consume() {
            finishingResult = true
            FrameAds.shared.presentInterstitial(from: adAnchor) {
                finishingResult = false
                completion()
            }
            return
        }
        #endif
        completion()
    }
    private func cancelExport() { if exporter.isExporting { exporter.cancel() } else { exportTask?.cancel() } }
    private func save(_ url: URL) async {
        let resultID = adGate.resultID
        saving = true; defer { saving = false }
        do {
            try await exporter.saveToPhotos(url)
            savedToPhotos = true
            adGate.recordDelivery(result: resultID)
        } catch { self.error = error.localizedDescription }
    }
}

private enum ExportSizeComparison {
    static func format(_ delta: Double) -> String {
        guard delta.isFinite else { return "—" }
        return (delta > 0 ? "+" : "") + delta.formatted(.percent.precision(.fractionLength(1)))
    }
}

private struct ExportEncodingControls: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Binding var settings: ExportVideoSettings
    let plan: ExportPlan?
    let analysis: ExportSourceAnalysis?
    private var manualRate: Binding<Double> {
        Binding(get: { settings.megabitsPerSecond ?? 1 }, set: { settings.megabitsPerSecond = $0 })
    }
    private var targetSize: Binding<Double> {
        Binding(get: { settings.targetMegabytes ?? 100 }, set: { settings.targetMegabytes = $0 })
    }

    var body: some View {
        let _ = frameDisplayLocale
        VStack(alignment: .leading, spacing: 12) {
            Text(FrameLocalization.text("코덱")).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker(FrameLocalization.text("코덱"), selection: $settings.codec) {
                ForEach(ExportVideoCodec.allCases) { codec in Text(verbatim: codec.title).tag(codec) }
            }.pickerStyle(.segmented)
            Text(FrameLocalization.text("색상 범위")).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker(FrameLocalization.text("색상 범위"), selection: $settings.color) {
                ForEach(ExportColorMode.allCases) { color in Text(FrameLocalization.text(color.title)).tag(color) }
            }.pickerStyle(.segmented)
            if settings.color == .hdrHLG {
                Text(FrameLocalization.text("HDR은 HEVC 10비트 HLG로 출력합니다. 지원하지 않는 기기에서는 오류를 안내하며 품질을 자동으로 낮추지 않습니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
                if analysis?.sourceColor == .sdr {
                    Text(FrameLocalization.text("SDR 원본을 HDR로 변환해도 원본에 없는 밝기나 색상 정보가 복원되지는 않습니다."))
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            }
            Picker(FrameLocalization.text("압축 방식"), selection: Binding(get: { settings.mode }, set: { mode in
                let current = plan?.videoBitrate ?? 1_000_000
                let currentBytes = plan?.estimatedBytes ?? 100_000_000
                settings.mode = mode
                settings.megabitsPerSecond = mode == .manual ? max(0.1, min(160, Double(current) / 1_000_000)) : nil
                settings.targetMegabytes = mode == .targetSize ? max(1, Double(currentBytes) / 1_000_000 * 0.8) : nil
            })) {
                ForEach(ExportCompressionMode.allCases) { mode in Text(FrameLocalization.text(mode.title)).tag(mode) }
            }.pickerStyle(.menu)
            if settings.mode == .manual || settings.mode == .targetSize {
                Text(FrameLocalization.text("고정 비트레이트·목표 용량은 해상도나 FPS를 높여도 자동으로 증가하지 않습니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            } else {
                Text(FrameLocalization.text("자동 압축은 원본과 출력 해상도·FPS·코덱·색상에 맞춰 비트레이트를 조절합니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if settings.mode == .manual {
                HStack {
                    Text(FrameLocalization.text("영상 비트레이트"))
                    Spacer()
                    TextField("Mbps", value: manualRate, format: .number.precision(.fractionLength(0...3)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
                    Text("Mbps").foregroundStyle(AppTheme.secondaryText)
                }.padding(9).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                Picker(FrameLocalization.text("비트레이트 프리셋"), selection: manualRate) {
                    if let rate = settings.megabitsPerSecond, !ExportVideoSettings.bitrates.contains(rate) {
                        Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps").tag(rate)
                    }
                    ForEach(ExportVideoSettings.bitrates, id: \.self) { rate in
                        Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...2)).locale(FrameLocalization.currentLocale)) + " Mbps").tag(rate)
                    }
                }.pickerStyle(.menu)
                Text(FrameLocalization.text("0.1~160 Mbps 범위에서 직접 설정할 수 있습니다.")).font(.caption).foregroundStyle(AppTheme.secondaryText)
            } else if settings.mode == .targetSize {
                HStack {
                    Text(FrameLocalization.text("목표 파일 크기"))
                    Spacer()
                    TextField("MB", value: targetSize, format: .number.precision(.fractionLength(0...2)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                    Text("MB").foregroundStyle(AppTheme.secondaryText)
                }.padding(9).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                Text(FrameLocalization.text("목표 용량에서 오디오와 컨테이너 여유분을 제외해 비트레이트를 계산합니다. 실제 용량은 달라질 수 있습니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if let plan {
                estimate(plan)
            } else if analysis != nil {
                Text(FrameLocalization.text(settings.mode == .targetSize ? "목표 용량에 맞는 비트레이트를 설정할 수 없습니다. 목표 용량을 조정해 주세요." : "유효한 내보내기 설정을 선택해 주세요."))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .onChange(of: settings.color) { _, color in
            if color == .hdrHLG { settings.codec = .hevc }
        }
        .onChange(of: settings.codec) { _, codec in
            if codec == .h264 { settings.color = .sdr }
        }
    }

    private func estimate(_ plan: ExportPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if plan.transfer != .none {
                Label(FrameLocalization.text(plan.transfer == .copyMP4 ? "원본 복사 (재인코딩 없음)" : "원본 스트림 유지 (재인코딩 없음)"), systemImage: "checkmark.circle")
                    .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
            }
            LabeledContent(FrameLocalization.text("목표 영상 비트레이트"), value: (Double(plan.videoBitrate) / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                .font(.caption)
            if plan.audioBitrate > 0 {
                LabeledContent(FrameLocalization.text("목표 오디오 비트레이트"), value: (Double(plan.audioBitrate) / 1_000).formatted(.number.precision(.fractionLength(0...1)).locale(FrameLocalization.currentLocale)) + " kbps")
                    .font(.caption)
            }
            bitrateWarnings(plan)
            LabeledContent(FrameLocalization.text("예상 파일 크기"), value: FrameLocalization.byteCount(plan.estimatedBytes, style: .file))
                .font(.subheadline.weight(.semibold))
            if let source = plan.sourceBytes, source > 0 {
                let delta = Double(plan.estimatedBytes) / Double(source) - 1
                LabeledContent(FrameLocalization.text("원본 대비 예상 용량"), value: ExportSizeComparison.format(delta))
                    .font(.caption).foregroundStyle(delta > 0.01 ? .orange : AppTheme.secondaryText)
                if delta > 0.01 {
                    Text(FrameLocalization.text("출력 설정에 따라 원본보다 커질 수 있습니다. 용량 절약 또는 목표 파일 크기를 선택할 수 있습니다."))
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            }
            if plan.transfer == .none {
                Text(FrameLocalization.text("목표 평균 비트레이트입니다. 실제 파일 크기는 영상 내용에 따라 달라집니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func bitrateWarnings(_ plan: ExportPlan) -> some View {
        if let recommended = plan.recommendedVideoBitrate {
            LabeledContent(FrameLocalization.text("균형 추천 영상 비트레이트"), value: (Double(recommended) / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                .font(.caption)
            if Double(plan.videoBitrate) < Double(recommended) * 0.8 {
                Text(FrameLocalization.text("균형 추천값보다 낮은 비트레이트입니다. 화질이 저하될 수 있습니다."))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        if let limit = plan.bitrateLimit {
            Text(FrameLocalization.text(limit == .maximum ?
                "자동 비트레이트가 설정 범위의 최댓값(160 Mbps)에 도달했습니다." :
                "자동 비트레이트가 설정 범위의 최솟값(0.1 Mbps)에 도달했습니다."))
                .font(.caption).foregroundStyle(.orange)
        }
    }
}

private struct ShareView: UIViewControllerRepresentable {
    let items: [Any]
    let completed: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, succeeded, _, error in
            Task { @MainActor in completed(succeeded && error == nil) }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#if targetEnvironment(macCatalyst)
// 파일 전체를 Data로 적재하지 않고 운영체제 문서 선택기에 URL을 전달합니다.
private struct ExportFilePicker: UIViewControllerRepresentable {
    let url: URL
    let close: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(close: close) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { close() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { close() }
    }
}
#endif
