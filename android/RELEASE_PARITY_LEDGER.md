# FRAME Apple → Android release parity ledger

기준: main b2bf48d + integrated regression 9983b0e + CANVAS-RUNTIME-12 (2026-12-26). Apple app source unchanged.
This is a gap ledger, not a declaration of visual parity. Source wiring, JVM tests,
emulator tests, and physical-device comparison are separate evidence levels.
Only verified rows may be marked READY; partial functionality is not a pass. EXCLUDED is reserved for explicitly waived scope, not a pass.

| ID | Priority | Scope | Apple reference | Android reference | State | Acceptance / remaining gap |
|---|---|---|---|---|---|---|
| P0-01 | P0 | Build / package | VideoEditApp.xcodeproj | .github/workflows/android-parity.yml | PENDING | Integration 0c2bd5f: Android compile/JVM/AAB and 18 emulator cases passed (run 51943675666); 9983b0e Android build/JVM/AAB passed, runtime failed 1 canvas case (51944641174); CANVAS-RUNTIME-12 + PERFORMANCE-14 main e668fa4 Android build and runtime passed (51949201138); ANDROID-PARITY-15 main 183b665 Android compile/JVM/AAB passed; runtime failed canvas duplicate Apply selector; ANDROID-PARITY-16 1f2398a compile/JVM/AAB passed, canvas/GPU pass, MP4 validation failure; still duration fix d7af0b2 and latest CI pending |
| P0-02 | P0 | Playback, seek, timeline | EditorPlayback.swift / EditorTimeline.swift | MainActivity.kt / TimelineGesture.kt | PENDING | Integration 0c2bd5f: existing main/detail playback, tap/seek, trim and vertical drop tests passed; rotation, long projects and full device matrix remain |
| P0-03 | P0 | Export & preview | VideoExporter.swift / ExportSheet.swift | ProjectComposition.kt / MediaRenderer.kt | PARTIAL | Final MP4 duration/FPS ceiling and disk overflow checks strengthened (EXPORT-VALIDATION-13, CI pending); golden output comparison incl alpha, audio, color, long projects and thermal stress |
| P0-04 | P0 | Data safety | ProjectBackup.swift / EditorHistory.swift | ProjectRepository.kt / Project.kt | PENDING | JSON/history/backup round trip including tracks, fonts, LUT, source restoration, malformed imports |
| P0-05 | P0 | Real-device QA | EditorPerformanceTests.swift | Android instrumentation tests | OPEN | Android phone/tablet min API & recent API, Apple phone/tablet/Mac real devices |
| P1-01 | P1 | Home, project creation, options | HomeView.swift / EditorView.swift | MainActivity.kt / ProjectTemplates.kt | PARTIAL | Screen-by-screen, template coverage and default selection |
| P1-02 | P1 | Track management & overlap | EditorTimeline.swift / EditorTimelineLayout.swift | TimelineTracks.kt / TrackManagementWorkspace.kt | PENDING | Direct drag/drop and reorder added; multi-kind grouping, visible bounds, auto-scroll, undo and actual device checks |
| P1-03 | P1 | Trim | EditorTimeline.swift / EditorPausedFrameRenderer.swift | TimelineClipEditing.kt / TrackManagementWorkspace.kt | PARTIAL | Source boundary frame, not full composited interactive draft |
| P1-04 | P1 | Main video tools & More | EditorVideoEditing.swift / EditorToolOrder.swift | AdvancedEditorTools.kt / EditorToolOrder.kt | PARTIAL | Main/PIP photo duration implemented (ANDROID-PARITY-15, CI pending); multi-select and full Apple contextual ordering/enablement, compound workspace remain |
| P1-05 | P1 | Chroma / cutout | EditorVideoEditing.swift / AdvancedEditorPanels.swift | AdvancedVisualWorkspace.kt / ChromaKeyEffect.kt / PersonCutoutEffect.kt | PARTIAL | Custom color + source eyedropper added; general object matte, alpha/quality and performance not verified |
| P1-06 | P1 | Stabilization | EditorVideoEditing.swift | CameraStabilizer.kt | PARTIAL | Translation-only, 120 s limit; rotation/perspective and scene boundaries |
| P1-07 | P1 | Interpolation | EditorVideoEditing.swift | FrameBlendWorkspace.kt / ReverseVideoRenderer.kt | PARTIAL | Frame blending only, 30 s source, AAC/silent; optical flow not implemented |
| P1-08 | P1 | Compound editing | EditorVideoEditing.swift / EditorAudio.swift | CompoundGroup.kt / CompoundWorkspace.kt | PARTIAL | Isolated member draft now supports trim/reorder/speed/volume/opacity/filter/preview; group effect semantics, compound audio detach and full UI still differ |
| P1-09 | P1 | Multicam | EditorMulticamCreation.swift | MulticamGroup.kt / MulticamWorkspace.kt | PARTIAL | Single-clock 2–4 camera live monitor and cut insertion added for constant-rate sources; decoder limits, live monitor audio selection and real-device sync remain unverified |
| P1-10 | P1 | Proxy & user templates | EditorView.swift / AdvancedEditing.swift | ProjectProxyWorkspace.kt / UserTemplates.kt | PARTIAL | All-source proxy and reusable style; verify A/V, cache, cancellation; exact Apple grade and template defaults |
| P1-11 | P1 | Text / subtitles | EditorText.swift / EditorSubtitleViews.swift / EditorFontBrowser.swift | MainActivity.kt / TextArtworkRenderer.kt / SubtitleTools.kt | PARTIAL | Contextual actions and font import added; background gradient/border, selectable translation scope and language memory added (ANDROID-PARITY-15, CI pending); full font browser, complex script path, translation groups/retranslation remain |
| P1-12 | P1 | Stickers & drawing | EditorStickers.swift / EditorCaptureDrawing.swift | AdvancedEditorTools.kt / MainActivity.kt | PARTIAL | Contextual routes changed; vector sticker edit and drawing-specific tool parity |
| P1-13 | P1 | Audio | EditorAudio.swift / EditorAudioSpeedView.swift | AdvancedEditorTools.kt / ProjectComposition.kt | PARTIAL | Contextual order and independent semitone pitch added; voice-track ducking added (ANDROID-PARITY-15); PIP original audio opt-in mix added (ANDROID-PARITY-16, CI/PCM pending); AI voice isolation, compound audio and full noise reduction remain |
| P1-14 | P1 | PIP | EditorLayerTools.swift / EditorVideoEditing.swift | AdvancedEditorTools.kt / MainActivity.kt | PARTIAL | ANDROID-PARITY-16: source/layout/manage separated; contextual split/duplicate/photo duration/speed/rotate/crop/scale/position/volume/opacity/animation/mask/More, draft preview, PIP audio mix, transparent mask, group layout and split ratio added. Advanced blend/mask/subject tracking, keyframe UI, import multi-select, exact tool order and device/PCM validation remain |
| P1-15 | P1 | Filters, effects, transitions | EditorColor.swift / EditorEffects.swift / EditorTransitions.swift | CubeLutEffect.kt / AdvancedEditorTools.kt | PARTIAL | External SDR 3D .cube imported; ANDROID-PARITY-16 48 transition IDs, shared GPU, boundary timing, search/favorites/recent/apply-all. GPU complementary alpha test passed on 1f2398a; MP4 fixture failed output validation; duration fix pending CI. Apple pixel/source sampling, animated catalog cards, full grade equivalence remain |
| P1-16 | P1 | HDR / fixed FPS | VideoExporter.swift / ExportSheet.swift | ProjectComposition.kt / MediaRenderer.kt | PARTIAL | HLG/PQ preservation selected and verified by metadata policy, matching HDR video sources only; HDR errors localized in seven languages; SDR-to-HDR conversion, full HDR compositing and exact CFR missing |
| P1-17 | P1 | Cloud sync | ProjectSyncView.swift / ProjectSyncCoordinator.swift | Not required on Android | EXCLUDED | User decision 2026-12-26: Android cloud sync is out of scope; local backup/restore and Apple sync remain required |
| P2-01 | P2 | Main controls & contextual UI | EditorPlaybackBar.swift / EditorToolOrder.swift | MainActivity.kt / EditorToolOrder.kt | PARTIAL | Action routes compared; physical screen sizes, accessibility and visual snapshots |
| P2-02 | P2 | All tool surfaces | EditorText.swift / EditorAudio.swift / EditorVideoEditing.swift | AdvancedEditorTools.kt / MainActivity.kt | PARTIAL | Canvas draft graph lifecycle corrected; ratio/cursor/play/pause/EOS/cancel-apply regression passed on e668fa4. Five background modes and per-clip/all scope implemented (ANDROID-PARITY-15 CI pending); other sheet layout, navigation, disabled states and localized visual snapshots remain to be compared |
| P2-03 | P2 | Landscape/tablet | EditorTimelineLayout.swift / EditorView.swift | MainActivity.kt | PENDING | Device matrix in portrait/landscape with identical fixture |
| P2-04 | P2 | Localization | FrameTutorial.swift / EditorToolOrder.swift | res/values* | PENDING | 1304 keys across 7 locales verified on 0c2bd5f; ANDROID-PARITY-16 Apple transition labels/details 7 locales; 560613c hardcoded PIP label static failure corrected; current full localization/long labels/device visual check pending |
| P2-05 | P2 | Tutorial | FrameTutorial.swift | Android tutorial code | PARTIAL | Completion state, every tool route and repeated launch, visual parity |
| P2-06 | P2 | Long task notification/background | EditorPersistence.swift / EditorMediaServices.swift | MediaRenderer.kt / Android workspaces | PARTIAL | Export mediaProcessing foreground service, notifications/cancel and completed-output recovery added; process-kill restart (not resume) and other long operations still need coverage |

## Gate and evidence
Run `python3 android/scripts/verify_release_parity.py` to validate the ledger and
new locale resources. `--require-ready` exits nonzero while required unresolved rows exist; P1-17 alone is explicitly excluded.
A source marker or passing build alone does not prove a row READY. Record device,
OS, fixture, exact commit and actual test/output evidence before changing a state.

Physical verification: use one identical mixed portrait/landscape source project,
including 2-minute and 30-minute media, silent/audio clips, text/sticker/drawing/PIP,
multiple tracks and keyframes. Capture matching screens per route, record actions,
reopen/back up/restore, then compare decoded output frames, audio levels, duration,
dimensions, color metadata and timestamps. Repeat in seven languages on phone and tablet.
