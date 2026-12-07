#!/usr/bin/env python3
"""P1 source contracts and a native RNNoise inference smoke test; not Apple UI QA."""
from pathlib import Path
import ctypes as c
import math
import random
import subprocess
import tempfile
import sys

root = Path(__file__).resolve().parents[1]
app = root / 'VideoEditApp'
models = (app / 'Models/EditClip.swift').read_text()
ui = (app / 'Views/EditorVideoEditing.swift').read_text()
timeline = (app / 'Views/EditorTimeline.swift').read_text()
renderer = (app / 'Media/FrameRenderPipeline.swift').read_text()
media = (app / 'Media/AdvancedMedia.swift').read_text()
backup = (app / 'Models/ProjectBackup.swift').read_text()
pbx = (root / 'VideoEditApp.xcodeproj/project.pbxproj').read_text()
assert 'compoundSelectionRange' in models and 'groupMainClips' in models
assert 'compoundSelecting' in timeline and 'showLeadingTrim' in timeline and 'showTrailingTrim' in timeline
assert 'MosaicTargetPanel' in ui and 'VNTrackObjectRequest' in media
assert 'privacyBoxes(at: time)' in renderer and '?? [extent]' in renderer
assert 'sourceTime = clip.start + local' in renderer
assert 'subjectFill' in renderer and 'VNGenerateObjectnessBasedSaliencyImageRequest' in media
assert 'VNTranslationalImageRegistrationRequest' in media and 'motion.correction(at: sourceTime)' in renderer
assert 'CIDissolveTransition' in media and 'CMSampleBufferGetPresentationTimeStamp' in media
assert 'AVAssetExportPresetPassthrough' in media and 'blendUnsupported' in media
assert 'switchMulticam' in ui and 'clip.multicam?.angles' in backup
assert 'interpolationOriginalFile' in backup
assert 'trimCompoundGroup' in models and 'movingRange' in (app/'Views/EditorTimelineLayout.swift').read_text()
assert 'replacingTail' in models and 'reviewGaps' in models and 'seeds: [CGRect]' in media
assert 'editorProject == revisionState' in ui
assert 'VNHomographicImageRegistrationRequest' in media and 'motion.rotation(at: sourceTime)' in renderer
assert 'VNGenerateOpticalFlowRequest' in media and 'makeMotionFields' in media
assert 'kVTProfileLevel_HEVC_Main10_AutoLevel' in media and 'targetFPS' in media
assert 'MulticamPreviewPanel' in ui and 'atHostTime: host' in ui and 'changeMulticamReference' in ui
assert 'separateSpeechPair' in (app/'Views/EditorAudio.swift').read_text()
assert 'HDRSourceScopes' in (app/'Media/ColorFilterRenderer.swift').read_text()
assert 'CompoundRenderSpan' in models and 'compoundImage(output' in renderer
assert 'centerKeys' in models and 'setReframeKey' in ui
assert 'residualShape' in media and 'rowMotion' in media and 'CIPerspectiveTransform' in renderer
assert 'flowMergeSource' in media and 'mode.formatTransfer' in media
assert 'audioRange.intersection(range)' in media and 'CMTimeRangeGetIntersection(audioRange, range)' not in media
creation = (app/'Views/EditorMulticamCreation.swift').read_text()
assert 'MulticamPCM.refine' in creation and 'MulticamTimecode.read' in creation and 'PreviewProxyCache.prepare' in ui
assert 'PQFrameCompositor' in (app/'Media/FrameCompositor.swift').read_text()
assert 'ToneMappedSDRFrameCompositor' in (app/'Media/FrameCompositor.swift').read_text()
assert 'HDRSignalMath' in (app/'Media/ColorFilterRenderer.swift').read_text()

tests = (root/'VideoEditAppTests/ProjectModelTests.swift').read_text()
for name in ['testP1CompoundIntervalTrimAndGroupedDrag','testP1MultipleTargetLossAndTailCorrection',
             'testP1OptionalRotationIsCompatibleWithOldProjects','testP1MulticamReferenceMetadataRoundTrip',
             'testP1CommercialCompoundStyleContinuityUndoAndRender','testP1CommercialReframeKeysAreSourceTimedAndResettable',
             'testP1CommercialPerspectiveCoverageAndLegacyWarp','testP1CommercialPCMAndTimecodeSync','testP1CommercialPQAndHLGReferenceMath']:
    assert name in tests
assert 'RNNoise-LICENSE.txt in Resources' in pbx
assert 'SWIFT_OBJC_BRIDGING_HEADER = VideoEditApp/Frame-Bridging-Header.h' in pbx
assert 'rnnoise_process_frame(states[channel]' in (app/'Views/EditorMediaServices.swift').read_text()
assert 'sourceScope(histogram.lumaWaveform' in (app/'Views/EditorColor.swift').read_text()
rn = app / 'Media/RNNoise'
files = ['denoise.c','rnn.c','rnn_data.c','rnn_reader.c','pitch.c','kiss_fft.c','celt_lpc.c']
for f in files:
    assert f'{f} in Sources' in pbx
with tempfile.TemporaryDirectory() as tmp:
    lib = Path(tmp) / ('noise.dylib' if sys.platform == 'darwin' else 'noise.so')
    subprocess.run(['cc','-O2','-fPIC','-dynamiclib' if sys.platform=='darwin' else '-shared',
                    '-o',str(lib),*[str(rn/f) for f in files],'-lm'],check=True)
    noise=c.CDLL(str(lib))
    noise.rnnoise_get_frame_size.restype=c.c_int
    noise.rnnoise_create.argtypes=[c.c_void_p];noise.rnnoise_create.restype=c.c_void_p
    noise.rnnoise_destroy.argtypes=[c.c_void_p]
    noise.rnnoise_process_frame.argtypes=[c.c_void_p,c.POINTER(c.c_float),c.POINTER(c.c_float)]
    noise.rnnoise_process_frame.restype=c.c_float
    assert noise.rnnoise_get_frame_size()==480
    state=noise.rnnoise_create(None);assert state
    rnd=random.Random(12)
    total_out=0.0;total_change=0.0;previous=None
    try:
        for n in range(100):
            values=[1700*math.sin(2*math.pi*220*(n*480+i)/48000)+rnd.uniform(-1200,1200) for i in range(480)]
            a=(c.c_float*480)(*values); b=(c.c_float*480)()
            probability=noise.rnnoise_process_frame(state,b,a)
            assert math.isfinite(probability) and 0<=probability<=1.001
            assert all(math.isfinite(x) for x in b)
            if previous:
                total_out+=sum(x*x for x in b)
                total_change+=sum((x-y)**2 for x,y in zip(b,previous))
            previous=values
    finally: noise.rnnoise_destroy(state)
    assert total_out>0 and total_change>0
print('P1 static source contracts and real bundled RNNoise native inference passed; Swift/Xcode and device media QA remain required.')

# 병합 그룹의 공통 도구/타임라인/저장/렌더 연결: 새 경로가 개별 클립으로 퇴행하지 않는다.
group_model = (app/'Models/EditClip.swift').read_text()
group_ui = (app/'Views/EditorVideoEditing.swift').read_text()
group_timeline = (app/'Views/EditorTimeline.swift').read_text()
group_audio = (app/'Media/CompositionBuilder.swift').read_text()
assert all(x in group_model for x in ('splitCompoundGroup', 'setCompoundRate', 'setCompoundGain', 'motionWindow', 'effectWindow'))
assert all(x in group_ui for x in ('splitCompound(group)', 'beginCompoundAdjustment(group, speed: true)', 'beginCompoundAdjustment(group, speed: false)', 'EditorRateControls', 'EditorLayerValueSlider'))
assert 'return .compound(group, abs(x-a) <= abs(x-b))' in group_timeline
assert all(x in group_timeline for x in ('updateCompoundTimelineTrim', 'finishCompoundTimelineTrim', 'cancelCompoundTimelineTrim', 'pushUndo(draft.undo)'))
assert 'clip.applyingCompoundGain(to: cue)' in group_audio
assert 'CompoundTrimPanel' not in group_ui

# 장시간 자동 얼굴 모자이크: 기존 무작위 탐색이 아니라 순차 디코더, 제한된 감시/복구 경로.
for token in ('FaceMosaicSequentialDecoder','FaceMosaicChunkJob','FaceMosaicCheckpoint',
              'AVAssetReaderTrackOutput','copyNextSampleBuffer','FaceMosaicSampling.isStalled',
              'job.cancel()','kCVPixelFormatType_32BGRA','FaceMosaicSampling.mustDetect',
              'verifiedEmpty','faceCheckpointDirectory','options: [.atomic'):
    assert token in media, token
assert 'return try await automaticFaces' in media
assert 'boxes?.isEmpty == true { return image }' in renderer
assert 'verifiedEmpty == true, b.verifiedEmpty == true' in models
assert 'advancedFaceProgress' in ui and 'p1MosaicResumeHint' in ui
for name in ('testP1FaceMosaicSamplingAndCheckpointValidation','testP1FaceMosaicVerifiedAbsenceAndUnknownRender','testP1FaceMosaicSequentialMediaAndResume'):
    assert name in tests
