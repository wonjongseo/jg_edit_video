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
    let adsEnabled: Bool
    let tutorialHighlightStart: Bool
    let onTutorialExportStart: () -> Void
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
    @State private var showAdvancedEncoding = false
    @State private var projectThumbnail: UIImage?
    private enum ScrollAnchor: Hashable { case settingsTop, exportActions }
    private var isShowingResultOrProgress: Bool { exporter.isExporting || outputURL != nil || exportTask != nil }

    init(project: EditProject, library: ProjectLibrary, adsEnabled: Bool = true, tutorialHighlightStart: Bool = false, onTutorialExportStart: @escaping () -> Void = {}) {
        self.project = project; self.library = library; self.adsEnabled = adsEnabled; self.tutorialHighlightStart = tutorialHighlightStart
        self.onTutorialExportStart = onTutorialExportStart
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
        return selectedFrameRate == 0 ? AppString.sourceFps.localized : "\(selectedFrameRate) FPS"
    }

    var body: some View {
        let _ = frameDisplayLocale
        ZStack {
            AppTheme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                EditorWorkspaceHeader(title: AppString.exportVideo.rawValue) {
                    EditorHeaderActionButton(.cancel, label: AppString.closeExport.rawValue) {
                if exporter.isExporting || exportTask != nil { cancelExport() }
                else if !saving { finishResult { dismiss() } }
                    }.disabled(saving || finishingResult || exporter.stage == .cancelling && exporter.isExporting)
                } trailing: {
                    EmptyView()
                }
                Divider()
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(spacing: 16) {
                            projectSummary.id(ScrollAnchor.settingsTop)
                            if isShowingResultOrProgress {
                                exportActions.id(ScrollAnchor.exportActions)
                            } else {
                                if analysis == nil { sourceInformation }
                                if let analysis, !showAdvancedEncoding {
                                    sourceAnalysisWarnings(analysis)
                                }
                                geometryControls.disabled(controlsLocked)
                                    .tutorialHighlight(tutorialHighlightStart && !controlsLocked && outputURL == nil)
                                quickCompressionControls.disabled(controlsLocked)
                                if !showAdvancedEncoding {
                                    exportEncodingSummary
                                }
                                DisclosureGroup(isExpanded: $showAdvancedEncoding) {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ExportEncodingControls(settings: $settings, plan: plan, analysis: analysis)
                                            .disabled(controlsLocked)
                                        if analysis != nil { sourceInformation }
                                    }.padding(.top, 8)
                                } label: {
                                    Label(AppString.uxAdvancedSettings.localized, systemImage: "slider.horizontal.3")
                                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                                }.tint(AppTheme.accent)
                                    .padding(.horizontal, 12)
                                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                            }
                    }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 24).frame(maxWidth: 620)
                        .frame(maxWidth: .infinity)
                }
                .tutorialTargetViewport().scrollIndicators(.visible)
                .onChange(of: isShowingResultOrProgress) { _, showing in
                    if !showing { scrollProxy.scrollTo(ScrollAnchor.settingsTop, anchor: .top) }
                }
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
                if !exporter.isExporting && outputURL == nil && exportTask == nil {
                    Divider()
                    exportStartFooter
                }
            }
        }
        .background(FrameAdAnchor { controller in
            Task { @MainActor in
                adAnchor = controller
                #if !targetEnvironment(macCatalyst)
                if adsEnabled { FrameAds.shared.prepareInterstitial() }
                #endif
            }
        }.frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true))
        .task(id: analysisID) { await analyzeSource() }
        .task { await loadProjectThumbnail() }
        .interactiveDismissDisabled(exporter.isExporting || exportTask != nil || saving || finishingResult || (adsEnabled && FrameAdConfiguration.mode != nil && adGate.delivered))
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
        .alert(AppString.exportFailed.localized, isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button(AppString.ok.localized, role: .cancel) {} } message: { Text(FrameLocalization.text(error ?? "")) }
    }

    // 기존 홈 썸네일 렌더러 재사용. 프로젝트 표지이며 최종 합성 결과가 아닙니다.
    @MainActor private func loadProjectThumbnail() async {
        guard let clip = project.clips.first(where: { $0.duration > 0 }),
              let request = ProjectThumbnailRequest(clip: clip,
                  url: library.mediaURL(for: clip, projectID: project.id), canvas: project.canvas,
                  backgroundURL: clip.backgroundFile.map { library.projectFile($0, projectID: project.id) },
                  lutURL: clip.lutFile.map { library.projectFile($0, projectID: project.id) }) else { return }
        do {
            let image = try await ProjectThumbnailLoader.image(for: request)
            try Task.checkCancellation()
            projectThumbnail = image
        } catch {
            // 읽기 실패/취소 시 기본 아이콘 유지. 내보내기와 독립적입니다.
        }
    }

    private var projectSummary: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(AppTheme.elevated)
                if let projectThumbnail {
                    Image(uiImage: projectThumbnail).resizable().scaledToFit()
                } else {
                    Image(systemName: "film.stack").font(.system(size: 26, weight: .light))
                        .foregroundStyle(AppTheme.accent)
                }
            }.frame(width: 100, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: project.name).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(verbatim: "\(project.duration.timeLabel) · MP4 · \(project.canvas ?? AppString.original.localized)")
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                Text(verbatim: "\(settings.codec.title) · \(fpsLabel)")
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            Spacer(minLength: 0)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var quickCompressionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppString.compressionMode.localized).font(.subheadline.weight(.semibold))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    quickCompressionCard(.economy, icon: "internaldrive")
                    quickCompressionCard(.balanced, icon: "scale.3d")
                    quickCompressionCard(.high, icon: "sparkles")
                }
                VStack(spacing: 8) {
                    quickCompressionCard(.economy, icon: "internaldrive")
                    quickCompressionCard(.balanced, icon: "scale.3d")
                    quickCompressionCard(.high, icon: "sparkles")
                }
            }
            if ![ExportCompressionMode.economy, .balanced, .high].contains(settings.mode) {
                Text(FrameLocalization.text(settings.mode.title))
                    .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
            }
        }
    }

    private func quickCompressionCard(_ mode: ExportCompressionMode, icon: String) -> some View {
        let selected = settings.mode == mode
        return Button {
            settings.mode = mode
            settings.megabitsPerSecond = nil
            settings.targetMegabytes = nil
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).accessibilityHidden(true)
                Text(FrameLocalization.text(mode.title)).font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .padding(.horizontal, 6).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.surface,
                            in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var exportStartFooter: some View {
        VStack(spacing: 6) {
            if let plan {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppString.estimatedFileSize.localized)
                            .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        Text(verbatim: FrameLocalization.byteCount(plan.estimatedBytes, style: .file))
                            .font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(AppTheme.accent)
                    }
                    Spacer(minLength: 4)
                    if let source = plan.sourceBytes, source > 0 {
                        let delta = Double(plan.estimatedBytes) / Double(source) - 1
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(AppString.estimatedSizeVsSource.localized)
                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                            Text(verbatim: ExportSizeComparison.format(delta)).font(.subheadline.monospacedDigit())
                                .foregroundStyle(delta > 0.01 ? .orange : AppTheme.secondaryText)
                        }.multilineTextAlignment(.trailing)
                    }
                }.accessibilityElement(children: .combine)
            } else if analyzing {
                ProgressView(AppString.sourceMediaInformation.localized).font(.caption)
            } else {
                Text(AppString.selectValidExportSettings.localized).font(.caption).foregroundStyle(.orange)
            }
            Button {
                guard !controlsLocked, plan != nil else { return }
                onTutorialExportStart(); exportTask = Task { await render(); exportTask = nil }
            } label: {
                Label(AppString.startExport.localized, systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain).disabled(controlsLocked || plan == nil)
                .opacity(controlsLocked || plan == nil ? 0.5 : 1)
                .tutorialHighlight(tutorialHighlightStart && !controlsLocked && plan != nil, priority: 10)
        }.padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: 620)
            .frame(maxWidth: .infinity).background(AppTheme.surface)
    }

    private var exportEncodingSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(AppString.codec.localized, value: settings.codec.title)
            LabeledContent(AppString.dynamicRange.localized, value: FrameLocalization.text(settings.color.title))
            if let plan {
                if plan.transfer != .none {
                    Label(FrameLocalization.text(plan.transfer == .copyMP4 ? AppString.copyOriginalNoReEncoding.rawValue : AppString.keepSourceStreamsNoReEncoding.rawValue), systemImage: "checkmark.circle")
                        .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                }
                ExportEncodingControls(settings: $settings, plan: plan, analysis: analysis).bitrateWarnings(plan)
                if let source = plan.sourceBytes, source > 0, Double(plan.estimatedBytes) / Double(source) - 1 > 0.01 {
                    Text(AppString.outputSettingsMayProduceALargerFileThanTheOriginalChooseSave_6fb7fd.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            } else if analysis != nil {
                Text(AppString.selectValidExportSettings.localized).font(.caption).foregroundStyle(.orange)
            }
        }.font(.subheadline).padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var exportActions: some View {
        VStack(spacing: 20) {
            if exporter.isExporting {
                if let plan {
                    Text(verbatim: "\(Int(plan.size.width)) × \(Int(plan.size.height)) · \(fpsLabel) · \(FrameLocalization.text(settings.color.title))")
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                if exporter.stage == .encoding {
                    ZStack {
                        Circle().stroke(AppTheme.elevated, lineWidth: 8)
                        Circle().trim(from: 0, to: CGFloat(min(1, max(0, exporter.progress))))
                            .stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(verbatim: exporter.progressLabel)
                            .font(.system(size: 24, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AppTheme.accent)
                    }.frame(width: 116, height: 116).padding(8)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: exporter.stage.title))
                        .accessibilityValue(Text(verbatim: exporter.progressLabel))
                } else {
                    ProgressView().tint(AppTheme.accent)
                }
                Text(verbatim: exporter.stage.title).font(.system(size: 13, weight: .semibold))
                Text(AppString.elapsedValueWrittenValue.format( String(describing: elapsedLabel), String(describing: FrameLocalization.byteCount(exporter.writtenBytes, style: .file))))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                #if FRAME_DEBUG_DIAGNOSTICS
                if exporter.composedRequests > 0 {
                    Text(AppString.debugOnlyLabel.format(AppString.valueCompositionRequestsCompletedPositionValue.format(Int64(exporter.composedRequests), exporter.composedTime.timeLabel)))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                Text(AppString.debugOnlyLabel.format(AppString.peakSampledMemoryValue.format(exporter.benchmark.memoryLabel)))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                #endif
                if let estimate = exporter.estimatedBytes {
                    Text(AppString.estimatedFileSizeValue.format( String(describing: FrameLocalization.byteCount(estimate, style: .file))))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                }
                if exporter.waitingForProgress {
                    Text(AppString.waitingForProgressLongVideosOrComplexEffectsMayTakeTimeToPre_eccaf3.localized)
                        .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                }
                ForEach([exporter.storageWarning, exporter.thermalWarning].compactMap { $0 }, id: \.self) { warning in
                    Text(FrameLocalization.text(warning)).font(.system(size: 12)).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Text(AppString.keepTheAppOpenUntilExportFinishes.localized)
                    .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                Button(AppString.cancel.localized, role: .cancel) { cancelExport() }
                    .buttonStyle(.bordered).foregroundStyle(AppTheme.primaryText)
                    .frame(minHeight: 44).disabled(exporter.stage == .cancelling)
            } else if let outputURL {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 58)).foregroundStyle(AppTheme.accent).accessibilityHidden(true)
                Text(AppString.yourVideoIsReady.localized).font(.system(size: 17, weight: .semibold))
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: exporter.benchmark.resultSummary).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText).textSelection(.enabled)
                    if let source = exporter.benchmark.sourceBytes, source > 0 {
                        LabeledContent(AppString.actualSizeVsSource.localized, value: ExportSizeComparison.format(Double(exporter.benchmark.bytes) / Double(source) - 1))
                            .font(.caption)
                    }
                    if exporter.benchmark.targetSizeExceeded {
                        Text(AppString.theActualFileExceedsTheTargetSizeExportAgainWithALowerTarget_c67a4c.localized)
                            .font(.caption).foregroundStyle(.orange)
                    }
                    #if FRAME_DEBUG_DIAGNOSTICS
                    Divider()
                    Text(AppString.debugOnlyLabel.format(AppString.exportBenchmarkResults.localized))
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: exporter.benchmark.diagnosticsSummary).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText).textSelection(.enabled)
                    Button(AppString.debugOnlyLabel.format(AppString.copyMeasurementResults.localized), systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = exporter.benchmark.summary
                    }.buttonStyle(.bordered)
                    #endif
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            #if targetEnvironment(macCatalyst)
                Button { showFileSave = true } label: {
                    Label(AppString.saveToFiles.localized, systemImage: "folder").frame(maxWidth: .infinity).padding(15)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 15))
                }
                ShareLink(item: outputURL) { Label(AppString.share_ab8864.localized, systemImage: "square.and.arrow.up") }
            #else
                Button { Task { await save(outputURL) } } label: {
                    Label(savedToPhotos ? AppString.savedToPhotos.localized : (saving ? AppString.savingToPhotos.localized : AppString.saveToPhotos.localized),
                          systemImage: savedToPhotos ? "checkmark.circle.fill" : "arrow.down.to.line")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(AppTheme.accentForeground)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).disabled(saving || savedToPhotos || finishingResult)
                    .opacity(saving || savedToPhotos || finishingResult ? 0.55 : 1)
                Button { showShare = true } label: {
                    Label(AppString.share_ab8864.localized, systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(AppTheme.primaryText)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).disabled(finishingResult || saving)
            #endif
                Button(AppString.changeSettingsAndExportAgain.localized) {
                    finishResult { self.outputURL = nil; savedToPhotos = false; adGate.reset() }
                }.buttonStyle(.bordered).disabled(saving || finishingResult)
                if adsEnabled && FrameAdConfiguration.mode != nil && adGate.delivered {
                    Button(AppString.done.localized) { finishResult { dismiss() } }
                        .buttonStyle(.borderedProminent).disabled(finishingResult || saving)
                }
                #if targetEnvironment(macCatalyst)
                Button { Task { await save(outputURL) } } label: { Label(savedToPhotos ? AppString.savedToPhotos.localized : (saving ? AppString.savingToPhotos.localized : AppString.saveToPhotos.localized), systemImage: savedToPhotos ? "checkmark.circle.fill" : "arrow.down.to.line").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.primaryText).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 15)) }.disabled(saving || savedToPhotos || finishingResult)
                #endif
            } else if exportTask != nil {
                ProgressView().tint(AppTheme.accent)
                Button(AppString.cancel.localized, role: .cancel) { cancelExport() }
            }
        }
    }

    @ViewBuilder private func sourceAnalysisWarnings(_ analysis: ExportSourceAnalysis) -> some View {
        if analysis.sourceFPS == nil {
            Text(AppString.sourceFpsCouldNotBeReadSelectAFrameRateManually.localized)
                .font(.caption).foregroundStyle(.orange)
        }
        if analysis.samples.contains(where: { !$0.still && ($0.fps == nil || $0.codec == nil || $0.color == nil) }) {
            Text(AppString.someSourceFormatsCouldNotBeIdentifiedUnknownPropertiesUseH26_70afab.localized)
                .font(.caption).foregroundStyle(.orange)
        }
        if analysis.incompleteBitrate {
            Text(AppString.someSourceBitratesAreUnavailableGeneralEstimatesAreAlsoUsed.localized)
                .font(.caption).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var sourceInformation: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(AppString.sourceMediaInformation.localized, systemImage: "film")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if analyzing { ProgressView() }
            }
            if let analysis {
                Text(verbatim: String(Int(analysis.firstSize.width.rounded())) + " × " + String(Int(analysis.firstSize.height.rounded())) + " · " + (analysis.sourceFPS.map { $0.formatted(.number.precision(.fractionLength(0...2)).locale(FrameLocalization.currentLocale)) + " FPS" } ?? "—") + " · " + (analysis.sourceCodec?.title ?? "—"))
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                if let color = analysis.sourceColor {
                    LabeledContent(AppString.dynamicRange.localized, value: FrameLocalization.text(color.title)).font(.caption)
                }
                if let bytes = analysis.sourceBytes {
                    LabeledContent(FrameLocalization.text(analysis.sourceCount > 1 ? AppString.totalSizeOfSourceFiles.rawValue : AppString.sourceFileSize.rawValue), value: FrameLocalization.byteCount(bytes, style: .file))
                        .font(.caption)
                }
                if let video = analysis.samples.first?.videoBitrate, analysis.sourceCount == 1 {
                    LabeledContent(AppString.sourceVideoBitrate.localized, value: (video / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                        .font(.caption)
                }
                if let audio = analysis.samples.first?.audioBitrate, analysis.sourceCount == 1, audio > 0 {
                    LabeledContent(AppString.sourceAudioBitrate.localized, value: (audio / 1_000).formatted(.number.precision(.fractionLength(0...1)).locale(FrameLocalization.currentLocale)) + " kbps")
                        .font(.caption)
                }
                if analysis.sourceCount > 1 {
                    Text(AppString.forMixedSourcesUseTheFirstMainClipsResolutionAndTheHighestMa_ad4384.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                sourceAnalysisWarnings(analysis)
                Button(AppString.useSourceSettings.localized) {
                    selectedQuality = nil; selectedFrameRate = 0
                    settings.mode = .original; settings.megabitsPerSecond = nil; settings.targetMegabytes = nil
                    if let codec = analysis.sourceCodec { settings.codec = codec }
                    if let color = analysis.sourceColor { settings.color = color }
                }.buttonStyle(.bordered).disabled(controlsLocked || analysis.sourceFPS == nil)
            } else if let failure = analysisError {
                Text(FrameLocalization.text(failure)).font(.caption).foregroundStyle(.orange)
                Button(AppString.retry.localized) { analysisID = UUID() }.buttonStyle(.bordered)
            } else {
                Text(AppString.readingSourceVideoInformation.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var geometryControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppString.resolution.localized).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3), spacing: 8) {
                Button { selectedQuality = nil } label: {
                    qualityCard(AppString.original.rawValue, selected: selectedQuality == nil)
                }.buttonStyle(.plain).accessibilityAddTraits(selectedQuality == nil ? .isSelected : [])
                ForEach(ExportQuality.allCases) { quality in
                    Button { selectedQuality = quality } label: {
                        qualityCard(quality.title, selected: selectedQuality == quality)
                    }.buttonStyle(.plain).accessibilityAddTraits(selectedQuality == quality ? .isSelected : [])
                }
            }
            Text(AppString.frameRate.localized).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker(AppString.frameRate.localized, selection: $selectedFrameRate) {
                Text(AppString.original.localized).tag(0)
                ForEach([24, 25, 30, 50, 60], id: \.self) { fps in Text("\(fps)").tag(fps) }
            }.pickerStyle(.segmented)
            if let plan {
                Text("\(Int(plan.size.width)) × \(Int(plan.size.height)) · \(fpsLabel)")
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                if plan.expandsResolution {
                    Text(AppString.outputResolutionExceedsTheSourceUpscalingCannotRestoreMissin_e93dbd.localized)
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
            if adsEnabled { FrameAds.shared.prepareInterstitial() }
            #endif
        } catch is CancellationError { return }
        catch { if !Task.isCancelled { self.error = compositionErrorDetails(error) } }
    }

    // 렌더링/저장/공유 중에는 광고를 표시하지 않으며 성공한 결과를 닫는 자연스러운 전환에서만 요청합니다.
    private func finishResult(_ completion: @escaping () -> Void) {
        guard !finishingResult else { return }
        #if !targetEnvironment(macCatalyst)
        if adsEnabled && adGate.consume() {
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
            Text(AppString.codec.localized).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker(AppString.codec.localized, selection: $settings.codec) {
                ForEach(ExportVideoCodec.allCases) { codec in Text(verbatim: codec.title).tag(codec) }
            }.pickerStyle(.segmented)
            Text(AppString.dynamicRange.localized).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker(AppString.dynamicRange.localized, selection: $settings.color) {
                ForEach(ExportColorMode.allCases) { color in Text(FrameLocalization.text(color.title)).tag(color) }
            }.pickerStyle(.segmented)
            if settings.color.isHDR {
                Text((settings.color == .hdrPQ ? AppString.p1HDRPQDescription : AppString.hdrExportsAs10BitHevcHlgUnsupportedSettingsShowAnErrorQualit_21790f).localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
                if analysis?.sourceColor == .sdr {
                    Text(AppString.convertingSdrToHdrCannotRestoreBrightnessOrColorInformationM_0ed2d5.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            }
            Picker(AppString.compressionMode.localized, selection: Binding(get: { settings.mode }, set: { mode in
                let current = plan?.videoBitrate ?? 1_000_000
                let currentBytes = plan?.estimatedBytes ?? 100_000_000
                settings.mode = mode
                settings.megabitsPerSecond = mode == .manual ? max(0.1, min(160, Double(current) / 1_000_000)) : nil
                settings.targetMegabytes = mode == .targetSize ? max(1, Double(currentBytes) / 1_000_000 * 0.8) : nil
            })) {
                ForEach(ExportCompressionMode.allCases) { mode in Text(FrameLocalization.text(mode.title)).tag(mode) }
            }.pickerStyle(.menu)
            if settings.mode == .manual || settings.mode == .targetSize {
                Text(AppString.fixedBitrateAndTargetSizeDoNotIncreaseAutomaticallyWhenResol_b7171e.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            } else {
                Text(AppString.automaticCompressionAdjustsBitrateToTheSourceAndOutputResolu_92376d.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if settings.mode == .manual {
                HStack {
                    Text(AppString.videoBitrate.localized)
                    Spacer()
                    TextField("Mbps", value: manualRate, format: .number.precision(.fractionLength(0...3)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
                    Text("Mbps").foregroundStyle(AppTheme.secondaryText)
                }.padding(9).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                Picker(AppString.bitratePreset.localized, selection: manualRate) {
                    if let rate = settings.megabitsPerSecond, !ExportVideoSettings.bitrates.contains(rate) {
                        Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps").tag(rate)
                    }
                    ForEach(ExportVideoSettings.bitrates, id: \.self) { rate in
                        Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...2)).locale(FrameLocalization.currentLocale)) + " Mbps").tag(rate)
                    }
                }.pickerStyle(.menu)
                Text(AppString.enterAValueFrom01To160Mbps.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            } else if settings.mode == .targetSize {
                HStack {
                    Text(AppString.targetFileSize.localized)
                    Spacer()
                    TextField("MB", value: targetSize, format: .number.precision(.fractionLength(0...2)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                    Text("MB").foregroundStyle(AppTheme.secondaryText)
                }.padding(9).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                Text(AppString.bitrateIsCalculatedAfterAllowingForAudioAndContainerOverhead_b2c72a.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if let plan {
                estimate(plan)
            } else if analysis != nil {
                Text(FrameLocalization.text(settings.mode == .targetSize ? AppString.noSupportedBitrateFitsTheTargetSizeAdjustTheTargetSize.rawValue : AppString.selectValidExportSettings.rawValue))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .onChange(of: settings.color) { _, color in
            if color.isHDR { settings.codec = .hevc }
        }
        .onChange(of: settings.codec) { _, codec in
            if codec == .h264 { settings.color = .sdr }
        }
    }

    fileprivate func estimate(_ plan: ExportPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if plan.transfer != .none {
                Label(FrameLocalization.text(plan.transfer == .copyMP4 ? AppString.copyOriginalNoReEncoding.rawValue : AppString.keepSourceStreamsNoReEncoding.rawValue), systemImage: "checkmark.circle")
                    .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
            }
            LabeledContent(AppString.targetVideoBitrate.localized, value: (Double(plan.videoBitrate) / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                .font(.caption)
            if plan.audioBitrate > 0 {
                LabeledContent(AppString.targetAudioBitrate.localized, value: (Double(plan.audioBitrate) / 1_000).formatted(.number.precision(.fractionLength(0...1)).locale(FrameLocalization.currentLocale)) + " kbps")
                    .font(.caption)
            }
            bitrateWarnings(plan)
            if let source = plan.sourceBytes, source > 0 {
                let delta = Double(plan.estimatedBytes) / Double(source) - 1
                if delta > 0.01 {
                    Text(AppString.outputSettingsMayProduceALargerFileThanTheOriginalChooseSave_6fb7fd.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            }
            if plan.transfer == .none {
                Text(AppString.targetAverageBitrateActualFileSizeDependsOnTheVideoContent.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder fileprivate func bitrateWarnings(_ plan: ExportPlan) -> some View {
        if let recommended = plan.recommendedVideoBitrate {
            LabeledContent(AppString.balancedRecommendedVideoBitrate.localized, value: (Double(recommended) / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                .font(.caption)
            if Double(plan.videoBitrate) < Double(recommended) * 0.8 {
                Text(AppString.theBitrateIsBelowTheBalancedRecommendationImageQualityMayBeReduced.localized)
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        if let limit = plan.bitrateLimit {
            Text(FrameLocalization.text(limit == .maximum ?
                AppString.automaticBitrateHasReachedTheMaximumSetting160Mbps.rawValue :
                AppString.automaticBitrateHasReachedTheMinimumSetting01Mbps.rawValue))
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
