#!/usr/bin/env python3
"""QA-64 static routing/schema/renderer invariants; Apple runtime is separate."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
app=root/'VideoEditApp'
def src(path):return (app/path).read_text()
workspace=src('Views/EditorMosaicWorkspace.swift')
model=src('Models/MosaicTracks.swift')
engine=src('Media/ManualMosaicAnalyzer.swift')
render=src('Media/FrameRenderPipeline.swift')
editor=src('Views/EditorVideoEditing.swift')
for token in ['beginMosaicWorkspace()', 'editorProject==draft.revision','commitEditorChange(next)']:
    assert token in editor,token
for token in ['frameValid && !busy && !playing','state.dirty.isEmpty','mosaicTargetLimit','func place','func remove','func restore','func changeStyle','func changeRange','FrameRenderPipeline.renderMosaic', 'guard frameValid,original,answer?.original == true,gap.contains(actualTime)', '@inline(never) private func controls']:
    assert token in workspace,token
for token in ['var id = UUID()', 'var anchors:', 'var samples:', 'var appearance: MosaicAppearance?', 'func clipped(to range:', 'guard analysis.sourceFile == clip.fileName', 'x.union(y)', 'uncertain = true','mosaicTracks:self']:
    assert token in model,token
for token in ['AVAssetReaderTrackOutput','CMSampleBufferGetPresentationTimeStamp','VNTrackObjectRequest','reference.distance','reacquire','Task.checkCancellation()','FaceMosaicSampling.isStalled','kCVPixelFormatType_32BGRA','.atomic','SHA256()']:
    assert token in engine,token
assert 'func renderMosaic' in render and 'mosaicTracks' in render
project=(root/'VideoEditApp.xcodeproj/project.pbxproj').read_text()
for name in ['ManualMosaicAnalyzer.swift','MosaicTracks.swift','EditorMosaicWorkspace.swift']:
    assert project.count(name)>=4,name
workflow=(root.parent/'.github/workflows/apple-localization.yml').read_text()
for name in ['testMosaicTrackIdentityRangesSettingsAndLegacyRoundTrip','testMosaicTargetRenderShapesAndUncertainProtection','testMosaicSequentialManualTrackingAndCheckpoint','testMosaicWorkspaceRuntimeMount']:
    assert name in workflow,name
    assert any(name in f.read_text() for f in (root/'VideoEditAppTests').glob('*.swift')),name
print('QA-64 mosaic workspace, independent tracks, range/geometry, renderer, sequential checkpoint and XCTest registration: OK; SDK/device separate.')

# QA-65: preserve exact in-bounds boxes and cancellation-safe Vision fallback.
assert "if x == y { return .visible(x) }" in model
assert "unit.contains(normalized) ? normalized" in model
auto=src("Media/AdvancedMedia.swift")
for token in ["func performVision", "requests.forEach { $0.cancel() }", "current?.cancelReading()", "func facePixelFormat", "detector.usesCPUOnly = cpuVision", "job.currentStage()", "FaceMosaicSampling.isStalled"]:
    assert token in auto, token
assert "job.performVision" in engine and "req.usesCPUOnly = cpuVision" in engine

# The fixture writer must respect AVAssetWriter backpressure; no append after a failed readiness wait.
fixture=(root/'VideoEditAppTests/ProjectModelTests.swift').read_text().split('func testMosaicSequentialManualTrackingAndCheckpoint()',1)[1]
assert fixture.index('context.render(CIImage(cgImage:cg),to:pixel)') < fixture.index('while !input.isReadyForMoreMediaData') < fixture.index('guard adaptor.append(pixel')
assert 'guard ProcessInfo.processInfo.systemUptime < deadline' in fixture
assert 'guard writer.status == .writing' in fixture

# QA-68: timeline transport owns no scrolling parent; settings use their own bounded viewport.
assert 'ScrollViewReader { proxy in' in workspace and 'ScrollView(.vertical) { controls().padding(10).id(' in workspace
assert 'preview.frame(width:layout.previewWidth,height:layout.previewHeight)' in workspace
assert 'transport()' in workspace and 'editor.mosaic.timeSlider' in workspace
assert 'targetControls()' in workspace and 'appearanceControls()' in workspace
assert 'MosaicAnalysisSummaryState.resolve' in workspace
assert 'if dirty { return .pending }' in workspace and 'if hasGaps { return .needsReview }' in workspace
assert 'if !hasTargets { return .idle }' in workspace
assert 'if gaps.indices.contains(focusIndex)' in workspace
assert 'reviewFocus=review.target == nil ? review.span' in workspace
assert 'MosaicReviewTimeLabel.timestamp(duration)' in workspace
assert 'Text(AppString.p1ReviewMosaic.localized)' in workspace
assert 'manualDefaults = Self(ellipse: true, padding: 0, boundedSelection: true)' in model
assert 'let coverage=set.coverage(at:effectivePTS,pendingAnchors:pendingAnchors)' in workspace
assert 'item.paddedBox,let footprint=item.footprint' in render
assert 'region.footprint' in workspace and 'clipped:false' in workspace
assert 'MosaicFramePreview' in workspace and 'modify(recomputeGaps:false)' in workspace
assert 'struct CompoundSelectionBar: View' in editor and 'editor.compound.clearSelection' in editor
assert 'CompoundSelectionBar(count:compoundSelection.count' in editor
for name in ['testManualMosaicExactBoundsAndPendingAnchor','testMosaicLayoutAndCompoundSelectionBarRuntime']:
    assert name in workflow
    assert any(name in f.read_text() for f in (root/'VideoEditAppTests').glob('*.swift'))
print('QA-68 exact mosaic footprint, pending anchor/PTS, fixed transport and compact selection bar: static OK; SDK/device separate.')

# QA-71: 편집 미리보기와 기존 저장 데이터 보호의 분리, 단일 최신 요청 및 자동 확정.
preview = workspace.split('private func preview()->AnyView',1)[1].split('private func transport()',1)[0]
assert preview.index('MosaicSelectionSurface(') < preview.index('transport().padding(.bottom,12)')
assert '.onChange(of:frameRequest,initial:true)' in workspace and '.task(id:MosaicFrameKey' not in workspace
assert 'pendingFrameKey=key' in workspace and 'guard previewWorker==nil else{return}' in workspace
assert 'let tolerance=exact ? CMTime.zero' in workspace and '(!exact || lastExact)' in workspace
assert '!scrubbing && answer?.exact == true && answer?.requested==time' in workspace
assert 'previewGeneration==token,original==raw' in workspace
assert 'protectUncertain:false' in workspace and 'protectUncertain: Bool = true' in render
assert 'coverage.uncertain && protectUncertain' in render
assert workspace.count('applyChanges()') == 2 # 정의, 검토 단계의 명시적 확인
assert 'if workspaceStep == .review { applyChanges() }' in workspace
assert workspace.count('workspaceStep = .review') >= 4
assert 'guard generation==token,state==snapshot else{return}' in workspace
assert 'hasTargets && !dirty && gaps.isEmpty' in model
assert 'start < first.time-0.025' in model and 'end > last.time+0.025' in model
for name in ['testMosaicRegionalPreviewAndAutoApplyPolicy','testMosaicPreviewScrubThenExactFrame']:
    assert name in workflow
    assert any(name in f.read_text() for f in (root/'VideoEditAppTests').glob('*.swift'))
print('QA-71 bottom transport, coalesced frame decode, regional-only workspace preview, verified explicit review apply: static OK; SDK/device separate.')

# QA-73: 화면 밖 상태는 nil(미확인)과 별도 저장하고, 진짜 이탈/재등장 근거만 허용.
for token in ['var offscreen: Bool? = nil','case .offscreen','case .uncertain','sample.observation != .uncertain','markReviewedOffscreen','case (.offscreen,.offscreen)']:
    assert token in model,token
assert 'offscreen:$0.offscreen' in workspace
assert 'case .offscreen: break' in model and 'case .uncertain: uncertain = true' in model
for token in ['struct MosaicExitMotion','MosaicExitMotion.infer','case .ambiguous:', 'exit.noMatch(at:time)','offscreen:true','state.invalidateMotion()', 'manual-mosaic-v4','FRAME-ManualMosaic-v4','referenceSize','conflictingCandidate']:
    assert token in engine,token
assert 'markReviewedOffscreen(in:gap.start...gap.end)' in workspace
assert 'cachedManualGaps[target]?.contains(gap)==true' in workspace
for name in ['testMosaicOffscreenTrackCoverageAndReviewRoundTrip','testMosaicExitMotionRequiresObservedOutwardBoundaryMovement','testMosaicSequentialOffscreenExitAndReentry']:
    assert name in workflow,name
    assert any(name in f.read_text() for f in (root/'VideoEditAppTests').glob('*.swift')),name
print('QA-73 explicit offscreen observation, boundary evidence, re-entry/ambiguity, v4 cache, reviewed absence and SDK test registration: static OK; SDK/device separate.')

# QA-77: separate semantic identity from face coverage and use one confirmation path.
assert 'func fromDetectedFaces' in model and 'previousConfirmed && confirmed' in model
assert 'sample.incomplete != true' in model and 'offscreen:true' in model
assert 'case .automatic:' in workspace and 'case .manual:analyze(automatic:false)' in workspace
assert 'Button{analyze(automatic:false)}' not in workspace and 'Button{if state.set.tracks.isEmpty{analyze(automatic:true)}' not in workspace
assert 'applied(track)?.footprint' in workspace and 'detectedFaceSelection()' in workspace
assert r'observations.map(\.boundingBox)' in auto and 'confirmNegativeRuns' in auto
assert 'face-mosaic-v6' in auto and 'retryUnresolved' in auto and 'retryUnresolved' in engine
assert 'recentTemplate' in engine and 'unresolvedFrames[i].reversed()' in engine
assert 'testMosaicAutomaticObservationCoverageAndConfirmAction' in workflow
assert 'testMosaicAutomaticObservationCoverageAndConfirmAction' in (root/'VideoEditAppTests/ProjectModelTests.swift').read_text()
assert 'fix/mosaic-confirm-and-coverage' in workflow
print('QA-77 confirm routing, automatic coverage, exact footprint, unresolved retry and real-frame recovery: static OK; SDK/device separate.')

# QA-80: 제한적 보수적 복구, 구간별 재분석 및 명시적 검토 승인.
for token in ['recoverShortMisses','recoveryEnvelope','retryWindow(for','mergeRetry','reviewedGaps','unreviewedGaps','approveReview','replaceAutomaticGap']:
    assert token in model,token
for token in ['func recoverGaps','retryGaps([gap])','retryUnresolved:true,detailed:true','dense:batch[0].dense','mosaicApproveReviewHint','invalidateReviews:false']:
    assert token in workspace,token
assert 'sceneCut==false' in auto and 'recoverShortMisses' in auto
assert 'recoverable:' in engine and 'dense:Bool=false' in engine
assert 'testMosaicTargetedRetryRecoveryAndReviewedApproval' in workflow
assert 'testMosaicTargetedRetryRecoveryAndReviewedApproval' in (root/'VideoEditAppTests/ProjectModelTests.swift').read_text()
print('QA-80 targeted recovery, interval reanalysis, distinct review approvals: static OK; SDK/device separate.')

# QA-83: 미확인 구간 자동 스크롤 및 실제 프레임 준비 전 승인 금지.
for token in ['ScrollViewReader', 'proxy.scrollTo("editor.mosaic.reviewSection",anchor:.top)',
              '.id("editor.mosaic.reviewSection")', '.task(id:reviewScrollRequest)',
              'reviewScrollRequest=nil', 'reviewSelection==review', 'reviewAction(review) == .approve',
              'frameReady:frameValid && answer?.original==true', 'actualInside:review.span.contains(actualTime)',
              'case .navigate:navigateReview(review)', 'case .approve:gapToClear=review',
              'mosaicNavigateGap', 'mosaicReviewAbsence', 'action == .waiting', 'showReviewNeeded()']:
    assert token in workspace,token
assert workspace.count('task=nil;progress=nil;showReviewNeeded()') == 2
assert 'MosaicReviewNavigationAction' in model and 'actualInside ? .approve:.navigate' in model
assert 'testMosaicReviewNavigationRequiresSelectedExactOriginalFrame' in workflow
assert 'testMosaicReviewNavigationRequiresSelectedExactOriginalFrame' in (root/'VideoEditAppTests/ProjectModelTests.swift').read_text()
print('QA-83 one-shot review scroll, selected original-frame navigation/approval and SDK registration: static OK; SDK/device separate.')

# QA-86: 실제 PTS 단위 수동 보정은 승인/추적 데이터와 별개이며 재분석 범위를 좁힙니다.
for token in ['MosaicFrameRepair','MosaicRepairRegion','frameRepairs','frameRepair(at:','excludingRepairs',
              'invalidateFrameRepairs','repair.confirmed != false','MosaicRetryBatch','func interpolate']:
    assert token in model,token
for token in ['MosaicCorrectionTiming.index','CMSampleBufferGetSampleTimingInfo','sourceTimestamp:request.sourcePTS',
              'MosaicFrameRepair.interpolate','editor.mosaic.saveRepairFrame','editor.mosaic.repairGap.',
              'previousCorrection','stepCorrection','MosaicRetryBatch.make','tracks:batch.map(\\.window)',
              'for gap in batch.gaps','set.excludingRepairs','next.set.hasTargets']:
    assert token in workspace,token
assert 'let path = cachedUnresolved ? 1-attempt:attempt' in auto
assert 'let path=cachedUnresolved ? 1-attempt:attempt' in engine
assert 'withUnsafeTemporaryAllocation' in engine and 'difference>limit' in engine
assert 'previewRepair.confirmed=changed ? false:savedConfirmed' in workspace and 'sourceTimestamp' in workspace
for name in ['testMosaicPatchScoreKeepsEligibleCandidates','testMosaicManualFrameRepairsExactCoverageAndRoundTrip','testMosaicManualInterpolationAndRetryBatch',
             'testMosaicManualFrameRepairsCompoundSourceMapping','testMosaicCorrectionTimingUsesActualFramePTS']:
    assert name in workflow and name in (root/'VideoEditAppTests/ProjectModelTests.swift').read_text(),name
print('QA-86 exact-frame repair storage, shared render coverage, PTS navigation, interpolation and batched retry: static OK; SDK/device separate.')

# QA-87: 공통 타일, 구간의 단일 탐색/승인, 고정 프레임 탐색/저장과 스크롤 복귀.
card=workspace.split('struct MosaicReviewCard',1)[1].split('enum MosaicReviewTimeLabel',1)[0]
review=workspace.split('private func reviewControls()',1)[1].split('private func reviewTimeLabel',1)[0]
correction_panel=workspace.split('private func correctionControls()',1)[1].split('private func correctionToolBar()',1)[0]
correction_toolbar=workspace.split('private func correctionToolBar()',1)[1].split('private func reviewAction',1)[0]
transport=workspace.split('private func transport()',1)[1].split('private func controls()',1)[0]
assert 'EditorActionTile(title: title.rawValue' in workspace and 'multilineTitle: true' in workspace
assert 'MosaicReviewCard(title:reviewTimeLabel(gap),selected:reviewSelection==review)' in review
assert 'Button{navigateReview' not in review and 'buttonStyle(.bordered' not in review.split('if !savedRepairRanges.isEmpty',1)[1]
assert 'AppString.uxPreviousRange' in review and 'AppString.uxNextRange' in review
assert 'HStack(spacing: EditorActionLayout.spacing, content: actions)' in card
assert 'proxy.scrollTo(MosaicReviewRowID(span:remaining),anchor:.top)' in workspace
assert 'reviewReturnSpan=correction?.gap' in workspace
assert 'editor.mosaic.frameSlider' in transport and 'Slider(' not in correction_panel
assert 'correctionStepButton(-1' in transport and 'correctionStepButton(1' in transport
assert 'guard let session=correction,!session.changed' in workspace
assert 'if correction != nil {\n                Divider()\n                correctionToolBar()' in workspace
assert 'MosaicCorrectionToolBar {' in correction_toolbar and '} secondary:{' in correction_toolbar
assert 'editor.mosaic.saveRepairFrame' in correction_toolbar.split('} secondary:{')[0]
assert 'buttonStyle(.bordered' not in correction_panel+correction_toolbar
for marker in ['saveCorrection()', 'confirmInterpolation=true','confirmEmptyFrame=true',
               'previousRepairForCopy','session.saved','removeFrameRepair(saved)']:
    assert marker in correction_toolbar, marker
assert 'EditorToolbarMetrics.rowHeight' in workspace
assert 'testMosaicReviewAndCorrectionToolsRuntime' in workflow
assert 'testMosaicReviewAndCorrectionToolsRuntime' in (root/'VideoEditAppTests/EditorPerformanceTests.swift').read_text()
print('QA-87 shared action tiles, independent PTS transport, pinned frame save, review identity/return and SDK registration: static OK; SDK/device separate.')

timing=workspace.split('struct MosaicCorrectionTiming',1)[1].split('private struct MosaicCorrectionSession',1)[0]
assert 'presentationSamples(asset:asset,track:track,range:timeRange' in timing
assert 'kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange' in timing and 'kCVPixelFormatType_32BGRA' in timing
assert 'CMSampleBufferGetImageBuffer(sample) != nil' in timing and 'CMSampleBufferGetPresentationTimeStamp(sample)' in timing
assert 'outputSettings:nil' not in timing
assert 'Task.checkCancellation()' in timing and 'reader.cancelReading()' in timing

# QA-88: 직접 진입 및 편집 중 실제 모자이크, 레거시 기본값과 신규 타원 분리.
assert 'static let defaults = Self()' in model and 'var ellipse = false' in model
assert 'static let manualDefaults = Self(ellipse: true, padding: 0, boundedSelection: true)' in model
assert 'openCorrectionAtPlayhead()' in workspace and 'editor.mosaic.directFrameCorrection' in workspace
assert 'editor.mosaic.directFrameTimeline' in transport
assert 'MosaicCorrectionNavigation.window(at:' in workspace and 'center-2' in workspace and 'center+2' in workspace
assert 'seekDirectCorrection(to:target,direction:direction)' in workspace
assert 'enabled:correction != nil ? correctionFrameReady:' in preview
assert 'showMarkers:correction != nil ? correctionFrameReady:' in preview
assert 'correction=session;original=false;version+=1' in workspace
assert 'original=false;version+=1' in correction_toolbar
assert 'correctionPreviewSet(state.set' in workspace and 'presentedFrameKey==frameRequest' in workspace
assert 'guard var session=correction,correctionPreviewCurrent,state.dirty.isEmpty' in workspace
assert 'empty ? original:!session.regions.isEmpty' in workspace
assert 'if session.direct{autoMode=false}' in workspace
assert 'previousRepairForCopy' in workspace and 'interpolationFrames(local,previous:previous,current:session.repair)' in workspace
assert 'if let range{reader.timeRange=range}' in timing and 'trackEnd.isFinite,upper>=trackEnd,trackEnd>pts' in timing
assert '.fixedSize(horizontal: false, vertical: true)' in card
assert 'testMosaicDirectFrameNavigationAndLiveDraftRendering' in workflow
assert 'testMosaicDirectFrameNavigationAndLiveDraftRendering' in (root/'VideoEditAppTests/ProjectModelTests.swift').read_text()
print('QA-88 direct PTS windows, editable rendered draft, original comparison, safe save, ellipse and legacy defaults: static OK; SDK/device separate.')

# QA-89: 리뷰에서 확인한 실제 프레임과 원본 비교 상태를 진입 중 보존.
assert 'prepareCorrection(at:gap.start,reviewGap:gap)' not in workspace
assert 'enterCorrection(reviewGap:gap)' in workspace and 'enterCorrection(reviewGap:nil)' in workspace
assert 'frameValid && presentedFrameKey==frameRequest ? answer:nil' in workspace
assert 'preferredPTS:sameFrame ? displayed?.sourcePTS:nil' in workspace
assert 'MosaicCorrectionNavigation.entryIndex(frames,at:requested,gap:reviewGap,preferredPTS:preferredPTS)' in workspace
assert 'return eligible.first{abs(frames[$0].pts-preferredPTS)<0.000001}' in workspace
assert 'if entering{original=retainOriginal}' in workspace
assert 'reviewTimeLabel(session.gap)' in transport and 'editor.mosaic.correctionRange' in transport
assert 'testMosaicCorrectionEntryPreservesDisplayedPlayhead' in workflow
assert 'testMosaicCorrectionEntryPreservesDisplayedPlayhead' in (root/'VideoEditAppTests/ProjectModelTests.swift').read_text()
print('QA-89 current displayed PTS, review entry, direct entry and range transport: static OK; SDK/device separate.')

# QA-90: 현재 정확 PTS에 렌더된 추적 결과와 수동 추가 영역은 중복 저장하지 않고 함께 표시합니다.
assert "answer?.coverage.trackedRegions(in:state.set.tracks)" in workspace
assert "existingRegions.count + session.regions.count" in workspace
assert "editor.mosaic.frameTargetCount" in workspace
assert "func trackedRegions(in tracks:" in model
assert "testMosaicCorrectionCountsExistingVisibleRegions" in workflow
