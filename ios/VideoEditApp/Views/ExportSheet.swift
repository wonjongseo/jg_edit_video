import SwiftUI
import AVKit
import UIKit
import Combine
import Photos

@MainActor
struct ExportSheet: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var exporter = VideoExporter()
    let project: EditProject
    let library: ProjectLibrary
    let adsEnabled: Bool
    let allowsOriginalDeletion: Bool
    let tutorialHighlightStart: Bool
    let onTutorialExportStart: () -> Void
    @State private var outputURL: URL?
    @State private var error: String?
    @State private var showShare = false
    @State private var showFileSave = false
    @State private var saving = false
    @State private var savedToPhotos = false
    @State private var savedToFiles = false
    @State private var deleteOriginals = false
    @State private var originalDeletionFailed = false
    @State private var originalsDeleted = false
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
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var exportPreview = ExportPlaybackSession()
    @State private var preferredHDR: ExportColorMode = .hdrHLG
    private enum ScrollAnchor: Hashable { case settingsTop, exportActions }
    private var isShowingResultOrProgress: Bool { exporter.isExporting || outputURL != nil || exportTask != nil }

    init(project: EditProject, library: ProjectLibrary, adsEnabled: Bool = true, allowsOriginalDeletion: Bool = true, tutorialHighlightStart: Bool = false, onTutorialExportStart: @escaping () -> Void = {}) {
        self.project = project; self.library = library; self.adsEnabled = adsEnabled; self.tutorialHighlightStart = tutorialHighlightStart
        self.onTutorialExportStart = onTutorialExportStart
        self.allowsOriginalDeletion = allowsOriginalDeletion
        _deleteOriginals = State(initialValue: UserDefaults.standard.bool(forKey: MainClipDeletionPreference.key))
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
                EditorWorkspaceHeader(title: AppString.export.rawValue) {
                    EditorBackButton(label: AppString.closeExport.rawValue) {
                if exporter.isExporting || exportTask != nil { cancelExport() }
                else if !saving { finishResult { dismiss() } }
                    }.disabled(saving || finishingResult || exporter.stage == .cancelling && exporter.isExporting)
                } trailing: {
                    EmptyView()
                }
                Divider()
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(spacing: 12) {
                            if isShowingResultOrProgress {
                                exportActions.id(ScrollAnchor.exportActions)
                            } else {
                                ExportPlaybackPreview(session: exportPreview) {
                                    exportPreview.prepare(project: project, library: library)
                                }.id(ScrollAnchor.settingsTop)
                                if analysis == nil { sourceInformation }
                                if let analysis, !showAdvancedEncoding {
                                    sourceAnalysisWarnings(analysis)
                                }
                                geometryControls.disabled(controlsLocked)
                                    .tutorialHighlight(tutorialHighlightStart && !controlsLocked && outputURL == nil)
                                quickCompressionControls.disabled(controlsLocked)
                                if !showAdvancedEncoding { exportEncodingSummary }
                                DisclosureGroup(isExpanded: $showAdvancedEncoding) {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ExportEncodingControls(settings: $settings, plan: plan, analysis: analysis)
                                            .disabled(controlsLocked)
                                        if analysis != nil { sourceInformation }
                                    }.padding(.top, 8)
                                } label: {
                                    Label(AppString.uxAdvancedSettings.localized, systemImage: "gearshape")
                                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                                }.tint(AppTheme.accent)
                                    .padding(.horizontal, 12)
                                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                            }
                    }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16).frame(maxWidth: 620)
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
                if adsEnabled && scenePhase == .active { FrameAds.shared.prepareInterstitial() }
                #endif
            }
        }.frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true))
        .task(id: analysisID) { await analyzeSource() }
        .onAppear {
            if scenePhase == .active && !isShowingResultOrProgress {
                exportPreview.prepare(project: project, library: library)
            }
        }
        .onDisappear { exportPreview.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { exportPreview.stop() }
            else {
                if !isShowingResultOrProgress { exportPreview.prepare(project: project, library: library) }
                #if !targetEnvironment(macCatalyst)
                if adsEnabled { FrameAds.shared.prepareInterstitial() }
                #endif
            }
        }
        .onChange(of: isShowingResultOrProgress) { _, showing in
            if showing { exportPreview.stop() }
            else if scenePhase == .active { exportPreview.prepare(project: project, library: library) }
        }
        .onChange(of: settings.color) { _, color in
            if color.isHDR { preferredHDR = color }
        }
        .interactiveDismissDisabled(exporter.isExporting || exportTask != nil || saving || finishingResult || (adsEnabled && FrameAdConfiguration.mode != nil && adGate.delivered))
        .presentationDetents([.large]).presentationDragIndicator(.hidden)
        #if targetEnvironment(macCatalyst)
        .sheet(isPresented: $showFileSave) {
            if let outputURL { ExportFilePicker(url: outputURL) { completed in
                showFileSave = false
                guard completed else { return }
                savedToFiles = true
                if deleteOriginals { Task { await deleteExportOriginals() } }
            } }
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
        .alert(AppString.deletePhotoOriginalNotDeleted.localized, isPresented: $originalDeletionFailed) {
            Button(AppString.ok.localized, role: .cancel) {}
        }
        .alert(AppString.exportFailed.localized, isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button(AppString.ok.localized, role: .cancel) {} } message: { Text(FrameLocalization.text(error ?? "")) }
    }

    private var quickCompressionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    quickCompressionCard(.economy, icon: "leaf")
                    quickCompressionCard(.balanced, icon: "scale.3d")
                    quickCompressionCard(.high, icon: "diamond")
                }
                VStack(spacing: 8) {
                    quickCompressionCard(.economy, icon: "leaf")
                    quickCompressionCard(.balanced, icon: "scale.3d")
                    quickCompressionCard(.high, icon: "diamond")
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
                .frame(maxWidth: .infinity, minHeight: 70)
                .background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.surface,
                            in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(selected ? AppTheme.accent : AppTheme.line, lineWidth: selected ? 1.5 : 1))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 13))
                            .foregroundStyle(AppTheme.accent).padding(5).accessibilityHidden(true)
                    }
                }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var exportStartFooter: some View {
        VStack(spacing: 6) {
            if let plan {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "externaldrive").font(.system(size: 19))
                        .foregroundStyle(AppTheme.accent).accessibilityHidden(true)
                    Text(AppString.estimatedFileSize.localized).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(verbatim: FrameLocalization.byteCount(plan.estimatedBytes, style: .file))
                            .font(.headline).monospacedDigit().foregroundStyle(AppTheme.accent)
                        if let source = plan.sourceBytes, source > 0 {
                            let delta = Double(plan.estimatedBytes) / Double(source) - 1
                            HStack(spacing: 4) {
                                Text(AppString.estimatedSizeVsSource.localized)
                                Text(verbatim: ExportSizeComparison.format(delta))
                            }.font(.caption2.monospacedDigit())
                                .foregroundStyle(delta > 0.01 ? .orange : AppTheme.secondaryText)
                        }
                    }.multilineTextAlignment(.trailing)
                }.accessibilityElement(children: .combine)
            } else if analyzing {
                ProgressView(AppString.sourceMediaInformation.localized).font(.caption)
            } else {
                Text(AppString.selectValidExportSettings.localized).font(.caption).foregroundStyle(.orange)
            }
            Button {
                guard !controlsLocked, plan != nil else { return }
                onTutorialExportStart()
                exportPreview.stop()
                exportTask = Task {
                    await exportPreview.drain()
                    if !Task.isCancelled { await render() }
                    exportTask = nil
                }
            } label: {
                Text(AppString.startExport.localized).font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain).disabled(controlsLocked || plan == nil)
                .opacity(controlsLocked || plan == nil ? 0.5 : 1)
                .tutorialHighlight(tutorialHighlightStart && !controlsLocked && plan != nil, priority: 10)
        }.padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: 620)
            .frame(maxWidth: .infinity).background(AppTheme.surface)
    }

    private var exportEncodingSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let plan {
                if plan.transfer != .none {
                    Label(FrameLocalization.text(plan.transfer == .copyMP4 ? AppString.copyOriginalNoReEncoding.rawValue : AppString.keepSourceStreamsNoReEncoding.rawValue), systemImage: "checkmark.circle")
                        .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                }
                ExportEncodingControls(settings: $settings, plan: plan, analysis: analysis).bitrateWarnings(plan, includeRecommendation: false)
                if let source = plan.sourceBytes, source > 0, Double(plan.estimatedBytes) / Double(source) - 1 > 0.01 {
                    Text(AppString.outputSettingsMayProduceALargerFileThanTheOriginalChooseSave_6fb7fd.localized)
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
            } else if analysis != nil {
                Text(AppString.selectValidExportSettings.localized).font(.caption).foregroundStyle(.orange)
            }
        }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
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
                if !exportOriginalIdentifiers.isEmpty && !originalsDeleted {
                    if savedToPhotos || savedToFiles {
                        Button(role: .destructive) { Task { await deleteExportOriginals() } } label: {
                            Label(AppString.deletePhotoOriginalAlso.localized, systemImage: "trash")
                        }.disabled(saving || finishingResult)
                    } else {
                        Toggle(AppString.deletePhotoOriginalAlso.localized, isOn: $deleteOriginals)
                            .disabled(saving || finishingResult)
                    }
                    Text(AppString.deletePhotoOriginalWarning.localized).font(.caption).foregroundStyle(.secondary)
                }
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
                    finishResult { self.outputURL = nil; savedToPhotos = false; savedToFiles = false; originalsDeleted = false; adGate.reset() }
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

    private var resolutionLabel: String {
        let title = selectedQuality.map(\.title) ?? AppString.original.localized
        guard let plan else { return title }
        return "\(title) (\(Int(plan.size.width))×\(Int(plan.size.height)))"
    }

    private var geometryControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppString.settings.localized).font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.secondaryText)
            exportSettingRow(AppString.resolution, icon: "rectangle") {
                Menu {
                    Button { selectedQuality = nil } label: {
                        optionLabel(AppString.original.localized, selected: selectedQuality == nil)
                    }
                    ForEach(ExportQuality.allCases) { quality in
                        Button { selectedQuality = quality } label: {
                            optionLabel(quality.title, selected: selectedQuality == quality)
                        }
                    }
                } label: { menuValue(resolutionLabel) }
                    .accessibilityLabel(Text(AppString.resolution.localized))
                    .accessibilityValue(Text(verbatim: resolutionLabel))
            }
            exportSettingRow(AppString.frameRate, icon: "rectangle.on.rectangle") {
                Menu {
                    Button { selectedFrameRate = 0 } label: {
                        optionLabel(AppString.original.localized, selected: selectedFrameRate == 0)
                    }
                    ForEach([24, 25, 30, 50, 60], id: \.self) { fps in
                        Button { selectedFrameRate = fps } label: {
                            optionLabel("\(fps) FPS", selected: selectedFrameRate == fps)
                        }
                    }
                } label: { menuValue(selectedFrameRate == 0 ? AppString.original.localized + " · " + fpsLabel : fpsLabel) }
                    .accessibilityLabel(Text(AppString.frameRate.localized))
                    .accessibilityValue(Text(verbatim: fpsLabel))
            }
            exportSettingRow(AppString.codec, icon: "cpu") {
                Menu {
                    ForEach(ExportVideoCodec.allCases) { codec in
                        Button {
                            settings.codec = codec
                            if codec == .h264 { settings.color = .sdr }
                        } label: { optionLabel(codec.title, selected: settings.codec == codec) }
                    }
                } label: { menuValue(settings.codec.title) }
                    .accessibilityLabel(Text(AppString.codec.localized))
                    .accessibilityValue(Text(verbatim: settings.codec.title))
            }
            HStack(spacing: 10) {
                Image(systemName: "sun.max").font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                    .frame(width: 24).accessibilityHidden(true)
                Text(verbatim: AppString.exportHDR.localized).font(.subheadline.weight(.medium))
                Spacer(minLength: 4)
                Text(verbatim: settings.color.isHDR ? FrameLocalization.text(settings.color.title) : AppString.exportSDR.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
                    .multilineTextAlignment(.trailing)
                Toggle(isOn: Binding(get: { settings.color.isHDR }, set: { enabled in
                    if enabled {
                        settings.codec = .hevc
                        settings.color = preferredHDR
                    } else {
                        if settings.color.isHDR { preferredHDR = settings.color }
                        settings.color = .sdr
                    }
                })) {
                    Text(verbatim: AppString.exportHDR.localized)
                }.labelsHidden().tint(AppTheme.accent)
                    .accessibilityLabel(Text(verbatim: AppString.exportHDR.localized))
                    .accessibilityValue(Text(verbatim: FrameLocalization.text(settings.color.title)))
            }.padding(.horizontal, 12).frame(minHeight: 52)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            if let plan, plan.expandsResolution {
                Text(AppString.outputResolutionExceedsTheSourceUpscalingCannotRestoreMissin_e93dbd.localized)
                    .font(.caption).foregroundStyle(.orange)
            }
            if settings.color.isHDR, analysis?.sourceColor == .sdr {
                Text(AppString.convertingSdrToHdrCannotRestoreBrightnessOrColorInformationM_0ed2d5.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }
    }

    private func exportSettingRow<Control: View>(_ title: AppString, icon: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 19)).foregroundStyle(AppTheme.accent)
                .frame(width: 24).accessibilityHidden(true)
            Text(title.localized).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            control()
        }.padding(.horizontal, 12).frame(minHeight: 52)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func menuValue(_ value: String) -> some View {
        HStack(spacing: 7) {
            Text(verbatim: value).font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
        }.foregroundStyle(AppTheme.accent).padding(.horizontal, 10).padding(.vertical, 8)
            .frame(minHeight: 44).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
    }

    private func optionLabel(_ value: String, selected: Bool) -> some View {
        HStack {
            Text(verbatim: value)
            if selected { Image(systemName: "checkmark") }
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

    private func render() async {
        adGate.reset()
        do {
            let url = try await exporter.export(project: project, library: library, quality: selectedQuality, frameRate: selectedFrameRate, settings: settings, sourceAnalysis: analysis, sharedSources: exportPreview.sources)
            guard !Task.isCancelled else { return }
            adGate.rendered()
            outputURL = url
            #if !targetEnvironment(macCatalyst)
            if adsEnabled && scenePhase == .active { FrameAds.shared.prepareInterstitial() }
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
    // Project media is copied on import. Only delete identified device-local Photos videos,
    // and never a source still referenced by another project.
    private var exportOriginalIdentifiers: [String] {
        guard allowsOriginalDeletion, !library.indexLoadFailed,
              let device = UIDevice.current.identifierForVendor?.uuidString else { return [] }
        let clips = project.clips + (project.videoLayers ?? []).map(\.clip)
        let protected = library.projects.filter { $0.id != project.id }.flatMap {
            $0.clips + ($0.videoLayers ?? []).map(\.clip)
        }.compactMap(\.photoLibrarySource).filter { $0.deviceIdentifier == device }
        let blocked = Set(protected.map(\.localIdentifier))
        return Array(Set(clips.compactMap { clip -> String? in
            guard !clip.isStillImage, clip.multicam == nil,
                  let source = clip.photoLibrarySource, source.deviceIdentifier == device,
                  !blocked.contains(source.localIdentifier) else { return nil }
            return source.localIdentifier
        })).sorted()
    }

    private func deleteExportOriginals() async {
        guard outputURL != nil, savedToPhotos || savedToFiles, !originalsDeleted else { return }
        let wasSaving = saving
        saving = true
        defer { saving = wasSaving }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let granted = status == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .readWrite) : status
        guard granted == .authorized || granted == .limited else { originalDeletionFailed = true; return }
        let identifiers = exportOriginalIdentifiers
        guard !identifiers.isEmpty else { return }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var videos: [PHAsset] = []
        fetched.enumerateObjects { asset, _, _ in
            if asset.mediaType == .video { videos.append(asset) }
        }
        guard !videos.isEmpty else { originalDeletionFailed = true; return }
        do {
            let targets = videos as NSArray
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(targets)
            }
            originalsDeleted = true
        } catch { originalDeletionFailed = true }
    }

    private func save(_ url: URL) async {
        let resultID = adGate.resultID
        saving = true; defer { saving = false }
        do {
            try await exporter.saveToPhotos(url)
            savedToPhotos = true
            adGate.recordDelivery(result: resultID)
            if deleteOriginals { await deleteExportOriginals() }
        } catch { self.error = error.localizedDescription }
    }
}

// 별도의 저해상도 실제 합성. 편집기 플레이어와 출력을 공유하거나 원본만 재생하지 않습니다.
@MainActor
final class ExportPlaybackSession: ObservableObject {
    let sources = CompositionBuilder.SourceCache()
    let player = AVPlayer()
    @Published private(set) var ready = false
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    @Published private(set) var duration: Double = 0
    @Published private(set) var poster: UIImage?
    private var preparation: Task<Void, Never>?
    private var generation = UUID()

    func prepare(project: EditProject, library: ProjectLibrary) {
        guard !ready, !loading else { return }
        let previous = preparation
        previous?.cancel()
        let request = UUID()
        generation = request
        loading = true
        failure = nil
        preparation = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, self.generation == request else { return }
            do {
                let result = try await CompositionBuilder.make(project: project, library: library,
                    quality: .p720, includeOverlays: true, frameRate: 30,
                    forceCustomVideoComposition: true, exportColor: .sdr, sharedSources: self.sources)
                try Task.checkCancellation()
                guard self.generation == request else { return }
                let item = AVPlayerItem(asset: result.composition)
                item.videoComposition = result.videoComposition
                item.audioMix = result.audioMix.inputParameters.isEmpty ? nil : result.audioMix
                item.preferredForwardBufferDuration = 1
                self.player.actionAtItemEnd = .pause
                self.player.replaceCurrentItem(with: item)
                let duration = try await result.composition.load(.duration).seconds
                guard duration.isFinite, duration > 0 else { throw ExportError.noClips }
                for _ in 0..<160 {
                    try Task.checkCancellation()
                    if item.status != .unknown { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard item.status == .readyToPlay else {
                    throw item.error ?? NSError(domain: "FRAME.ExportPreview", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: AppString.previewPreparationTimedOut.localized])
                }
                try Task.checkCancellation()
                guard self.generation == request else { return }
                // 정지 상태에서도 첫 합성 프레임을 표시하며 원본 커버로 대체하지 않습니다.
                if let image = try? await EditorPausedFrameRenderer.shared.frame(
                    asset: item.asset, videoComposition: result.videoComposition, time: 0) {
                    try Task.checkCancellation()
                    guard self.generation == request else { return }
                    self.poster = UIImage(cgImage: image)
                }
                try Task.checkCancellation()
                guard self.generation == request else { return }
                self.duration = duration
                self.ready = true
                self.loading = false
            } catch {
                guard self.generation == request, !Task.isCancelled else { return }
                self.player.replaceCurrentItem(with: nil)
                self.failure = compositionErrorDetails(error)
                self.loading = false
            }
        }
    }

    func stop() {
        generation = UUID()
        preparation?.cancel()
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        ready = false
        loading = false
        duration = 0
        poster = nil
        failure = nil
    }

    func drain() async {
        await preparation?.value
        preparation = nil
        await EditorPausedFrameRenderer.shared.releaseCaches()
        FrameRenderPipeline.clearCaches()
    }

    func playbackFailed(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem, item === player.currentItem else { return }
        stop()
        failure = AppString.compositionErrorOccurredDuringVideoPlayback.localized
    }
}

@MainActor
private struct ExportPlaybackPreview: View {
    @ObservedObject var session: ExportPlaybackSession
    let retry: () -> Void
    @State private var position: Double = 0
    @State private var dragging = false
    @State private var playing = false
    @State private var resumeAfterSeek = false
    @State private var seekID = UUID()
    @State private var seeking = false
    @State private var showPoster = true

    var body: some View {
        ZStack {
            Color.black
            if session.ready {
                EditorPlayerView(player: session.player).allowsHitTesting(false)
                if showPoster, let poster = session.poster {
                    Image(uiImage: poster).resizable().scaledToFit().allowsHitTesting(false).accessibilityHidden(true)
                }
                Button {
                    if playing {
                        session.player.pause()
                        playing = false
                    } else if position >= session.duration - 0.08 {
                        seek(0, resume: true)
                    } else {
                        showPoster = false
                        session.player.play()
                        playing = true
                    }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 54, height: 54).background(.black.opacity(0.55), in: Circle())
                }.buttonStyle(.plain).disabled(seeking || dragging)
                    .accessibilityLabel(Text((playing ? AppString.pause_4f51c0 : AppString.play).localized))
                    .padding(.bottom, 28)
                VStack {
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Text(verbatim: position.timeLabel)
                        Slider(value: Binding(get: { position }, set: { value in
                            position = value
                            if !dragging { seek(value, resume: playing || resumeAfterSeek) }
                        }), in: 0...max(0.01, session.duration), onEditingChanged: { editing in
                            if editing {
                                resumeAfterSeek = playing
                                dragging = true
                                session.player.pause()
                                playing = false
                            } else {
                                dragging = false
                                seek(position, resume: resumeAfterSeek)
                            }
                        }).tint(.white).accessibilityLabel(Text(AppString.previewPlayhead.localized))
                        Text(verbatim: session.duration.timeLabel)
                    }.font(.caption2.monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .background(.black.opacity(0.55))
                }
            } else if let failure = session.failure {
                VStack(spacing: 8) {
                    Text(AppString.compositionErrorOccurredDuringVideoPlayback.localized).font(.caption.weight(.semibold))
                    Text(FrameLocalization.text(failure)).font(.caption2).lineLimit(3)
                    Button(AppString.retry.localized, action: retry).buttonStyle(.bordered)
                }.foregroundStyle(.white).multilineTextAlignment(.center).padding(12)
            } else {
                ProgressView(AppString.loadingVideoFrame.localized).tint(.white).foregroundStyle(.white)
            }
        }.aspectRatio(16.0 / 9, contentMode: .fit)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in
                guard session.ready, !dragging, !seeking else { return }
                let time = session.player.currentTime().seconds
                if time.isFinite {
                    let next = min(session.duration, max(0, time))
                    if abs(next - position) > 0.001 { position = next }
                }
                let active = session.player.rate != 0
                if playing != active { playing = active }
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { notification in
                session.playbackFailed(notification)
            }
            .onChange(of: session.ready) { _, ready in
                if !ready { seekID = UUID(); seeking = false; dragging = false; playing = false; position = 0; resumeAfterSeek = false; showPoster = true }
            }
    }

    private func seek(_ value: Double, resume: Bool) {
        guard session.ready, let item = session.player.currentItem else { return }
        let id = UUID()
        seekID = id
        seeking = true
        showPoster = false
        resumeAfterSeek = resume
        session.player.pause()
        item.cancelPendingSeeks()
        let target = min(max(0, value), max(0, session.duration - 1.0 / 30.0))
        session.player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard seekID == id, session.player.currentItem === item else { return }
                seeking = false
                resumeAfterSeek = false
                if finished && resume { session.player.play(); playing = true }
                else { playing = false }
            }
        }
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
            if settings.color.isHDR {
                Picker(AppString.dynamicRange.localized, selection: $settings.color) {
                    ForEach([ExportColorMode.hdrHLG, .hdrPQ]) { color in
                        Text(FrameLocalization.text(color.title)).tag(color)
                    }
                }.pickerStyle(.segmented)
            }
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

    @ViewBuilder fileprivate func bitrateWarnings(_ plan: ExportPlan, includeRecommendation: Bool = true) -> some View {
        if let recommended = plan.recommendedVideoBitrate {
            if includeRecommendation {
                LabeledContent(AppString.balancedRecommendedVideoBitrate.localized, value: (Double(recommended) / 1_000_000).formatted(.number.precision(.fractionLength(0...3)).locale(FrameLocalization.currentLocale)) + " Mbps")
                    .font(.caption)
            }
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
    let close: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(close: close) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let close: (Bool) -> Void
        init(close: @escaping (Bool) -> Void) { self.close = close }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { close(!urls.isEmpty) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { close(false) }
    }
}
#endif
