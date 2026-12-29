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
import Combine

struct EditorView: View {
    @EnvironmentObject var library: ProjectLibrary
    @Environment(\.locale) var editorLocale
    @Environment(\.dismiss) var dismiss
    // EditProject는 ID만 비교하므로 직접 @State에 넣으면 내용 변경이 무시될 수 있습니다.
    // 편집 상태마다 새로운 revision을 부여해 SwiftUI가 즉시 화면을 갱신하도록 합니다.
    @State var editorProject: EditorProjectState
    @State var tutorialPractice: TutorialPracticeProgress?
    @State private var initialKeyframeOverlayID: UUID?
    @State private var initialKeyframeMain: Bool
    @State private var initialAudioKeyframeID: UUID?
    @State private var initialCatalogRoute: EditorCatalogRuntimeRoute?
    let catalogRuntimeAppearance: ((Bool, @escaping () -> Void) -> Void)?
    @State private var initialColorEditor: Bool
    let colorRuntimeAppearance: ((EditorPanelTab, Bool, ColorRuntimeControls) -> Void)?
    let audioKeyframeRuntimeAppearance: (() -> Void)?
    private let motionRuntimeAppearance: (() -> Void)?
    let motionRuntimeTabAppearance: ((EditorPanelTab, Binding<EditorPanelTab>) -> Void)?
    @State var tutorialTipRequest: TutorialTipRequest?
    @State var tutorialGuideCollapsed = false
    @AppStorage(TutorialPreferences.highlights) var tutorialHighlightEnabled = true
    @State var browseMemory = EditorBrowseMemory()
    @State var expandedCatalogPages: Set<String> = []
    @State var catalogPanelFractions: [String: Double] = [:]
    @State var timelineReadCache = TimelineReadCache()
    @State var interactionMetrics = EditorInteractionMetrics()
    @State var playbackPreviewClock = EditorPlaybackPreviewClock()
    var editorDuration: Double { editorProject.mainClipIndex.duration }

    var project: EditProject {
        get { editorProject.project }
        nonmutating set { editorProject = EditorProjectState(project: newValue, previous: editorProject) }
    }

    init(project: EditProject, initialCursor: Double? = nil, initialTimelineZoom: EditorTimelineZoomPreference? = nil, tutorialLesson: TutorialLesson? = nil,
         initialKeyframeOverlayID: UUID? = nil, motionRuntimeAppearance: (() -> Void)? = nil,
         initialKeyframeMain: Bool = false, motionRuntimeTabAppearance: ((EditorPanelTab, Binding<EditorPanelTab>) -> Void)? = nil,
         initialAudioKeyframeID: UUID? = nil, audioKeyframeRuntimeAppearance: (() -> Void)? = nil,
         initialColorEditor: Bool = false, colorRuntimeAppearance: ((EditorPanelTab, Bool, ColorRuntimeControls) -> Void)? = nil,
         initialCatalogRoute: EditorCatalogRuntimeRoute? = nil, catalogRuntimeAppearance: ((Bool, @escaping () -> Void) -> Void)? = nil) {
        _initialKeyframeOverlayID = State(initialValue: initialKeyframeOverlayID)
        _initialKeyframeMain = State(initialValue: initialKeyframeMain)
        _initialAudioKeyframeID = State(initialValue: initialAudioKeyframeID)
        _initialColorEditor = State(initialValue: initialColorEditor)
        _initialCatalogRoute = State(initialValue: initialCatalogRoute)
        self.catalogRuntimeAppearance = catalogRuntimeAppearance
        self.colorRuntimeAppearance = colorRuntimeAppearance
        self.audioKeyframeRuntimeAppearance = audioKeyframeRuntimeAppearance
        self.motionRuntimeAppearance = motionRuntimeAppearance
        self.motionRuntimeTabAppearance = motionRuntimeTabAppearance
        _tutorialPractice = State(initialValue: tutorialLesson.map { TutorialPracticeProgress(lesson: $0) })
        let state = EditorProjectState(project: project)
        _editorProject = State(initialValue: state)
        if let preference = initialTimelineZoom?.validated {
            _timelineZoom = State(initialValue: CGFloat(preference.zoom))
            _lastScale = State(initialValue: CGFloat(preference.zoom))
            _timelineFitActive = State(initialValue: preference.fitActive)
        }
        if let initialCursor {
            let cursor = ProjectLibrary.boundedEditorCursor(initialCursor, duration: project.duration)
            _playhead = State(initialValue: cursor)
            _editorCursorRestored = State(initialValue: true)
            _selectedClipID = State(initialValue: state.mainClipIndex.clip(at: cursor)?.id ?? project.clips.last?.id)
        }
    }

    #if targetEnvironment(macCatalyst)
    @AppStorage(MacWorkspaceLayoutPreference.key) var macWorkspaceLayout = MacWorkspaceLayoutPreference.defaultValue
    @AppStorage("editor.mac.sidebarFraction") var macSidebarFraction = 0.17
    @AppStorage("editor.mac.inspectorFraction") var macInspectorFraction = 0.27
    @AppStorage("editor.mac.timelineFraction") var macTimelineFraction = 0.38
    @State var macClipboard: MacEditorClipboard?
    @State var macReversePlayback = false
    @State var macWheelZoomStart: CGFloat?
    @State var macWheelScrubActive = false
    @State var showMacShortcutGuide = false
    #endif
    @State var player = AVPlayer()
    @State var showPhotoDuration = false
    @State var pendingMainClipDeletion: EditClip?
    @State var confirmedMainClipDeletion: (clip: EditClip, original: Bool)?
    @AppStorage(MainClipDeletionPreference.key) var deletePhotoOriginalByDefault = false
    @State var photoDurationClipID: UUID?
    @State var photoDurationDraft = ""
    @State var textSoftwareKeyboardVisible = false
    @State var textInputPortraitFraction: Double?

    var textUsesSoftwareKeyboardLayout: Bool {
        EditorPlatformUI.usesSoftwareKeyboardLayout(focused: textFocused, keyboardVisible: textSoftwareKeyboardVisible)
    }

    @State var wantsPlayback = false
    @State var isSeeking = false
    @State var seekGeneration = UUID()
    @State var pendingPreviewSeek: Double?
    @State var previewSeekInFlight: Double?
    @State var playAfterPreviewSeek = false
    @State var selectedTrack: TrackKind?
    @State var trackDrag: TrackDrag?
    @GestureState var trackClipGestureActive = false
    @GestureState var timelineZoomGestureActive = false
    @State private var thumbnailResourceLimited = TimelineThumbnailPolicy.deviceLimited
    @State private var thumbnailMemoryConstrained = false
    var allowsPhotoDetailPreview: Bool { !thumbnailMemoryConstrained && !thumbnailResourceLimited && scenePhase == .active && !showExport }
    @State private var thumbnailMemoryWarning: UUID?
    @State var trackRowDrag: TrackRowDrag?
    @State var trackRowGestureID: TrackKind?
    @State var timelineHeaderFrames: [TrackKind: CGRect] = [:]
    @State var timelineTextClipFrames: [TrackKind: CGRect] = [:]
    @State var timelineHeldClip: TimelineHeldClip?
    @State var timelinePanTrim: TimelinePanTrim?
    @State var timelineTrimScroll: TimelineTrimScrollSession?
    @State var timelineTextDropTarget: TimelineTextDropTarget?
    var trackRowGestureActive: Bool { trackRowGestureID != nil }
    @State var timelineDensity: TimelineAudioLaneHeight = .standard
    @AppStorage(TimelineWaveformDisplay.preferenceKey) var waveformDisplayEnabled = TimelineWaveformDisplay.defaultEnabled
    @State var timelineHeaderExpandedPreference: Bool? = nil
    @State var timelineHeaderActualWidth: CGFloat = 94
    @State var timelineCollapsedGroups: Set<TimelineLaneGroup> = []
    @State var timelineKnownLaneIDs: Set<TrackKind>?
    @State var timelineScrubDirectionRejected = false
    @State var showTimelineManager = false
    @State var trackManagerFilter: TimelineLaneGroup?
    @State var trackManagerCollapsed: Set<TimelineLaneGroup> = []
    @State var timelineRenameID: String?
    @State var timelineRenameDraft = ""
    @State var timelineViewportFrame: CGRect = .zero
    @GestureState var mainMoveGestureActive = false
    @State var timelineEdgeDirection: Double = 0
    @State var timelineEdgeOffset: Double = 0
    @State var timelineMoveTranslation: Double = 0
    var trackLaneHeight: CGFloat {
        switch timelineDensity {
        case .compact: return 30
        case .standard: return 38
        case .expanded: return 62
        }
    }
    let trackLaneSpacing: CGFloat = 4
    @State var audioLaneHeights: [TrackKind: TimelineAudioLaneHeight] = [:]
    @State var pipSelection: UUID?
    @State var pipSizes: [UUID: CGSize] = [:]
    @State var audioDurations: [String: Double] = [:]
    @State var audioSourceEnds: [String: Double] = [:]
    @State var audioSourceStarts: [String: Double] = [:]
    @State var audioFilesWithoutSound: Set<String> = []
    @State var inspectorOpen = true
    @State var contextualMoreTrack: TrackKind?
    @State var contextualOption: ContextualLayerOption?
    @State var trackingBoxSize = 0.2
    @State var showLayerManagementPanel = false
    @State var hslBand = 0
    @State var curveChannel = "red"
    @State var trackingOverlay = false
    @State var subjectTrackingTask: Task<Void, Never>?
    @State var subjectBackgroundWork: FrameContinuedWork?
    @State var subjectTrackingProgress = 0.0
    @State var subjectTrackingError: String?
    @State var subjectTrackingReview: SubjectTrackingReview?
    @State var processingPitch = false
    @State var audioProcessingTask: Task<Void, Never>?
    @State var audioProcessingBackgroundWork: FrameContinuedWork?
    @State var generatingSpeech = false
    @State var speechGenerationItem: CanvasOverlay?
    @State var generatingCaptions = false
    @State var captionProgress: Double? = nil
    @State var captionStage: CaptionRecognitionStage = .preparingLanguage
    @State var captionError: String?
    @State var captionRecognitionTask: Task<Void, Never>?
    @State var captionBackgroundWork: FrameContinuedWork?
    @AppStorage(EditorRecentUsage.key) var recentUsageData = Data()
    @AppStorage("editor.captionUseMixedAudio") var captionUseMixedAudio = false
    @AppStorage("editor.captionShortSegments") var captionShortSegments = false
    @State var fontImportRequest: FontImportRequest?
    @State var pendingFontImportError: String?
    @State var fontImportError: String?
    @State var importedTextFonts: [TextFontChoice] = []
    @State var showTextFontBrowser = false
    @State var textColorTarget: EditorPanelTab = .textColor
    @State var showTextHexEditor = false
    @State var textHexDraft = ""
    @State var showLUTImporter = false
    @State var showSubtitleImporter = false
    @State var showSubtitleExporter = false
    @State var showCaptionLanguagePicker = false
    @State var captionLanguageTranslateAfter = false
    @State var pendingCaptionLocale: String?
    @State var pendingCaptionRange: Range<Double>?
    @State var captionReview: CaptionGenerationReview?
    @State var captionReviewBase: EditorProjectState?
    @State var captionPendingTranslationIDs: Set<UUID> = []
    @State var showSubtitleTranslation = false
    @State var subtitleTranslationSelection: Set<UUID> = []
    @State var showSubtitleGroups = false
    @State var initialSubtitleGroupID: UUID?
    @State var subtitleReplacementGroup: SubtitleTranslationGroup?
    @State var pendingSubtitleRetranslationGroup: SubtitleTranslationGroup?
    @State var pendingSubtitleGroupExport = false
    @State var subtitleDocument = SubtitleDocument(text: "")
    @Environment(\.scenePhase) var scenePhase
    @State var playhead: Double = 0
    @State var editorCursorRestored = false
    @State var lastCursorCheckpoint: Date = .distantPast
    @State var motionDraft: VisualMotionDraft?
    @State var motionDraftHistory = DraftEditHistory<VisualMotionDraft>()
    @State var motionBuiltDraft: VisualMotionDraft?
    @State var motionWarmTask: Task<CompositionResult, Error>?
    @State var motionWarmDraft: VisualMotionDraft?
    @State var motionWarmProject: EditorProjectState?
    @State var motionWarmStarted = false
    @State var motionSelectedTime: Double?
    @State var motionCopiedValue: VisualMotionValue?
    @State var motionAnchorVisible = false
    @State var compoundStaticChannel: VisualMotionChannel?
    @State var motionChannel: VisualMotionChannel?
    @State var motionMultiSelect = false
    @State var motionChangedOnly = false
    @State var motionLaneZoom = 1.0
    @State var motionAutoKeyEnabled = true
    @State var motionKeySelection: Set<MotionKeyReference> = []
    @State var motionClipboard: MotionKeyClipboard?
    @State var motionBezier = [0.25, 0.1, 0.75, 0.9]
    @State var motionEditingBezier = false
    @State var motionGraphSpeed = false
    @State var motionGraphExpanded = false
    @State var motionTimeScale = 1.0
    @State var motionLoopSelection = false
    @State var motionPathVisible = false
    @State var motionManageMessage: String?
    @State var motionPresetName = ""
    @AppStorage("frame.motion.userPresets.v1") var motionPresetData = Data()

    @State var motionTab: EditorPanelTab = .properties
    @State var motionResetConfirm = false
    @State var motionResumeRefresh = false
    @AppStorage("motionPortraitPanelFraction") var motionPortraitPanelFraction = 0.68
    @AppStorage("motionLandscapePanelFraction") var motionLandscapePanelFraction = 0.55
    @AppStorage("advancedVisualPortraitPanelFraction") var advancedVisualPortraitPanelFraction = 0.65
    @AppStorage("advancedVisualLandscapePanelFraction") var advancedVisualLandscapePanelFraction = 0.55
    @AppStorage("audioDetailPortraitPanelFraction") var audioDetailPortraitPanelFraction = 0.57
    @AppStorage("audioDetailLandscapePanelFraction") var audioDetailLandscapePanelFraction = 0.55
    @AppStorage("layerDetailPortraitPanelFraction") var layerDetailPortraitPanelFraction = 0.65
    @AppStorage("layerDetailLandscapePanelFraction") var layerDetailLandscapePanelFraction = 0.55
    @AppStorage("mainDetailPortraitPanelFraction") var mainDetailPortraitPanelFraction = 0.65
    @AppStorage("mainDetailLandscapePanelFraction") var mainDetailLandscapePanelFraction = 0.55
    @State var motionPresetConfirm = false
    @State var motionPendingPreset: VisualMotionPreset?
    @State var motionRecentApplications: [MotionRecentApplication] = []
    @State var panZoomSettings: PanZoomSettings?
    @State var panZoomCategory: PanZoomCategory = .basic
    @State var panZoomReturnPosition: (time: Double, offset: Double)?
    @State var panZoomEndSelected = false
    @State var motionDragOrigin: CGPoint?
    @State var motionPinchBase: Double?
    @State var motionSnap = CanvasCenterSnap.Axes()
    @State var motionPlayAfterBuild = false
    @State var motionFastTask: Task<Void,Never>?
    @State var motionFastRevision = UUID()
    @State var motionFastGeneration = UUID()
    @State var transitionDraft: TransitionEditDraft?
    @State var transitionTab: EditorPanelTab = .transition
    @State var transitionBrowseBoundary: String?
    @FocusState var transitionSearchFocused: Bool
    @State var transitionReturnPosition: (time: Double, offset: Double)?
    @State var transitionRefreshTask: Task<Void, Never>?
    @State var transitionPlaybackRange: ClosedRange<Double>?
    @State var fadeAuditionRange: ClosedRange<Double>?
    @State var audioSoloPreviewCueID: UUID?
    @AppStorage("transitionFavorites") var transitionFavoriteIDs = ""
    @AppStorage("transitionSampleAutoplay") var transitionSampleAutoplay = true
    @AppStorage("transitionPortraitFraction") var transitionPortraitFraction = 0.65
    @AppStorage("transitionLandscapeFraction") var transitionLandscapeFraction = 0.65
    @AppStorage("editor.sharedDetailPortraitFraction") var sharedDetailPortraitFraction = 0.65
    @AppStorage("editor.sharedDetailLandscapeFraction") var sharedDetailLandscapeFraction = 0.55
    @AppStorage("textPortraitPanelFraction") var textPortraitPanelFraction = 0.65
    @AppStorage("textLandscapePanelFraction") var textLandscapePanelFraction = 0.43
    @State var mosaicTargetClip: EditClip?
    @State var subjectTargetReframe = false
    @State var subjectTargetKeyframe = false
    @State var reframeKeyListClip: EditClip?
    @State var mosaicWorkspace: MosaicWorkspaceDraft?
    @State var multicamPreviewClip: EditClip?
    @State var multicamCreation: MulticamCreationDraft?
    @State var stabilizationSettingsClip: EditClip?
    @State var p1Options: P1EditorOption?
    @State var p1PendingAction: (() -> Void)?
    @State var confirmStyledUngroup = false
    @State var compoundSelecting = false
    @State var confirmCompoundAudioDetach = false
    @State var compoundAudioReconnect: AudioCue?
    @State var compoundSelection: Set<UUID> = []
    @State var compoundInternalGroup: UUID?
    @State var compoundReturnViewport: CompoundReturnViewport?
    @State var selectedClipID: UUID?
    @State var previewTask: Task<Void, Never>?
    @State var previewLoading = false
    @State var previewError: String?
    @State var previewStillImage: UIImage?
    @State var previewStillTime: Double?
    @State var previewStillTask: Task<Void, Never>?
    @State var previewStillItem: AVPlayerItem?
    @State var previewStillRequestedTime: Double?
    @State var previewStillGeneration = UUID()
    @State var previewStillSuccessfulGeneration: UUID?
    @State var previewStillError: String?
    @State var history: [EditorSnapshot] = []
    @State var redoHistory: [EditorSnapshot] = []
    @State var editorSnackbar: EditorSnackbarNotice?
    @State var showExport = false
    @State var previewCanvas: CGSize = .zero
    @State var editingPreviewSize: CGSize = .zero
    @AppStorage("showCanvasBoundary") var showCanvasBoundary = false
    @AppStorage("showCanvasSafeArea") var showCanvasSafeArea = false
    @State var overlaySelection: UUID?
    @State var editingOverlay: UUID?
    @State var overlayCenterSnap = CanvasCenterSnap.Axes()
    @State var previewObjectDraft: PreviewObjectDraft?
    @GestureState var previewObjectMoveActive = false
    @GestureState var previewObjectTransformActive = false
    @AppStorage("editor.preview.aspectLocked") var previewAspectLocked = true
    @AppStorage("editor.clip.tapOpensTools") var clipTapOpensTools = false
    @AppStorage(CursorClipSelectionPreference.key) var cursorClipAutoSelection = CursorClipSelectionPreference.defaultEnabled
    @State var cursorAutoSelectedClipID: UUID?
    @AppStorage("editor.tools.rememberScroll") var rememberToolScroll = true
    @AppStorage(EditorToolOrder.preferenceKey) var toolOrderData = Data()
    @State var toolOrder = EditorToolOrder(data: UserDefaults.standard.data(forKey: EditorToolOrder.preferenceKey) ?? Data())
    @State var showEditorPreferences = false
    @State var addingVideoLayer = false
    @State var pendingVideoLayout: VideoLayoutPreset = .free
    @State var pendingVideoLayoutRatio: Double = 0.5
    @State var panZoomPrecisionExpanded = false
    @State var videoLayoutInsertionTime: Double?
    @State var mainInsertionBeforeID: UUID?
    @State var titleDraft = ""
    @StateObject var textDictation = TextDictationController()
    @AppStorage("editor.dictation.language") var textDictationLanguage = ""
    @State var showTextDictationLanguagePicker = false
    @State var showTitleEditor = false
    @State var projectNameDraft = ""
    @State var showProjectNameEditor = false
    @State var canvasMode = false
    @State var canvasTab: EditorPanelTab = .ratio
    @State var canvasDraft: CanvasEditDraft?
    @State var canvasScopeSheet = false
    @State var canvasBackgroundTab: EditorPanelTab = .solid
    @State var canvasSolidHex = "000000"
    @State var canvasGradientA = "FF7A5C"
    @State var canvasGradientB = "8542AD"
    @State var canvasGradientAngle = 45.0
    @State var canvasSessionID = UUID()
    @State var canvasDraftFiles: Set<String> = []
    @State var canvasImporting = false
    @State var canvasSourceSize: CGSize = .zero
    @State var canvasOriginalAspect = 1.0
    @State var canvasReturnPosition: (time: Double, offset: Double)?
    @GestureState var canvasPanActive = false
    @GestureState var canvasPinchActive = false
    @State var canvasDragOrigin: CGPoint?
    @State var canvasSnap = CanvasCenterSnap.Axes()
    @State var canvasRevision = UUID()
    @State var canvasTaskToken = UUID()
    @State var canvasPreviewRatio: String?
    @State var canvasPlayAfterBuild = false
    @State var canvasBuiltRevision: UUID?
    @State var canvasRenderedRevision: UUID?
    @State var canvasSettleTask: Task<Void, Never>?
    @AppStorage("canvasPortraitPanelFraction") var canvasPortraitPanelFraction = 0.65
    @AppStorage("canvasLandscapePanelFraction") var canvasLandscapePanelFraction = 0.65
    @State var colorDraft: ColorEditDraft?
    @State var colorTab: EditorPanelTab = .filters
    @FocusState var colorSearchFocused: Bool
    @State var colorCompare = false
    @State var colorComparePrevious = false
    @State var colorCompareFull = false
    @State var colorCompareFraction = 0.5
    @State var colorReferenceImage: UIImage?
    @State var colorReferenceTime: Double?
    @State var colorReferenceTask: Task<Void, Never>?
    @State var colorReferenceToken = UUID()
    @State var colorReferenceKey: String?
    @State var colorSource: ColorThumbnailSource?
    @State var colorSourceTask: Task<Void, Never>?
    @State var colorSourceLoading = false
    @State var colorSourceError = false
    @AppStorage("colorRecentIDs") var colorRecentIDs = ""
    @State var colorAdvancedTab = false
    @State var colorChangedOnly = false
    @State var colorActiveControl: String?
    @State var trackManagerMainExpanded = true
    @State var colorScopeSheet = false
    @State var colorRenamingPreset: SavedColorPreset?
    @State var colorRenamePrompt = false
    @State var colorCopyNotice: String?
    @State var colorRevision = UUID()
    @State var colorTaskToken = UUID()
    @State var colorReturnPosition: (time: Double, offset: Double)?
    @State var colorRefreshTask: Task<Void, Never>?
    @State var colorDraftLUTFiles: Set<String> = []
    @State var colorSavedPresets: [SavedColorPreset] = []
    @State var colorSavePrompt = false
    @State var colorPresetName = ""
    @State var colorError: String?
    @AppStorage("colorFavoriteIDs") var colorFavoriteIDs = ""
    @State var effectDraft: VideoEffectDraft?
    @State var effectSelectedID: UUID?
    @State var effectBrowseID: UUID?
    @FocusState var effectSearchFocused: Bool
    @State var effectAppliedTab = false
    @State var timedColorCatalog = false
    @State var effectEditError: String?
    @State var effectReturnPosition: (time: Double, offset: Double)?
    @State var effectRefreshTask: Task<Void, Never>?
    @AppStorage("fxSampleAutoplay") var fxSampleAutoplay = true
    @AppStorage("fxPortraitPanelFraction") var fxPortraitPanelFraction = 0.65
    @AppStorage("fxLandscapePanelFraction") var fxLandscapePanelFraction = 0.65
    @State var customRatioVisible = false
    @State var customRatioWidth = "9"
    @State var customRatioHeight = "16"
    @State var canvasPinchBase: Double?
    @State var canvasRefreshTask: Task<Void, Never>?
    @State var showBackgroundPicker = false
    @State var backgroundItem: PhotosPickerItem?
    @State var overlayAnimationScrubbing = false
    @State var overlayMotionFromSticker: Bool? = nil
    @State var stickerMode = false
    @State var stickerModeOriginal: [CanvasOverlay] = []
    @State var stickerModeHistory: [EditorSnapshot] = []
    @State var stickerModeRedo: [EditorSnapshot] = []
    @State var stickerPreviousSelection: (tool: EditorPrimaryTool, overlay: UUID?, track: TrackKind?, pip: UUID?)?
    @State var stickerDraftFiles: Set<String> = []
    @State var stickerTab: EditorPanelTab = .collection
    @FocusState var stickerSearchFocused: Bool
    @State var stickerColorTarget: EditorPanelTab = .fill
    @State var stickerHexDraft = ""
    @State var showStickerHexEditor = false
    @State var showStickerImporter = false
    @State var pendingStickerImportError: String?
    @State var stickerImportError: String?
    @AppStorage("stickerRecentIDs") var stickerRecent = ""
    @AppStorage("stickerFavoriteIDs") var stickerFavorites = ""
    @AppStorage("stickerPortraitPanelFraction") var stickerPortraitPanelFraction = 0.65
    @AppStorage("stickerLandscapePanelFraction") var stickerLandscapePanelFraction = 0.55
    @State var textMode = false
    @State var textPreviousSelection: (tool: EditorPrimaryTool, overlay: UUID?, track: TrackKind?, pip: UUID?)?
    @State var textModeOriginal: [CanvasOverlay] = []
    @State var textModeHistory: [EditorSnapshot] = []
    @State var textModeRedo: [EditorSnapshot] = []
    @State var textTab: EditorPanelTab = .input
    @State var textPaddingDetailed = false
    @AppStorage("frame.text.userPresets.v1") var textPresetData = Data()
    @State var textPresetName = ""
    @State var showTextPresetName = false
    @State var showTextBatchSheet = false
    @State var textBatchSelection: Set<UUID> = []
    @State var animationTab: EditorPanelTab = .entrance
    @State var textAnimationPreviewTime: Double = 0
    @State var textAnimationPreviewRevision = UUID()
    @FocusState var textFocused: Bool
    @State var recorder: AVAudioRecorder?
    @State var recordingStart = 0.0
    @State var preparingRecording = false
    @State var recordingNeedsPreviewRefresh = false
    @State var editorViewVisible = false
    @State var audioMode = false
    @State var audioTab: AudioEditorTab = .home
    @StateObject var audioSpeechDictation = TextDictationController()
    @StateObject var audioSpeechAudition = SpeechVoiceAudition()
    @State var audioTimelineTool: AudioEditTool?
    @State var audioSpeedDraft: AudioSpeedDraft?
    @State var audioKeyframeDraft: AudioCue?
    @State var audioKeyframeHistory = DraftEditHistory<AudioCue>()
    @State var audioKeyframeAutoAdd = true
    @State var audioKeyframeCopiedValue: Double?
    @State var audioVolumeApplyAll = false
    @State var audioEditMessage: String?
    @State var audioReconnectRequest: OriginalAudioReconnectRequest?
    @State var showAudioReconnectConfirmation = false
    @State var audioLinkError: String?
    @State var audioRevealTrackID: UUID?
    @State var audioFadeDraft: (id: UUID, incoming: Double, outgoing: Double)?
    var audioBrowsePage: String {
        audioTab == .favorites ? audioTab.displayKey + ":" + browseMemory.audioFavoritesScope : audioTab.displayKey
    }
    func audioSearchBinding(for page: String) -> Binding<String> {
        Binding(get: { browseMemory.audioFilter(for: page).query }, set: { query in
            var filter = browseMemory.audioFilter(for: page)
            filter.query = query; browseMemory.audio[page] = filter
        })
    }
    var audioSearch: String {
        get { browseMemory.audioFilter(for: audioBrowsePage).query }
        nonmutating set {
            var filter = browseMemory.audioFilter(for: audioBrowsePage)
            filter.query = newValue; browseMemory.audio[audioBrowsePage] = filter
        }
    }
    var audioCategory: String {
        get { browseMemory.audioFilter(for: audioBrowsePage).category }
        nonmutating set {
            var filter = browseMemory.audioFilter(for: audioBrowsePage)
            filter.category = newValue; browseMemory.audio[audioBrowsePage] = filter
        }
    }
    @FocusState var audioSearchFocused: Bool
    @AppStorage("audioFavoriteIDs") var audioFavorites = ""
    @AppStorage("audioRecentIDs") var audioRecent = ""
    @State var audioPreview: AVAudioPlayer?
    @State var auditionEntry: AudioCatalogEntry?
    @State var auditionURL: URL?
    @State var audioPreviewTime: Double = 0
    @State var auditionScrubbing = false
    @State var auditionResumeOnScrubEnd = false
    @State var audioPreviewDuration: Double = 0
    @State var audioPreviewPlaying = false
    @State var audioAssetLoading: String?
    @State var recordingElapsed: Double = 0
    @State var recordingLevel: Double = 0
    @State var audioImportKind = "music"
    @State var showMusicPicker = false
    @State var audioExtracting = false
    @AppStorage("audioPortraitPanelFraction") var audioPortraitPanelFraction = 0.65
    @AppStorage("audioLandscapePanelFraction") var audioLandscapePanelFraction = 0.55
    @State var showAddPicker = false
    @State var showMacAddSource = false
    @State var showMacAddImporter = false
    @State var addItems: [PhotosPickerItem] = []
    @State var importing = false
    @State var importError: String?
    @State var showFullPreview = false
    @State var exportError: String?
    @State var activeTool: EditorPrimaryTool = .trim
    @State var frameArtworkRequest: FrameArtworkRequest?
    @State var showClipMotionMenu = false
    @State var showTimedColorTransition = false
    @State var layerOrderRequest: LayerOrderRequest?
    @State var mainClipTool: MainClipTool?
    @State var mainClipSpeedDraft: MainClipSpeedDraft?
    @State var compoundAdjustment: CompoundAdjustmentDraft?
    @State var compoundTrimDraft: CompoundTimelineTrimDraft?
    @State var mainClipRotationDraft: ClipRotationDraft?
    // 영상 편집 메뉴에서 연 하위 편집기의 복귀 대상입니다.
    @State var globalToolReturn: EditorToolReturnRoute?
    @State var advancedTimeReturnMenu: MainClipTool = .more
    @State var advancedVisualReturnMenu: MainClipTool = .more
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @State var cropEditingClip: EditClip?
    @State var cropEditingLayer: VideoLayer?
    @State var cropEditingTime: Double = 0
    @State var advancedVisualDraft: AdvancedVisualDraft?
    @State var advancedVisualTab: AdvancedVisualTab = .mask
    @State var advancedVisualReturn: (time: Double, offset: Double)?
    @State var advancedVisualRefresh: Task<Void, Never>?
    @State var advancedVisualPlayAfterBuild = false
    @State var advancedVisualBuiltDraft: AdvancedVisualDraft?
    @State var advancedTimeRequest: AdvancedTimeRequest?
    @State var smartEditRequest: SmartClipEditRequest?
    @State var pendingSmartEditOptions: (SmartClipEditRequest, SmartClipAnalysisOptions)?
    @State var smartEditPlan: SmartClipEditPlan?
    @State var smartEditBase: EditorProjectState?
    @State var showEditingTemplates = false
    @State var advancedProcessing: String?
    @State var advancedProgress: Double?
    @State var advancedFaceProgress: FaceMosaicAnalysisProgress?
    @State var advancedTask: Task<Void, Never>?
    @State var advancedBackgroundWork: FrameContinuedWork?
    @AppStorage("editor.previewProxiesEnabled") var previewProxiesEnabled = false
    @State var advancedError: String?
    @State var playerTimeObserver: Any?
    @State var clipDragID: UUID?
    @State var mainReorderPlan: TimelineMainReorderPlan?
    // FRAME TL-003 live trim v2
    @GestureState var mainTrimGestureActive = false
    @State var trimActiveLeading: Bool?
    @State var pipTrimID: UUID?
    @State var trimPausedBoundary: (logical: Double, lower: Double)?
    @State var trimLimitReached = false
    @State var trimBoundarySnap = TimelineKeyframeSnap()
    @State var trimSnapCursor: Double = 0
    @State var trimDragClipID: UUID?
    @State var trimDragStart: Double = 0
    @State var trimDragEnd: Double = 0
    @State var trimUndoSnapshot: EditorSnapshot?
    @State var trimPreviewImage: UIImage?
    @State var trimPreviewGenerator: AVAssetImageGenerator?
    @State var trimCompositionGenerator: AVAssetImageGenerator?
    @State var trimPreviewTask: Task<Void, Never>?
    @State var trimPreviewRequestedTime: Double?
    @State var trimOverlayTime: Double?
    @State var trimDragSecondsPerPoint: Double = 0
    @State var timelineViewportOffset: Double = 0
    @State var timelineOverviewPinned = true
    @State var timelineScrubInitialCenter: Double?
    @State var trimInitialViewportOffset: Double = 0
    @State var trimInitialPlayhead: Double = 0
    @State var trimInitialCenterTime: Double = 0
    var timelineCenterTime: Double {
        timelineScopeStart + TimelineZoomLayout.center(playhead: playhead - timelineScopeStart, offset: timelineViewportOffset,
            duration: timelineScopeDuration, width: timelineViewportFrame.width, zoom: timelineZoom,
            overviewPinned: timelineOverviewPinned)
    }
    @State var lastScale: CGFloat = 1
    @State var timelineZoom: CGFloat = 1
    @State var timelineZoomDirty = false
    @State var timelineFitActive = false
    @AppStorage("editor.workspace.previewFraction") var workspacePreviewFraction = 0.40
    @AppStorage("editor.workspace.workFraction") var workspaceWorkFraction = 0.28
    @AppStorage("editor.workspace.landscapeWorkFraction") var workspaceLandscapeWorkFraction = 0.25
    @AppStorage("editor.workspace.landscapePreviewWidthFraction") var workspaceLandscapePreviewWidthFraction = 0.44
    @GestureState var workspaceSideTranslation: CGFloat = 0
    @GestureState var workspaceUpperTranslation: CGFloat = 0
    @GestureState var workspaceLowerTranslation: CGFloat = 0
    @AppStorage(TimelineKeyframeSnap.preferenceKey) var keyframeSnapEnabled = TimelineKeyframeSnap.defaultEnabled
    @AppStorage(TimelineKeyframeSnapStrength.preferenceKey) var keyframeSnapStrength = TimelineKeyframeSnapStrength.defaultValue
    @State var timelineKeyframeSnap = TimelineKeyframeSnap()
    @State var timelineSnapModifierHeld = false
    var timelineSnapIsEnabled: Bool { keyframeSnapEnabled && !timelineSnapModifierHeld }
    @State var timelineLayerSnap = TimelineKeyframeSnap()
    @State var scrubStart: Double?
    @State var timelineScrubPPS: CGFloat?
    @GestureState var timelineScrubActive = false
    @State var scrubFrameState = TimelineScrubFrameState()
    @State var scrubNeedsResumeSeek = false

    // some View만 분리하면 실제 ModifiedContent 제네릭 타입은 계속 중첩됩니다.
    // 화면/생명주기/프레젠테이션 경계에서 실제 타입을 지워 Swift 런타임의
    // 타입 메타데이터 깊이를 제한합니다. 각 단계는 이미 만들어진 AnyView만 받아
    // 중첩 getter 호출로 편집기 전체의 스택 프레임이 동시에 유지되지 않게 합니다.
    private var editorMetadataRequestID: String? {
        guard !showExport, scenePhase != .background else { return nil }
        return mediaMetadataKey
    }

    private var timelineThumbnailWorkBusy: Bool {
        wantsPlayback || isSeeking || previewLoading || importing || timelineScrubActive || scrubStart != nil ||
        timelineZoomGestureActive || trackClipGestureActive || mainMoveGestureActive || timelineHeldClip != nil ||
        timelinePanTrim != nil || trimDragClipID != nil || trackDrag != nil || trackRowDrag != nil || thumbnailMemoryWarning != nil
    }

    @inline(never)
    private func editorPlayerLifecycleContent(_ content: AnyView) -> AnyView {
        AnyView(content
            .environment(\.timelineMediaSuspended, showExport || scenePhase == .background)
            .environment(\.timelineMediaPlaybackActive, wantsPlayback)
            .environment(\.timelineThumbnailBusy, timelineThumbnailWorkBusy)
            .environment(\.timelineThumbnailResourceLimited, thumbnailResourceLimited || thumbnailMemoryConstrained)
            .onPreferenceChange(EditingPreviewSizeKey.self) { size in
                if motionDraft == nil && !canvasMode && effectDraft == nil && colorDraft == nil && size.width > 0 && size.height > 0 {
                    editingPreviewSize = size
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
                handleEditorPlaybackEnd(notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { notification in
                handleEditorPlaybackFailure(notification)
            }
            .background {
                EditorTrackMetadataHost(requestID: editorMetadataRequestID) {
                    guard !showExport, scenePhase != .background, !Task.isCancelled else { return }
                    await loadTrackMetadata()
                }
            }
            .onChange(of: waveformDisplayEnabled, initial: true) { _, enabled in
                if !enabled { TimelineWaveformCache.cancelDisplayWork() }
            }
            .onChange(of: playhead) { _, _ in checkpointEditorCursor() }
            .onChange(of: wantsPlayback) { _, playing in
                interactionMetrics.observePlaybackState(playing: playing, at: ProcessInfo.processInfo.systemUptime)
                if playing && !isTutorialPractice { tutorialTip = nil }
            })
    }

    @inline(never)
    private func editorTextLifecycleContent(_ content: AnyView) -> AnyView {
        AnyView(content
            .onChange(of: textTab) { _, tab in if tab != .input { textDictation.cancel() } }
            .onChange(of: textMode) { _, active in if !active { textDictation.cancel(); textInputPortraitFraction = nil } }
            .onChange(of: editingOverlay) { _, _ in if textDictation.isBusy { textDictation.cancel() } }
            .onChange(of: audioTab) { _, tab in if tab != .speech { audioSpeechDictation.cancel(); audioSpeechAudition.stop() } }
            .onChange(of: audioMode) { _, active in if !active { audioSpeechDictation.cancel(); audioSpeechAudition.stop() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
                handleEditorAudioInterruption(notification)
            })
    }

    @inline(never)
    private func editorToolLifecycleContent(_ content: AnyView) -> AnyView {
        AnyView(content
            .onChange(of: tutorialTipScope) { _, scope in
                if let request = tutorialTipRequest, request.topic(in: scope) == nil {
                    tutorialTipRequest = nil
                }
            }
            .onChange(of: tutorialInteractionActive) { _, busy in
                if busy && !isTutorialPractice { tutorialTip = nil }
            }
            .onChange(of: audioTimelineTool) { _, tool in
                if tool != .fade, audioSoloPreviewCueID != nil {
                    audioSoloPreviewCueID = nil; fadeAuditionRange = nil
                    refreshPreview()
                }
            }
            .onChange(of: rememberToolScroll) { _, _ in browseMemory.clearToolOffsets() }
            .onChange(of: toolOrderData, initial: true) { _, data in toolOrder = EditorToolOrder(data: data) }
            .onChange(of: mainClipTool) { _, tool in
                if tool != .rotation { discardMainClipRotationDraft() }
                if tool != .speed, let draft = compoundAdjustment {
                    compoundAdjustment = nil
                    if !draft.isSpeed { refreshPreview() }
                }
            }
            .onChange(of: selectedClipID) { previous, id in
                if previous != id, let id {
                    browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: id))
                    if let group = project.clips.first(where: { $0.id == id })?.compoundGroupID {
                        browseMemory.forgetToolOffset(for: EditorBrowseMemory.trackToolScope("main", id: group))
                    }
                }
                if cursorAutoSelectedClipID != id { cursorAutoSelectedClipID = nil }
                if let draft = mainClipRotationDraft, draft.original.id != id { discardMainClipRotationDraft() }
                if let draft = compoundAdjustment, !draft.original.contains(where: { $0.id == id }) {
                    compoundAdjustment = nil
                    if !draft.isSpeed { refreshPreview() }
                }
            }
            .onChange(of: project.clips) { _, clips in
                if let draft = mainClipRotationDraft, !clips.contains(draft.original) { discardMainClipRotationDraft() }
            })
    }

    @inline(never)
    private func editorLifecycleContent(_ content: AnyView) -> AnyView {
        AnyView(content
            .background {
                EditorThumbnailResourceHost(limited: $thumbnailResourceLimited, memoryWarning: $thumbnailMemoryWarning)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                handleEditorMemoryWarning()
            }
            .onChange(of: scenePhase) { _, phase in handleEditorScenePhase(phase) }
            .onAppear { handleEditorAppear() }
            .onDisappear { handleEditorDisappear() })
    }

    private func handleEditorPlaybackEnd(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem, item === player.currentItem,
              wantsPlayback, !isSeeking, !previewLoading,
              player.currentTime().seconds >= project.duration - 0.08 else { return }
        if let range = motionLoopRange ?? transitionPlaybackRange {
            playhead = range.lowerBound
            seekPreview(playAfter: true)
            return
        }
        let end = detailPlaybackRange?.upperBound ?? project.duration
        if let range = detailPlaybackRange {
            trimPausedBoundary = (logical: end, lower: range.lowerBound)
        }
        pausePlayback()
        playhead = end
        followCursorMainSelection()
        schedulePreviewStill(item: item, logicalTime: playhead)
    }

    private func handleEditorPlaybackFailure(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem, item === player.currentItem else { return }
        pausePlayback()
        let failure = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error) ?? item.error
        previewError = failure.map { compositionErrorDetails($0) } ?? AppString.compositionErrorOccurredDuringVideoPlayback.rawValue
    }

    private func handleEditorAudioInterruption(_ notification: Notification) {
        if let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
           AVAudioSession.InterruptionType(rawValue: raw) == .began {
            if textDictation.isBusy { textDictation.cancel() }
            audioSpeechDictation.cancel()
            audioSpeechAudition.stop()
        }
    }

    private func handleEditorMemoryWarning() {
        #if !targetEnvironment(macCatalyst)
        FrameAds.shared.clearPrefetch()
        #endif
        cancelMotionWarmup()
        thumbnailMemoryConstrained = true; thumbnailMemoryWarning = UUID()
        TimelineThumbnailCache.clearMemory()
        TimelineWaveformCache.values.removeAllObjects()
        FrameRasterStore.clearMemory()
        GIFPreviewSource.clearMemory()
        LazyGIFArtwork.clearMemory()
        OverlayArtwork.clearLayoutCache()
        FrameRenderPipeline.clearCaches()
        Task { await EditorPausedFrameRenderer.shared.releaseCaches() }
    }

    private func handleEditorScenePhase(_ phase: ScenePhase) {
        #if targetEnvironment(macCatalyst)
        if phase != .active && (macReversePlayback || player.rate < 0) { pausePlayback() }
        #endif
        if phase != .active && !isTutorialPractice { tutorialTip = nil }
        if phase == .background || (phase == .inactive && textDictation.phase == .listening) {
            textDictation.cancel()
        }
        if phase != .active {
            if phase == .background || audioSpeechDictation.phase == .listening { audioSpeechDictation.cancel() }
            audioSpeechAudition.stop()
        }
        if phase == .background {
            TimelineThumbnailCache.clearMemory()
            TimelineWaveformCache.values.removeAllObjects()
            cancelPreviewStill(clear: false)
            Task { await EditorPausedFrameRenderer.shared.releaseCaches() }
            if captionBackgroundWork?.isProtected != true { captionRecognitionTask?.cancel() }
            if subjectBackgroundWork?.isProtected != true { subjectTrackingTask?.cancel() }
            if advancedBackgroundWork?.isProtected != true { advancedTask?.cancel() }
            if audioProcessingBackgroundWork?.isProtected != true { audioProcessingTask?.cancel() }
            if trimDragClipID != nil { scrubNeedsResumeSeek = true }
            cancelMainTrim()
            cancelTrackTrim(restorePreview: false)
            if pipTrimID != nil { clearTrimFrameSession() }
            if scrubStart != nil {
                scrubNeedsResumeSeek = true
                stopTimelineScrub()
            }
            if motionDraft != nil {
                motionResumeRefresh = true
            }
            motionPlayAfterBuild = false; cancelMotionFastFrame(); cancelMotionWarmup()
            resetOverlayMove()
            trackRowGestureID = nil
            trackRowDrag = nil
            trackDrag = nil
            if let hold = timelineHeldClip { timelineViewportOffset = hold.viewportOffset }
            timelineHeldClip = nil; timelinePanTrim = nil; timelineTrimScroll = nil; timelineTextDropTarget = nil
            resetClipDrag(); resetTimelineMoveEdge()
            stopAudioAudition()
            pausePlayback(); finishRecording()
            checkpointEditorCursor(force: true)
            checkpointTimelineZoom()
        } else if phase == .active && recordingNeedsPreviewRefresh {
            recordingNeedsPreviewRefresh = false
            do { try configurePlaybackAudio() }
            catch { importError = compositionErrorDetails(error) }
            refreshPreview()
        } else if phase == .active && motionResumeRefresh {
            motionResumeRefresh = false; scrubNeedsResumeSeek = false
            refreshPreview()
        } else if phase == .active && scrubNeedsResumeSeek {
            scrubNeedsResumeSeek = false
            seek(to: playhead)
        }
    }

    private func handleEditorAppear() {
        editorViewVisible = true
        thumbnailResourceLimited = TimelineThumbnailPolicy.deviceLimited
        guard playerTimeObserver == nil else { return }
        thumbnailMemoryConstrained = false; thumbnailMemoryWarning = nil
        if !editorCursorRestored {
            playhead = library.editorCursor(for: project)
            timelineViewportOffset = 0
            editorCursorRestored = true
        }
        selectedClipID = editorProject.mainClipIndex.clip(at: playhead)?.id ?? project.clips.last?.id
        let savedHistory = library.loadHistory(projectID: project.id)
        history = savedHistory.undo
        redoHistory = savedHistory.redo
        if project.overlays == nil { project.overlays = project.canvasOverlays }
        restoreEditorFonts()
        refreshPreview()
        if let id = initialKeyframeOverlayID {
            initialKeyframeOverlayID = nil
            if let item = project.canvasOverlays.first(where: { $0.id == id }) {
                if item.text == nil { beginStickerMode(item, tab: .animation) }
                else { beginTextMode(item, tab: .animation) }
                // 실제 부모 애니메이션 화면이 한 번 평가된 뒤 버튼과 동일한 동작을 실행합니다.
                DispatchQueue.main.async {
                    guard editingOverlay == id else { return }
                    openOverlayMotionEditor(item, sticker: item.text == nil)
                }
            }
        }
        // 앱 호스트 테스트에서 실제 오디오 트랙 선택 및 키 편집 진입 명령을 호출합니다.
        if let id = initialAudioKeyframeID {
            initialAudioKeyframeID = nil
            DispatchQueue.main.async {
                guard let row = studioTracks.first(where: { $0.id == .cue(id) }) else { return }
                selectTrack(row)
                toggleAudioTimelineTool(.keyframe)
            }
        }
        if let route = initialCatalogRoute {
            initialCatalogRoute = nil
            DispatchQueue.main.async {
                switch route {
                case .color: beginColorMode()
                case .effect: beginEffectMode()
                case .sticker: beginStickerMode(nil, tab: .collection)
                case .music: beginAudioMode(tab: .music)
                case .soundEffects: beginAudioMode(tab: .effects)
                case .favorites: beginAudioMode(tab: .favorites)
                }
            }
        }
        if initialColorEditor {
            initialColorEditor = false
            DispatchQueue.main.async { beginColorMode() }
        }
        // 앱 호스트 테스트에서 실제 메인 클립 키 편집 진입 명령을 호출합니다.
        if initialKeyframeMain {
            initialKeyframeMain = false
            DispatchQueue.main.async {
                guard let clip = selectedClip, motionDraft == nil else { return }
                beginMotionEditor(target: .main(clip.id))
            }
        }
    }

    private func restoreEditorFonts() {
        // 시스템 폰트 목록에는 이후 프로젝트에서 가져온 폰트를 섞지 않습니다.
        _ = ProjectFont.systemChoices
        importedTextFonts = ProjectFont.importedChoices(in: library.projectFile("fonts", projectID: project.id).deletingLastPathComponent())
        let loadedFiles: Set<String> = Set(importedTextFonts.compactMap { $0.file })
        for item in project.canvasOverlays {
            if let file = item.fontFile, !loadedFiles.contains(file),
               let name = try? ProjectFont.register(library.projectFile(file, projectID: project.id)),
               !importedTextFonts.contains(where: { $0.file == file }) {
                importedTextFonts.append(TextFontChoice(title: name, name: name, file: file))
            }
        }
    }

    private func handleEditorDisappear() {
        subjectTrackingTask?.cancel()
        cancelMainTrim()
        cancelTrackTrim(restorePreview: false)
        if pipTrimID != nil { clearTrimFrameSession() }
        editorSnackbar = nil
        resetOverlayMove()
        trackRowGestureID = nil
        trackRowDrag = nil
        trackDrag = nil
        if let hold = timelineHeldClip { timelineViewportOffset = hold.viewportOffset }
        timelineHeldClip = nil; timelinePanTrim = nil; timelineTrimScroll = nil; timelineTextDropTarget = nil
        resetClipDrag(); resetTimelineMoveEdge()
        if scrubStart != nil {
            if showFullPreview { finishTimelineScrub(at: playhead) }
            else { stopTimelineScrub() }
        }
        scrubNeedsResumeSeek = false
        // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
        guard !showFullPreview else { return }
        TimelineThumbnailCache.clearMemory()
        checkpointEditorCursor(force: true)
        checkpointTimelineZoom()
        editorViewVisible = false
        finishMotionEditor(save:true, rebuild:false)
        advancedVisualRefresh?.cancel()
        advancedTask?.cancel()
        audioProcessingTask?.cancel()
        captionRecognitionTask?.cancel()
        captionReview = nil; captionReviewBase = nil; captionPendingTranslationIDs = []
        textDictation.cancel()
        audioSpeechDictation.cancel(); audioSpeechAudition.stop()
        if overlayMotionFromSticker != nil { finishMotionEditor(save: false, rebuild: false) }
        if textMode { finishTextMode(save: false) }
        if stickerMode { finishStickerMode(save: false) }
        smartEditRequest = nil; pendingSmartEditOptions = nil
        smartEditPlan = nil; smartEditBase = nil
        effectRefreshTask?.cancel()
        transitionRefreshTask?.cancel(); transitionRefreshTask = nil
        motionPlayAfterBuild = false; cancelMotionFastFrame()
        if canvasMode { discardCanvasDraft() }
        cancelColorFastPreview(); colorSourceTask?.cancel(); colorReferenceTask?.cancel()
        cancelPreviewStill(clear: true)
        finishRecording(); previewTask?.cancel(); trimPreviewTask?.cancel(); trimPreviewGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator?.cancelAllCGImageGeneration(); pausePlayback()
        interactionMetrics.mainQueue.stop()
        TimelineThumbnailCache.clearMemory()
        TimelineWaveformCache.values.removeAllObjects()
        Task { await EditorPausedFrameRenderer.shared.releaseCaches() }
        stopAudioAudition()
        audioMode = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let playerTimeObserver { player.removeTimeObserver(playerTimeObserver); self.playerTimeObserver = nil }
        persist()
    }

    @inline(never)
    private func editorAssetPickerContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .background {
            Color.clear.frame(width: 1, height: 1)
                .sheet(isPresented: $showStickerImporter, onDismiss: {
                    stickerImportError = pendingStickerImportError
                    pendingStickerImportError = nil
                }) {
                    EditorDocumentPicker(contentTypes: [.image, .data], onSelect: { source in
                        importSticker(source)
                        showStickerImporter = false
                    }, onCancel: { showStickerImporter = false })
                }
                .alert(AppString.stickerImportFailed.localized, isPresented: Binding(
                    get: { stickerImportError != nil },
                    set: { if !$0 { stickerImportError = nil } }
                )) {
                    Button(AppString.ok.localized, role: .cancel) { stickerImportError = nil }
                } message: { Text(FrameLocalization.text(stickerImportError ?? "")) }
        }
        .background {
            // 독립적인 프레젠테이션 호스트에서 글꼴 선택기와 오류창을 표시합니다.
            Color.clear
                .frame(width: 1, height: 1)
                .sheet(item: $fontImportRequest, onDismiss: {
                    fontImportError = pendingFontImportError
                    pendingFontImportError = nil
                }) { request in
                    EditorDocumentPicker(onSelect: { source in
                        importTextFont(source, request: request)
                        fontImportRequest = nil
                    }, onCancel: {
                        fontImportRequest = nil
                    })
                }
                .alert(AppString.fontImportFailed.localized, isPresented: Binding(
                    get: { fontImportError != nil },
                    set: { if !$0 { fontImportError = nil } }
                )) {
                    Button(AppString.ok.localized, role: .cancel) { fontImportError = nil }
                } message: {
                    Text(FrameLocalization.text(fontImportError ?? ""))
                }
        })
    }

    @inline(never)
    private func editorDocumentContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .fileImporter(isPresented: $showLUTImporter, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText, .plainText]) { result in
            do { try importColorLUT(result.get()) }
            catch {
                if (error as NSError).domain != NSCocoaErrorDomain || (error as NSError).code != CocoaError.Code.userCancelled.rawValue {
                    colorError = error.localizedDescription
                }
            }
        }
        .fileImporter(isPresented: $showSubtitleImporter, allowedContentTypes: [UTType(filenameExtension: "srt") ?? .plainText, .plainText]) { result in
            do {
                let source = try result.get()
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let cues = try SubtitleCodec.parse(Data(contentsOf: source))
                guard cues.allSatisfy({ $0.start >= 0 && $0.end <= project.duration + 0.001 }) else { throw SubtitleError.outsideProject }
                pausePlayback(); pushUndo()
                let position = project.textPosition(caption: true)
                let lane = UUID()
                let overlays = cues.map { cue -> CanvasOverlay in
                    var item = initializeTextBox(CanvasOverlay(text: cue.text, x: position.x, y: position.y, visibleFrom: cue.start, visibleUntil: min(project.duration, cue.end), subtitleRole: "caption"))
                    item.textTrackID = lane
                    return item
                }
                project.overlays = project.canvasOverlays + overlays
                if let first = overlays.first { overlaySelection = first.id; selectedTrack = .overlay(first.id) }
                persist()
            } catch { if (error as? CocoaError)?.code != .userCancelled { importError = error.localizedDescription } }
        }
        .fileExporter(isPresented: $showSubtitleExporter, document: subtitleDocument,
                      contentType: UTType(filenameExtension: "srt") ?? .plainText, defaultFilename: "subtitles.srt") { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { exportError = error.localizedDescription }
        }
        .photosPicker(isPresented: $showBackgroundPicker, selection: $backgroundItem, matching: .images)
        .onChange(of: backgroundItem) { _, item in
            guard let item, canvasDraft != nil, !canvasImporting else { return }
            importCanvasBackground(item)
        })
    }

    @inline(never)
    private func editorAudioLinkContent(_ content: AnyView) -> AnyView {
        var content = AnyView(content
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert(AppString.linkOriginalAudio.localized, isPresented: $showAudioReconnectConfirmation, presenting: audioReconnectRequest) { request in
                    Button(AppString.cancel.localized, role: .cancel) { audioReconnectRequest = nil }
                    Button(FrameLocalization.text(request.actionTitle)) { completeOriginalAudioReconnect(request) }
                } message: { request in
                    Text(FrameLocalization.text(request.message))
                }
        }
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert(AppString.originalAudio_11f24a.localized, isPresented: Binding(
                    get: { audioLinkError != nil }, set: { if !$0 { audioLinkError = nil } }
                )) {
                    Button(AppString.ok.localized, role: .cancel) { audioLinkError = nil }
                } message: { Text(FrameLocalization.text(audioLinkError ?? "")) }
        })
        content = AnyView(content.background {
            Color.clear.frame(width: 1, height: 1).alert(AppString.unlink.localized, isPresented: $confirmCompoundAudioDetach) {
                Button(AppString.cancel.localized, role: .cancel) {}
                Button(AppString.unlink.localized) {
                    if let group = selectedCompoundAudioGroup { detachCompoundAudio(group) }
                }
            } message: { Text(AppString.compoundAudioDetachHint.localized) }
        })
        return AnyView(content.background {
            Color.clear.frame(width: 1, height: 1)
                .alert(AppString.relink.localized, isPresented: Binding(
                    get: { compoundAudioReconnect != nil }, set: { if !$0 { compoundAudioReconnect = nil } }),
                    presenting: compoundAudioReconnect) { cue in
                    Button(AppString.cancel.localized, role: .cancel) { compoundAudioReconnect = nil }
                    Button(AppString.relink.localized) { reconnectCompoundAudio(cue); compoundAudioReconnect = nil }
                } message: { _ in Text(AppString.compoundAudioReconnectHint.localized) }
        })
    }

    @inline(never)
    private func editorMediaImportContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .confirmationDialog(AppString.clipMotion.localized, isPresented: $showClipMotionMenu, titleVisibility: .visible) {
            Button(AppString.animation.localized) { beginAdvancedVisual(.animation) }
            Button(AppString.panZoom_b19a3b.localized) {
                if let clip = prepareMainClipToolTarget() { beginPanZoomEditor(clip) }
            }
            Button(AppString.keyframes.localized) {
                if let clip = prepareMainClipToolTarget() { beginMotionEditor(target: .main(clip.id)) }
            }
            Button(AppString.cancel.localized, role: .cancel) {}
        }
        .confirmationDialog(AppString.importMedia.localized, isPresented: $showMacAddSource, titleVisibility: .visible) {
            Button(EditorPlatformUI.isDesktop ? AppString.chooseFromFinder.localized : AppString.chooseFromFiles.localized) { showMacAddImporter = true }
            Button(AppString.photoLibrary.localized) { showAddPicker = true }
            Button(AppString.cancel.localized, role: .cancel) { resetMacMediaInsertion() }
        }
        .fileImporter(isPresented: $showMacAddImporter, allowedContentTypes: [.movie, .image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty, !importing else { resetMacMediaInsertion(); return }
                importing = true
                Task { await appendFileMedia(urls) }
            case .failure(let error):
                resetMacMediaInsertion()
                if (error as NSError).code != NSUserCancelledError { importError = error.localizedDescription }
            }
        })
    }

    @inline(never)
    private func editorMediaPickerContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .sheet(isPresented: $showAddPicker, onDismiss: {
            if !importing { resetMacMediaInsertion() }
        }) {
            MediaSelectionView(selectionCount: addingVideoLayer ? pendingVideoLayout.requiredMediaCount : nil,
                layoutPreset: addingVideoLayer && pendingVideoLayout != .free ? pendingVideoLayout : nil,
                layoutAspect: Double(previewCanvas.width / max(1,previewCanvas.height)),
                onLayoutSelect: { assets, preset, ratio in
                    guard !assets.isEmpty, !importing else { return }
                    pendingVideoLayout = preset; pendingVideoLayoutRatio = ratio
                    importing = true
                    Task { await appendAssets(assets) }
                }, onFilesSelect: { urls, preset, ratio in
                    guard !urls.isEmpty, !importing else { return }
                    if let preset { pendingVideoLayout = preset; pendingVideoLayoutRatio = ratio }
                    importing = true
                    Task { await appendFileMedia(urls) }
                }) { assets in
                    guard !assets.isEmpty, !importing else { return }
                    importing = true
                    Task { await appendAssets(assets) }
                }
        }
        .sheet(item: $smartEditRequest, onDismiss: {
            if let (request, options) = pendingSmartEditOptions {
                pendingSmartEditOptions = nil
                runSmartClipEdit(request, options: options)
            }
        }) { request in
            SmartClipAnalysisPanel(mode: request.mode) { options in
                pendingSmartEditOptions = (request, options)
                smartEditRequest = nil
            } onCancel: {
                smartEditRequest = nil
            }
        }
        .sheet(item: $subjectTrackingReview) { review in
            SubjectTrackingReviewPanel(review: review, library: library, onApply: { confirmSubjectTracking(review) }, onCancel: { subjectTrackingReview = nil })
        }
        .sheet(item: $smartEditPlan, onDismiss: { smartEditBase = nil }) { plan in
            SmartClipReviewPanel(plan: plan, project: project, library: library) { reviewed in
                confirmSmartClipEdit(reviewed)
            } onCancel: {
                smartEditPlan = nil; smartEditBase = nil
            }
        }
        .sheet(item: $mosaicTargetClip) { clip in
            let start = min(clip.end - 0.002, max(clip.start, clip.start + (playhead - clipStart(clip)) * clip.speed))
            MosaicTargetPanel(clip: clip, url: library.mediaURL(for: clip, projectID: project.id),
                              initialTime: start, reframe: subjectTargetReframe, manualKey: subjectTargetKeyframe) { boxes, blur, time in
                mosaicTargetClip = nil
                guard selectedClip == clip else { return }
                if subjectTargetKeyframe, let box = boxes.first { setReframeKey(clip, box: box, time: time) }
                else { analyzeP1(.manualSubject(blur: blur, boxes: boxes, start: time, reframe: subjectTargetReframe)) }
            } onCancel: { mosaicTargetClip = nil }
        }
        .sheet(item: $reframeKeyListClip) { clip in
            ReframeKeyListPanel(clip: clip) { keys in
                reframeKeyListClip = nil
                guard selectedClip == clip else { return }
                editClip(clip) { $0.subjectReframe?.centerKeys = keys.isEmpty ? nil : keys }
            } onCancel: { reframeKeyListClip = nil }
        }
        .sheet(item: $p1Options, onDismiss: {
            let action = p1PendingAction; p1PendingAction = nil; action?()
        }) { option in
            p1Settings(option)
                .overlayPreferenceValue(TutorialTargetPreference.self) { anchors in tutorialGuideOverlay(anchors, surface: .p1Options) }
        }
        .sheet(item: $stabilizationSettingsClip) { clip in
            if let analysis=clip.stabilization {
                StabilizationSettingsPanel(analysis:analysis) { revised in
                    stabilizationSettingsClip=nil
                    guard selectedVideoTargets.contains(clip) else {return}
                    editSelectedVideoTargets { target in
                        guard var value = target.stabilization else { return }
                        value.strength = revised.strength; value.zoom = revised.zoom
                        value.enabled = revised.enabled; value.perspectiveEnabled = revised.perspectiveEnabled
                        value.rollingShutterEnabled = revised.rollingShutterEnabled
                        target.stabilization = value
                    }
                } onCancel:{stabilizationSettingsClip=nil}
            }
        }
        .sheet(item: $multicamPreviewClip) { clip in
            if let settings = clip.multicam {
                let reference = project.resolvedMulticamReferenceCues(for: settings.id).first?.multicamReferenceAngle ?? 0
                MulticamPreviewPanel(clip: clip, settings: settings,
                    urls: settings.angles.map { library.projectFile($0.file, projectID: project.id) },
                    referenceAngle: reference,
                    initialTime: playhead - clipStart(clip)) { angle, time in
                    multicamPreviewClip = nil
                    guard selectedClip == clip else { return }
                    playhead = clipStart(clip) + time
                    switchMulticam(clip, to: angle)
                } onCancel: { multicamPreviewClip = nil }
            }
        }
        .sheet(item: $advancedTimeRequest) { request in
            AdvancedTimePanel(request: request, tutorialCurveTarget: tutorialStep == .curve) { choice in
                advancedTimeRequest = nil
                startAdvancedTimeEdit(request, choice: choice)
            }
            .overlayPreferenceValue(TutorialTargetPreference.self) { anchors in
                tutorialGuideOverlay(anchors, surface: .curve)
            }
        }
        .sheet(isPresented: $showEditingTemplates) {
            EditingTemplatesPanel(mode: .editor, initialID: project.recentTemplateID ?? ProjectTemplateChoice.basicID,
                                  project: project, sourceClipID: selectedClipID, browseMemory: $browseMemory) { selection in
                guard let choice = selection.choice else { return }
                showEditingTemplates = false
                applyEditingTemplate(choice, addTitle: selection.addTitle)
            }
        }
        )
    }

    @inline(never)
    private func editorMediaContent(_ content: AnyView) -> AnyView {
        AnyView(content
        // Keep the rename presenter outside the responsive workspace and ad/keyboard layout.
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert(AppString.renameProject.localized, isPresented: $showProjectNameEditor) {
                    TextField(AppString.projectName.localized, text: $projectNameDraft)
                    Button(AppString.cancel.localized, role: .cancel) {}
                    Button(AppString.save.localized) { saveProjectName() }
                        .disabled(projectNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } message: {
                    Text(AppString.thisNameAppearsInYourProjectList.localized)
                }
        }
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert(AppString.photoDuration.localized, isPresented: $showPhotoDuration) {
                    TextField(AppString.durationSeconds.localized, text: $photoDurationDraft).keyboardType(.decimalPad)
                    Button(AppString.cancel.localized, role: .cancel) {}
                    Button(AppString.apply.localized) { applyPhotoDuration() }
                } message: {
                    if let id = photoDurationClipID, photoDurationClip(id)?.isStillImage != true {
                        Text(AppString.useOnlyForPreviouslyImportedStillPhotosNotOrdinaryVideos.localized)
                    } else if let id = photoDurationClipID, let layer = project.videoLayers?.first(where: { $0.id == id }) {
                        Text(AppString.enterHowLongThePhotoShouldAppearInSeconds.localized) +
                        Text(verbatim: "\n") + Text(AppString.maximumDisplayDuration.localized) + Text(": " + String(format: "%.2f", max(0, project.duration - layer.start)))
                    } else {
                        Text(AppString.enterHowLongThePhotoShouldAppearInSeconds.localized)
                    }
                }
        }
        .background {
            Color.clear.frame(width:1,height:1)
                .alert(AppString.advancedEditing.localized, isPresented: Binding(get:{ advancedError != nil },set:{ if !$0 { advancedError = nil } })) {
                    Button(AppString.ok.localized,role:.cancel) { advancedError = nil }
                } message: { Text(FrameLocalization.text(advancedError ?? "")) }
        }
        .background {
            Color.clear.frame(width: 1, height: 1)
                .alert(AppString.autoCaptions.localized, isPresented: Binding(
                    get: { captionError != nil },
                    set: { if !$0 { captionError = nil } }
                )) {
                    Button(AppString.ok.localized, role: .cancel) { captionError = nil }
                } message: { Text(FrameLocalization.text(captionError ?? "")) }
        }
        .alert(AppString.couldNotAddMedia.localized, isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button(AppString.ok.localized, role: .cancel) { importError = nil }
        } message: { Text(FrameLocalization.text(importError ?? "")) }
        .alert(AppString.videoTitle.localized, isPresented: $showTitleEditor) {
            TextField(AppString.title.localized, text: $titleDraft)
            Button(AppString.cancel.localized, role: .cancel) {}
            Button(AppString.apply.localized) {
                let title = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                guard !title.isEmpty, project.duration > 0 else { return }
                pushUndo()
                var overlays = project.canvasOverlays
                if let index = overlays.firstIndex(where: { $0.id == editingOverlay }) {
                    overlays[index].text = title
                } else {
                    let start = min(playhead, max(0, project.duration - 0.1))
                    let position = project.defaultTextPosition
                    let item = project.placingNewOverlay(initializeTextBox(CanvasOverlay(text: title, x: position?.x ?? 0.5, y: position?.y ?? (0.65 + Double(overlays.count % 4) * 0.07),
                                             visibleFrom: start, visibleUntil: min(project.duration, start + 3))))
                    overlays.append(item)
                    overlaySelection = item.id
                    selectedTrack = .overlay(item.id)
                    pipSelection = nil
                    if playhead >= project.duration { seek(to: start) }
                }
                project.overlays = overlays
                persist()
            }
        })
    }

    var audioImportContentTypes: [UTType] {
        if audioImportKind == "extracted" {
            return [UTType.movie]
        }
        return [UTType.audio]
    }

    func handleAudioImport(_ result: Result<URL, Error>) {
        guard !importing else { return }
        let source: URL
        switch result {
        case .success(let url):
            source = url
        case .failure(let error):
            let failure = error as NSError
            if failure.domain != NSCocoaErrorDomain || failure.code != CocoaError.Code.userCancelled.rawValue {
                importError = error.localizedDescription
            }
            return
        }
        let kind: String = audioImportKind
        let start: Double = audioAddStart
        let projectID: UUID = project.id
        let volume: Float = kind == "music" ? 0.25 : 1.0
        let label: String = source.deletingPathExtension().lastPathComponent
        importing = true
        Task {
            defer { importing = false }
            do {
                let name: String = try await library.importMusic(source, projectID: projectID)
                await prepareCueMetadata(name, projectID: projectID)
                guard project.id == projectID else { return }
                let cue = AudioCue(file: name, label: label, start: start, volume: volume, kind: kind)
                addCue(cue)
                if playhead >= project.duration { seek(to: start) }
            } catch {
                let failure = error as NSError
                if failure.domain != NSCocoaErrorDomain || failure.code != CocoaError.Code.userCancelled.rawValue {
                    importError = error.localizedDescription
                }
            }
        }
    }

    @inline(never)
    private func editorCaptionPresentationContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .fileImporter(isPresented: $showMusicPicker,
                      allowedContentTypes: audioImportContentTypes,
                      onCompletion: handleAudioImport)
        .sheet(isPresented: $showCaptionLanguagePicker, onDismiss: {
            if let locale = pendingCaptionLocale {
                pendingCaptionLocale = nil
                let range = pendingCaptionRange
                pendingCaptionRange = nil
                generateCaptions(locale: locale, translateAfter: captionLanguageTranslateAfter, range: range)
            }
        }) {
            CaptionLanguagePicker(translateAfter: $captionLanguageTranslateAfter,
                                  useMixedAudio: $captionUseMixedAudio, shortSegments: $captionShortSegments,
                                  duration: project.duration, selectedRange: selectedClip.map {
                                      clipStart($0)..<(clipStart($0) + $0.duration)
                                  }, tutorialRangeTarget: tutorialTip == .smart) { locale, range in
                pendingCaptionLocale = locale
                pendingCaptionRange = range
            }
            .overlayPreferenceValue(TutorialTargetPreference.self) { anchors in
                tutorialGuideOverlay(anchors, surface: .caption)
            }
        }
        .sheet(item: $captionReview, onDismiss: {
            captionReviewBase = nil
            if !captionPendingTranslationIDs.isEmpty {
                subtitleTranslationSelection = captionPendingTranslationIDs
                subtitleReplacementGroup = nil
                captionPendingTranslationIDs = []
                showSubtitleTranslation = true
            }
        }) { review in
            CaptionReviewPanel(review: review, project: project, library: library, onRetry: { ranges, feedback in
                try await retryCaptionReview(review, ranges: ranges, feedback: feedback)
            }) { selected in
                applyCaptionReview(review, rows: selected)
            } onCancel: {
                captionReview = nil; captionReviewBase = nil
            }
        }
        .sheet(isPresented: $showTimelineManager) {
            timelineManager
                .sheet(item: $pendingMainClipDeletion, onDismiss: finishMainClipDeletion) { clip in
                    mainClipDeletionSheet(clip)
                }
        }
        .sheet(item: Binding(get: { showTimelineManager ? nil : pendingMainClipDeletion },
                             set: { if !showTimelineManager { pendingMainClipDeletion = $0 } }),
               onDismiss: finishMainClipDeletion) { clip in
            mainClipDeletionSheet(clip)
        }
        )
    }

    @inline(never)
    private func editorSubtitlePresentationContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .sheet(isPresented: $showSubtitleGroups, onDismiss: {
            if let group = pendingSubtitleRetranslationGroup {
                pendingSubtitleRetranslationGroup = nil
                openSubtitleTranslation(replacementGroup: group)
            } else if pendingSubtitleGroupExport {
                pendingSubtitleGroupExport = false
                showSubtitleExporter = true
            }
        }) {
            SubtitleGroupManager(items: project.canvasOverlays, duration: project.duration,
                initialGroupID: initialSubtitleGroupID, onAction: applySubtitleGroupAction,
                onRetranslate: requestSubtitleGroupRetranslation, onExport: requestSubtitleGroupExport)
        }
        .sheet(item: $speechGenerationItem) { item in
            SpeechGenerationView(item: item) { voiceIdentifier in
                guard let current = project.canvasOverlays.first(where: { $0.id == item.id }),
                      current.locked != true, current.hidden != true else { return }
                generateSpeech(for: current, voiceIdentifier: voiceIdentifier)
            }
        }
        .sheet(isPresented: $showSubtitleTranslation, onDismiss: { subtitleReplacementGroup = nil }) {
            #if !targetEnvironment(macCatalyst) || compiler(>=6.2)
            if #available(iOS 18.0, macCatalyst 26.0, *) {
                SubtitleTranslationView(items: project.canvasOverlays,
                    duration: project.duration, initialSelection: subtitleTranslationSelection,
                    savedLanguages: project.subtitleTranslationLanguages, rows: project.textTimelineRows,
                    replacementGroup: subtitleReplacementGroup,
                    onLanguageChange: rememberSubtitleTranslationLanguages) { original, translated, options in
                    applyTranslatedCaptions(original: original, translated: translated, options: options)
                }
            } else {
                unavailableSubtitleTranslationSheet
            }
            #else
            unavailableSubtitleTranslationSheet
            #endif
        }
        )
    }

    @inline(never)
    private func editorSettingsPresentationContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .sheet(item: Binding<FrameArtworkRequest?>(
            get: { frameArtworkRequest?.drawing == false ? frameArtworkRequest : nil },
            set: { value in
                if let value { frameArtworkRequest = value }
                else if frameArtworkRequest?.drawing == false { frameArtworkRequest = nil }
            }
        )) { request in
            frameArtworkWorkspace(request)
        }
        .fullScreenCover(item: Binding<FrameArtworkRequest?>(
            get: { frameArtworkRequest?.drawing == true ? frameArtworkRequest : nil },
            set: { value in
                if let value { frameArtworkRequest = value }
                else if frameArtworkRequest?.drawing == true { frameArtworkRequest = nil }
            }
        )) { request in
            frameArtworkWorkspace(request)
        }
        .fullScreenCover(item: $layerOrderRequest) { request in
            LayerOrderWorkspace(request: request, library: library) { ids in
                commitLayerOrder(ids, request: request)
            }
        }
        .sheet(isPresented: $showEditorPreferences) {
            NavigationStack {
                FrameEditingPreferencesView(fromEditor: true).toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(AppString.close.localized) { showEditorPreferences = false } }
                }
            }
        }
        .sheet(isPresented: $showExport, onDismiss: {
            if tutorialTipRequest?.topic == .export { tutorialTip = nil }
            if editorViewVisible { refreshPreview() }
        }) {
            ExportSheet(project: project, library: library, adsEnabled: !isTutorialPractice, allowsOriginalDeletion: !isTutorialPractice,
                        tutorialHighlightStart: tutorialTip == .export, onTutorialExportStart: { tutorialTip = nil })
                .overlayPreferenceValue(TutorialTargetPreference.self) { anchors in
                    tutorialGuideOverlay(anchors, surface: .export)
                }
        })
    }

    @inline(never)
    private func editorKeyboardLifecycleContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { notification in
            guard !EditorPlatformUI.isDesktop else { return }
            let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            // 하드웨어 키보드의 짧은 추천/입력 보조 막대는 편집 탭을 숨길 필요가 없습니다.
            textSoftwareKeyboardVisible = (frame?.height ?? 0) > 100
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            textSoftwareKeyboardVisible = false
        })
    }

    var body: some View {
        let _ = editorLocale
        #if targetEnvironment(macCatalyst)
        macEditorPresentationContent(makeEditorContent())
        #else
        makeEditorContent()
        #endif
    }

    #if targetEnvironment(macCatalyst)
    @inline(never)
    private func macEditorPresentationContent(_ content: AnyView) -> AnyView {
        AnyView(content
            .focusedSceneValue(\.frameMacEditorMenu, macMenuContext)
            .sheet(isPresented: $showMacShortcutGuide) {
                MacEditorShortcutGuide()
            })
    }
    #endif

    // @ViewBuilder 밖에서 이미 만들어진 자식 뷰를 한 단계씩 적용합니다.
    // 모든 단계의 View 타입·순서·상태 소유권은 그대로 유지하고 호출 스택만 평탄화합니다.
    @inline(never)
    private func makeEditorContent() -> AnyView {
        var content = editorScreen()
        content = editorPlayerLifecycleContent(content)
        content = editorTextLifecycleContent(content)
        content = editorToolLifecycleContent(content)
        content = editorLifecycleContent(content)
        content = editorAssetPickerContent(content)
        content = editorDocumentContent(content)
        content = editorAudioLinkContent(content)
        content = editorMediaImportContent(content)
        content = editorMediaPickerContent(content)
        content = editorMediaContent(content)
        content = editorCaptionPresentationContent(content)
        content = editorSubtitlePresentationContent(content)
        content = editorSettingsPresentationContent(content)
        content = editorKeyboardLifecycleContent(content)
        return editorFullPreviewPresentationContent(content)
    }

    @inline(never)
    private func editorFullPreviewPresentationContent(_ content: AnyView) -> AnyView {
        AnyView(content
        .onChange(of: showFullPreview) { _, showing in
            if showing { audioSpeechDictation.cancel(); stopAudioAudition() }
        }
        .fullScreenCover(isPresented: $showFullPreview) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                EditorPlayerView(player: player).ignoresSafeArea()
                previewStillLayer.ignoresSafeArea()
                colorComparisonOverlay.ignoresSafeArea()
                overlayPreview.ignoresSafeArea()
                VStack { Spacer(); playbackBar.padding(10).background(.black.opacity(0.7)) }.foregroundStyle(.white)
                HStack(spacing: 6) {
                    if colorDraft != nil { colorPreviewCompareControls }
                    Button { showFullPreview = false } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44).background(.black.opacity(0.58), in: Circle())
                    }.accessibilityLabel(AppString.closeFullscreenPreview.localized)
                }.padding(.top, 14).padding(.trailing, 16)
            }.preferredColorScheme(.dark)
        }
        .alert(AppString.exportError.localized, isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) { Button(AppString.ok.localized, role: .cancel) {} } message: { Text(FrameLocalization.text(exportError ?? "")) })
    }

    @inline(never)
    private func editorScreen() -> AnyView {
        AnyView(GeometryReader { geometry in
            editorScreenContent(size: geometry.size)
        }.overlayPreferenceValue(TutorialTargetPreference.self) { anchors in
            tutorialGuideOverlay(anchors)
        })
    }

    // 현재 화면 하나만 생성합니다. 전용 화면 조립을 상위 조건부 ViewBuilder에 인라인하지 않습니다.
    @inline(never)
    private func editorWorkspaceRoute(size modeSize: CGSize) -> AnyView {
        if advancedProcessing != nil {
            return AnyView(advancedProcessingView)
        } else if let clip = cropEditingClip {
            return AnyView(MainClipCropEditor(clip: clip, url: library.mediaURL(for: clip, projectID: project.id),
                                       time: cropEditingTime, canApplyAll: cropEditingLayer == nil && selectedCompoundGroup == nil && compoundInternalGroup == nil && project.clips.count > 1, compound: selectedCompoundGroup != nil, finish: finishMainClipCrop).id(clip.id))
        } else if transitionDraft != nil {
            return AnyView(transitionEditorLayout(size: modeSize))
        } else if canvasMode {
            return AnyView(canvasEditorLayout(size: modeSize))
        } else if textMode {
            return AnyView(textEditorLayout(size: modeSize))
        } else if stickerMode {
            return AnyView(stickerEditorLayout(size: modeSize))
        } else if effectDraft != nil || colorDraft != nil {
            return AnyView(effectEditorLayout(size: modeSize))
        } else if audioMode {
            return AnyView(audioEditorLayout(size: modeSize))
        } else if activeTool == .audio, let cue = selectedAudioCue, let tool = audioTimelineTool {
            return AnyView(audioDetailEditorLayout(size: modeSize, cue: cue, tool: tool))
        } else if motionDraft != nil {
            let content = motionDetailLayout(size: modeSize)
            let appeared = motionRuntimeAppearance
            return AnyView(content.onAppear { appeared?() })
        } else if usesDedicatedTrackWorkspace {
            return AnyView(dedicatedTrackWorkspace(size: modeSize))
        } else {
            return AnyView(FrameEditorBannerLayout(size: modeSize,
                enabled: !isTutorialPractice && !showExport && !showFullPreview && !textSoftwareKeyboardVisible,
                suspended: scenePhase != .active || !editorViewVisible) { available in
                return AnyView(responsiveWorkspace(size: available))
            })
        }
    }

    // GeometryReader의 실제 화면 구성도 각 렌더에서 별도 호출 프레임으로 평가합니다.
    @inline(never)
    private func editorScreenContent(size modeSize: CGSize) -> AnyView {
        if let draft = mosaicWorkspace { return mosaicWorkspaceContent(draft) }
        if let draft = multicamCreation { return multicamCreationContent(draft) }
        let workspace = editorWorkspaceRoute(size: modeSize)
        return AnyView(AnyView(workspace.frame(maxWidth: .infinity, maxHeight: .infinity).clipped())
            .onChange(of: selectedTrack) { _, value in
                if value != nil { cursorAutoSelectedClipID = nil }
                subjectTrackingTask?.cancel()
                subjectTrackingError = nil
                contextualOption = nil
                if let draft = previewObjectDraft, draft.target != value { cancelDirectPreviewTransform() }
            }
            .task(id: "\(textMode)-\(textTab)-\(stickerMode)-\(stickerTab)-\(animationTab)-\(wantsPlayback)-\(textAnimationPreviewRevision)-\(overlayAnimationScrubbing)-\(stickerDraft?.gifFile ?? "")-\(stickerDraft?.stickerPackID ?? "")") {
                if wantsPlayback {
                    if animationDraftPreview { textAnimationPreviewTime = overlayAnimationPreviewDuration }
                    return
                }
                if animationDraftPreview && overlayAnimationScrubbing { return }
                let sampleEnd = animationDraftPreview ? overlayAnimationPreviewDuration : nil
                let builtInMotion = stickerMode && stickerTab == .collection && stickerDraft?.hasBuiltInStickerMotion == true
                guard animationDraftPreview || builtInMotion || (stickerMode && stickerDraft?.gifFile?.lowercased().hasSuffix(".gif") == true) else { return }
                // 프레임 간 실제 경과 시간을 사용해 미리보기 속도가 출력과 달라지지 않게 합니다.
                var lastTick = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled, sampleEnd.map({ textAnimationPreviewTime < $0 }) ?? true {
                    do { try await Task.sleep(for: .milliseconds(33)) }
                    catch { break }
                    guard !Task.isCancelled else { break }
                    let now = ProcessInfo.processInfo.systemUptime
                    textAnimationPreviewTime = min(sampleEnd ?? .infinity, textAnimationPreviewTime + max(0, now - lastTick))
                    lastTick = now
                }
            }
            .overlay(alignment: .top) {
                if generatingCaptions {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(captionStage.titleKey.localized)
                                .font(.system(size: 12, weight: .semibold))
                            if let progress = captionProgress {
                                ProgressView(value: progress).tint(AppTheme.accent)
                            } else { ProgressView().controlSize(.small) }
                        }
                        Spacer(minLength: 4)
                        Button(AppString.cancel.localized) { captionRecognitionTask?.cancel() }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(minHeight: 44)
                            .accessibilityLabel(AppString.cancelCaptionGeneration.localized)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
                    .padding(.horizontal, 16).padding(.top, 62)
                } else if let notice = editorSnackbar {
                    editorSnackbarView(notice)
                        .padding(.horizontal, 16)
                        .padding(.top, 62)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .zIndex(5)
                }
            }
            .task(id: editorSnackbar?.id) {
                guard let id = editorSnackbar?.id else { return }
                do { try await Task.sleep(for: .milliseconds(2000)) }
                catch { return }
                guard !Task.isCancelled, editorSnackbar?.id == id else { return }
                withAnimation(.easeOut(duration: 0.18)) { editorSnackbar = nil }
            }
            .interactiveDismissDisabled(importing)
            .background(AppTheme.background)
            .disabled(importing)
            .overlay {
                if importing {
                    EditorProgressStatus(title: AppString.loadingMedia.rawValue,vertical: true)
                        .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            })
    }

    func editorSnackbarView(_ notice: EditorSnackbarNotice) -> some View {
        EditorSnackbarBanner(notice: notice)
    }

    func showEditorSnackbar(_ message: String, icon: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            editorSnackbar = EditorSnackbarNotice(message: FrameLocalization.text(message), icon: icon)
        }
        UIAccessibility.post(notification: .announcement, argument: FrameLocalization.text(message))
    }

    // 영상 위에 배치하는 제목과 별개인 프로젝트 이름 편집입니다.
    var projectNameButton: some View {
        Button {
            pausePlayback()
            projectNameDraft = project.name
            showProjectNameEditor = true
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: project.name)
                    .font(.system(size: EditorPlatformUI.label(15), weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                Image(systemName: "pencil")
                    .font(.system(size: EditorPlatformUI.label(10), weight: .semibold))
                    .foregroundStyle(AppTheme.secondaryText)
                    .fixedSize()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(importing)
            .accessibilityLabel(AppString.renameProject.localized)
            .accessibilityValue(project.name)
            .accessibilityIdentifier("editor.renameProject")
            .editorPointerHelp(AppString.renameProject.rawValue)
    }

    func saveProjectName() {
        let name = projectNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != project.name else { return }
        finishMotionEditor(save: true)
        pushUndo()
        project.name = name
        persist()
    }

    var topBar: some View {
        HStack(spacing: 4) {
            Button {
                if compoundInternalGroup != nil { leaveCompoundWorkspace(); return }
                checkpointEditorCursor(force: true)
                checkpointTimelineZoom()
                finishMotionEditor(save:true,rebuild:false)
                // 실패한 편집 초안을 화면에 남겨 저장 공간 확보 후 재시도할 수 있게 합니다.
                if persist() { dismiss() }
                else { showEditorSnackbar(AppString.couldNotSaveProjectChangesCheckStorageAndRetry.rawValue, icon: "exclamationmark.triangle") }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: EditorPlatformUI.label(17), weight: .semibold)).frame(width: 44, height: 44)
            }.disabled(importing).accessibilityLabel(compoundInternalGroup == nil ? AppString.backToProjects.localized : AppString.back_2df068.localized)
                .editorPointerHelp(compoundInternalGroup == nil ? AppString.backToProjects.rawValue : AppString.back_2df068.rawValue)
            VStack(alignment: .leading, spacing: 3) {
                projectNameButton
                Button(motionDraft?.hasChanges == true ? AppString.editingKeyframes.localized : (library.indexSaveFailed || library.historySaveFailed ? AppString.saveFailedRetry.localized : AppString.autosaved.localized)) {
                    finishMotionEditor(save:true)
                    persist()
                }.disabled(motionDraft?.hasChanges == true || (!library.indexSaveFailed && !library.historySaveFailed))
                    .font(.system(size: 11))
                    .foregroundStyle(library.indexSaveFailed || library.historySaveFailed ? Color.red : AppTheme.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            workspaceHistoryButtons(buttonWidth: 44)
                .fixedSize(horizontal: true, vertical: false)
            Menu {
                #if targetEnvironment(macCatalyst)
                macWorkspaceLayoutMenu()
                #endif
                Menu(AppString.previewSettings.localized) {
                    Button {
                        previewProxiesEnabled.toggle()
                        if previewProxiesEnabled { preparePreviewProxies() }
                        else { refreshPreview() }
                    } label: {
                        Label(previewProxiesEnabled ? AppString.previewOriginals.localized : AppString.preparingProxyPreview.localized, systemImage: "film")
                    }.disabled(advancedTask != nil || audioBusy || importing || motionDraft != nil || overlayDraftMode || canvasMode || colorDraft != nil || transitionDraft != nil || effectDraft != nil || advancedVisualDraft != nil)
                    if previewProxiesEnabled {
                        Button { preparePreviewProxies() } label: {
                            Label(AppString.prepareProxiesAgain.localized, systemImage: "arrow.clockwise")
                        }.disabled(advancedTask != nil || audioBusy || importing || motionDraft != nil || overlayDraftMode || canvasMode || colorDraft != nil || transitionDraft != nil || effectDraft != nil || advancedVisualDraft != nil)
                    }
                }
                Button {
                    pausePlayback(); showEditorPreferences = true
                } label: {
                    Label(AppString.editingSettings.localized, systemImage: "gearshape")
                }.disabled(isTutorialPractice || overlayDraftMode || motionDraft != nil || previewObjectDraft != nil || audioBusy || importing)
                Button {
                    pausePlayback(); showEditingTemplates = true
                } label: {
                    Label(AppString.projectTemplate.localized, systemImage: "rectangle.stack")
                }.disabled(audioBusy || importing || project.clips.isEmpty || motionDraft != nil ||
                           mainClipTool == .speed || mainClipTool == .rotation)
                    .accessibilityIdentifier("editor.templates")
                #if FRAME_DEBUG_DIAGNOSTICS
                Button {
                    UIPasteboard.general.string = interactionMetrics.summary(project: project)
                    showEditorSnackbar(AppString.debugOnlyLabel.format(AppString.performanceMetricsCopied.localized), icon: "doc.on.doc")
                } label: { Label(AppString.debugOnlyLabel.format(AppString.copyEditingPerformanceLog.localized), systemImage: "gauge.with.dots.needle.50percent") }
                Button {
                    interactionMetrics.reset()
                    showEditorSnackbar(AppString.debugOnlyLabel.format(AppString.performanceMetricsReset.localized), icon: "arrow.counterclockwise")
                } label: { Label(AppString.debugOnlyLabel.format(AppString.resetEditingPerformanceLog.localized), systemImage: "arrow.counterclockwise") }
                #endif
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(AppString.moreProjectOptions.localized)
                .accessibilityIdentifier("editor.projectMenu")
                .editorPointerHelp(AppString.moreProjectOptions.rawValue)
            Button { finishMotionEditor(save:true, rebuild:false); guard motionDraft == nil else { return }; tutorialTip = nil; showExport = true; suspendPreviewForExport(); offerTutorialTip(.export) } label: {
                Group {
                    if horizontalSizeClass == .compact && !EditorPlatformUI.isDesktop {
                        Image(systemName: "arrow.up.right").font(.system(size: 16, weight: .bold)).frame(width: 44)
                    } else {
                        Label(AppString.export.localized, systemImage: "arrow.up.right").font(.system(size: EditorPlatformUI.label(12), weight: .bold))
                            .padding(.horizontal, 12)
                    }
                }.frame(minHeight: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.disabled(previewObjectDraft != nil).accessibilityLabel(AppString.export.localized).accessibilityIdentifier("editor.export")
                .keyboardShortcut(EditorShortcutHint.export.key, modifiers: EditorShortcutHint.export.modifiers)
                .editorPointerHelp(AppString.export.rawValue, shortcut: .export)
        }.buttonStyle(.plain).foregroundStyle(AppTheme.primaryText).padding(.horizontal, 8).padding(.vertical, 5)
            .background(AppTheme.surface)
    }


    #if targetEnvironment(macCatalyst)
    private func macWorkspaceLayoutMenu() -> some View {
        Menu {
            ForEach(MacWorkspaceLayoutPreference.allCases) { option in
                Button {
                    guard macCanEditTimeline, !compoundSelecting, !tutorialInteractionActive else { return }
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { macWorkspaceLayout = option }
                } label: {
                    if macWorkspaceLayout == option {
                        Label(option.title.localized, systemImage: "checkmark")
                    } else {
                        Text(option.title.localized)
                    }
                }.accessibilityIdentifier("editor.mac.layout." + option.rawValue)
            }
        } label: {
            Label(AppString.macWorkspaceLayout.localized, systemImage: "rectangle.split.3x1")
        }
        .disabled(!macCanEditTimeline || compoundSelecting || tutorialInteractionActive)
        .accessibilityIdentifier("editor.mac.layoutMenu")
    }
    #endif

    var textPalette: [String] { SharedTextColorSwatches.palette }
}

// 메타데이터 읽기의 수명은 편집 화면에 연결하되, SwiftUI의 큰 화면 타입에는
// 직접 .task를 붙이지 않습니다. 요청 변경/화면 제거 시 SwiftUI가 이전 작업을 취소합니다.
// SwiftUI 생명주기 제네릭 깊이 제한을 위해 별도 이벤트/task 호스트에 둡니다.
private struct EditorThumbnailResourceHost: View {
    @Binding var limited: Bool
    @Binding var memoryWarning: UUID?

    var body: some View {
        Color.clear.frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true)
            .task(id: memoryWarning) {
                guard let warning = memoryWarning else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if !Task.isCancelled, memoryWarning == warning { memoryWarning = nil }
            }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in
                limited = TimelineThumbnailPolicy.deviceLimited
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                limited = TimelineThumbnailPolicy.deviceLimited
            }
    }
}

private struct EditorTrackMetadataHost: View {
    let requestID: String?
    let load: @MainActor () async -> Void

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: requestID) {
                guard requestID != nil, !Task.isCancelled else { return }
                await load()
            }
    }
}

extension EditorView {
    // 다른 진입 경로로 미지원 시트가 열려도 빈 화면이나 번역 작업을 만들지 않습니다.
    var unavailableSubtitleTranslationSheet: some View {
        NavigationStack {
            ContentUnavailableView(AppString.subtitleTranslationUnavailable.localized, systemImage: "character.bubble",
                                   description: Text(FrameLocalization.text(SubtitleTranslationSupport.unavailableReason)))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppString.close.localized) { showSubtitleTranslation = false }
                    }
                }
        }
    }
}


extension EditorView {
    func recentIDs(_ scope: EditorRecentUsage.Scope) -> [String] {
        EditorRecentUsage.ids(scope, in: recentUsageData)
    }

    func rememberRecent(_ id: String, scope: EditorRecentUsage.Scope) {
        guard !isTutorialPractice else { return }
        EditorRecentUsage.remember(id, scope: scope)
    }
}

// 편집기 자체의 튜토리얼 상태 접근 및 동작은 EditorView와 함께 컴파일한다.
extension EditorView {
    var isTutorialPractice: Bool { tutorialPractice != nil }
    var tutorialStep: TutorialStep? { tutorialPractice?.current }
    // 편집기 화면 구성의 우선순위와 일치시키고, 시트의 앵커를 부모 화면과 섞지 않는다.
    var tutorialRoute: TutorialRoute {
        if showExport { return .export }
        if showCaptionLanguagePicker { return .caption }
        if let request = advancedTimeRequest { return request.action == .curve ? .curve : .covered }
        if p1Options != nil { return .p1Options }
        if showFullPreview || showEditorPreferences || showAddPicker || showMacAddImporter ||
            showMusicPicker || showBackgroundPicker || showStickerImporter || showTextFontBrowser ||
            showSubtitleImporter || showSubtitleExporter || showSubtitleTranslation || showSubtitleGroups ||
            showTimelineManager || showEditingTemplates || smartEditRequest != nil || smartEditPlan != nil ||
            mosaicTargetClip != nil || reframeKeyListClip != nil || stabilizationSettingsClip != nil ||
            multicamPreviewClip != nil || captionReview != nil || subjectTrackingReview != nil || speechGenerationItem != nil { return .covered }
        if mosaicWorkspace != nil || multicamCreation != nil || cropEditingClip != nil ||
            advancedProcessing != nil || transitionDraft != nil { return .other }
        if canvasMode { return .canvas }
        if textMode { return .textEditor }
        if stickerMode { return .sticker }
        if colorDraft != nil { return .color }
        if effectDraft != nil { return .effects }
        if audioMode { return audioTab == .home ? .audioHome : .audioOther }
        if motionDraft != nil { return compoundStaticChannel == nil && panZoomSettings == nil ? .motion : .other }
        if let adjustment = compoundAdjustment { return adjustment.isSpeed ? .compoundSpeed : .other }
        if advancedVisualDraft != nil { return advancedVisualTab == .speed ? .pipSpeed : .other }
        if contextualOption != nil || contextualMoreTrack != nil || showLayerManagementPanel ||
            audioTimelineTool != nil || compoundSelecting { return .other }
        if activeTool == .trim, selectedTrack == nil, selectedClipID != nil {
            if mainClipTool == .speed, mainClipSpeedDraft != nil { return .mainSpeed }
            if mainClipTool == .actions { return .mainActions }
            if mainClipTool != nil { return .other }
        }
        if activeTool == .text, selectedTrack == nil { return .textCreation }
        if activeTool == .videoLayer, selectedTrack == nil, inspectorOpen { return .layers }
        return .general
    }
    var tutorialTipScope: TutorialTipScope {
        TutorialTipScope(route: tutorialRoute, clip: selectedClipID, track: selectedTrack)
    }
    // 프리뷰 로딩/프로그램 seek는 화면 진입에 수반될 수 있으므로 팁을 폐기하지 않는다.
    var tutorialInteractionActive: Bool {
        timelineScrubActive || scrubStart != nil || timelineZoomGestureActive || trackClipGestureActive ||
        mainMoveGestureActive || timelineHeldClip != nil || timelinePanTrim != nil || trimDragClipID != nil ||
        clipDragID != nil || trackDrag != nil || trackRowDrag != nil || previewObjectMoveActive ||
        previewObjectTransformActive
    }
    var tutorialTip: TutorialTopic? {
        get { tutorialTipRequest?.topic(in: tutorialTipScope) }
        nonmutating set {
            tutorialTipRequest = newValue.flatMap { TutorialTipRequest(topic: $0, scope: tutorialTipScope) }
        }
    }
    func tutorialHighlights(_ command: EditorToolbarCommand) -> Bool {
        if let step = tutorialStep { return step.highlights(command) }
        switch tutorialTip {
        case .basic: return command == .video(.split)
        case .text: return command == .extra(.addText)
        case .layers: return command == .extra(.addPip)
        default: return false
        }
    }
    var tutorialHighlightsKeyEditor: Bool { tutorialStep == .keyMotion || tutorialTip == .motion }
    var tutorialHighlightsKeyframe: Bool {
        tutorialStep == .firstKey || tutorialStep == .secondKey
    }
    var tutorialHighlightsSpeedValue: Bool { tutorialTip == .video || tutorialStep == .speed }

    func advanceTutorialAfterSave(_ saved: Bool) {
        guard saved, var progress = tutorialPractice, progress.observeSave(project) else { return }
        updateTutorialProgress(progress)
    }

    func advanceTutorialAfterScrub(_ time: Double) {
        guard var progress = tutorialPractice, progress.observeScrub(at: time, project: project) else { return }
        updateTutorialProgress(progress)
    }

    private func updateTutorialProgress(_ progress: TutorialPracticeProgress) {
        tutorialPractice = progress
        tutorialGuideCollapsed = false
        if progress.complete { TutorialPreferences.mark(progress.lesson.id, key: TutorialPreferences.completed) }
        UIAccessibility.post(notification: .announcement,
            argument: progress.current?.instruction.localized ?? AppString.tutorialPracticeComplete.localized)
    }

    func advanceTutorialGesture(_ step: TutorialStep, changed: Bool) {
        guard var progress = tutorialPractice, progress.observeGesture(step, changed: changed) else { return }
        updateTutorialProgress(progress)
    }

    func offerTutorialTip(_ topic: TutorialTopic) {
        guard !isTutorialPractice, !wantsPlayback, !timelineScrubActive, scrubStart == nil,
              trackDrag == nil, timelineHeldClip == nil, timelinePanTrim == nil,
              TutorialPreferences.enabled(TutorialPreferences.tips),
              !TutorialPreferences.contains(topic.id, in: UserDefaults.standard.string(forKey: TutorialPreferences.seenTips) ?? ""),
              let request = TutorialTipRequest(topic: topic, scope: tutorialTipScope),
              tutorialTipRequest != request else { return }
        tutorialGuideCollapsed = false
        tutorialTipRequest = request
    }

    func tutorialActionTarget(_ key: String) -> Bool {
        if tutorialTip == .basic, key == AppString.split.rawValue { return true }
        switch tutorialStep {
        case .merge: return key == AppString.p1MultiSelect.rawValue || key == AppString.p1Merge.rawValue
        case .ungroup: return key == AppString.p1Ungroup.rawValue || key == AppString.more_6e50be.rawValue
        case .mosaic: return key == AppString.p1AutoMosaic.rawValue
        case .mosaicReview: return key == AppString.p1AutoMosaic.rawValue || key == AppString.p1MosaicSettings.rawValue
        case .reframe: return key == AppString.p1AutoReframe.rawValue
        case .stabilization: return key == AppString.p1Stabilization.rawValue
        case .interpolation: return key == AppString.p1FrameInterpolation.rawValue
        case .multicam: return key == AppString.p1Multicam.rawValue || key == AppString.p1MultiSelect.rawValue
        case .noise: return key == AppString.p1AINoise.rawValue || key == AppString.voiceNoise.rawValue
        default: return false
        }
    }

    @ViewBuilder func tutorialGuideOverlay(_ anchors: [TutorialTargetAnchor], surface: TutorialRoute? = nil) -> some View {
        let route = tutorialRoute
        let ownsSurface = surface.map { $0 == route } ?? (!route.isPresentedSeparately && route != .covered)
        if ownsSurface, !importing && advancedTask == nil && !audioBusy && !generatingCaptions && !textSoftwareKeyboardVisible,
           !tutorialInteractionActive,
           !wantsPlayback && !timelineScrubActive && scrubStart == nil && trackDrag == nil &&
           timelineHeldClip == nil && timelinePanTrim == nil && !previewObjectMoveActive && !previewObjectTransformActive,
           scenePhase == .active,
           let title = tutorialPractice?.lesson.title ?? (tutorialTip == .video ? AppString.speed : tutorialTip?.title) {
            let practice = tutorialPractice
            let instruction = practice.map { $0.current?.instruction ?? .tutorialPracticeComplete } ??
                (tutorialTip == .video ? AppString.tutorialStepSpeed : tutorialTip?.detail ?? title)
            let progress = practice.map { $0.complete ? AppString.tutorialCompleted.localized :
                AppString.tutorialStep.localized + " \($0.index + 1)/\($0.lesson.steps.count)" }
            TutorialGuideOverlay(anchors: anchors, title: title,
                instruction: instruction, progress: progress,
                gesture: practice?.current?.gesture ?? (tutorialTip == .video || tutorialTip == .timeline ? .drag : .tap),
                completed: practice?.complete == true,
                practicing: practice != nil, highlightEnabled: tutorialHighlightEnabled, collapsed: $tutorialGuideCollapsed) {
                    if practice != nil { dismiss() }
                    else if let topic = tutorialTip {
                        TutorialPreferences.mark(topic.id, key: TutorialPreferences.seenTips)
                        tutorialTip = nil
                    }
                }
                .onChange(of: tutorialTip, initial: true) { _, topic in
                    if practice == nil, let topic {
                        TutorialPreferences.mark(topic.id, key: TutorialPreferences.seenTips)
                    }
                }
        }
    }
}


struct EditorSnackbarBanner: View {
    let notice: EditorSnackbarNotice
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: notice.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
            Text(verbatim: notice.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(AppTheme.secondaryText.opacity(0.18), lineWidth: 1) }
        .shadow(color: .black.opacity(0.18), radius: 7, y: 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("editor.snackbar")
    }
}
