package com.jongseowon.frameeditor

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import android.content.Intent
import android.Manifest
import android.content.ContextWrapper
import android.content.pm.PackageManager
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Stop
import com.jongseowon.frameeditor.media.TextDictationController
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.platform.testTag
import com.jongseowon.frameeditor.model.TextOverlay
import com.jongseowon.frameeditor.model.ProjectSnapshot
import com.jongseowon.frameeditor.model.MainClipIndex
import com.jongseowon.frameeditor.model.removeMainClip
import com.jongseowon.frameeditor.data.OriginalVideoDeletion
import com.jongseowon.frameeditor.data.OriginalVideoDeletionRequest
import com.jongseowon.frameeditor.model.linkedSourceAudioSpans
import com.jongseowon.frameeditor.model.PreviewSeekQueue
import com.jongseowon.frameeditor.model.PreviewSeekPolicy
import com.jongseowon.frameeditor.model.PreviewProgressWatch
import com.jongseowon.frameeditor.model.poseAt
import com.jongseowon.frameeditor.model.withKey
import com.jongseowon.frameeditor.model.moveBy
import com.jongseowon.frameeditor.model.resizedFromCorner
import com.jongseowon.frameeditor.media.TextArtworkRenderer
import androidx.compose.foundation.Canvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.geometry.Rect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.media3.common.VideoSize
import kotlinx.coroutines.launch
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.unit.IntOffset
import kotlinx.coroutines.delay
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.ViewList
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Sort
import androidx.compose.material.icons.rounded.CenterFocusStrong
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.core.view.WindowCompat
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.PictureInPictureAlt
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.ViewSidebar
import androidx.compose.material.icons.rounded.ShowChart
import androidx.compose.material.icons.rounded.SwapHoriz
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Redo
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Undo
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ColorLens
import androidx.compose.material.icons.rounded.TextFields
import androidx.compose.material.icons.rounded.FormatAlignCenter
import androidx.compose.material.icons.rounded.Animation
import androidx.compose.material.icons.rounded.Diamond
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.LinkOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.FormatLineSpacing
import androidx.compose.material.icons.rounded.CropFree
import androidx.compose.material.icons.rounded.Layers
import androidx.compose.material.icons.rounded.Translate
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.runtime.mutableIntStateOf
import com.jongseowon.frameeditor.media.ExportProgress
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.transformer.CompositionPlayer
import com.jongseowon.frameeditor.media.createPreviewPlayer
import com.jongseowon.frameeditor.media.needsMultiplePreviewInputs
import com.jongseowon.frameeditor.media.ProjectComposition
import com.jongseowon.frameeditor.model.*
import androidx.media3.common.PlaybackException
import androidx.media3.ui.PlayerView
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.MediaRenderer
import com.jongseowon.frameeditor.media.ExportJobs
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import java.io.File
import java.util.Locale
import java.util.ArrayDeque
import kotlin.math.abs

// Apple Theme.swift adaptive color roles. Fixed media overlays remain white on black.
private val FrameDarkColors = darkColorScheme(
    background = Color(0xFF0E0D16), surface = Color(0xFF1A1826), surfaceVariant = Color(0xFF29263B),
    primary = Color(0xFFBAA8FF), onPrimary = Color(0xFF170D2E),
    onBackground = Color.White, onSurface = Color.White, onSurfaceVariant = Color(0xFF999EAB))
private val FrameLightColors = lightColorScheme(
    background = Color(0xFFF5F7FA), surface = Color.White, surfaceVariant = Color(0xFFE6EBF2),
    primary = Color(0xFF613DC4), onPrimary = Color.White,
    onBackground = Color(0xFF1A1C21), onSurface = Color(0xFF1A1C21), onSurfaceVariant = Color(0xFF5C6370))
private val Background: Color @Composable get() = MaterialTheme.colorScheme.background
private val SurfaceColor: Color @Composable get() = MaterialTheme.colorScheme.surface
private val Elevated: Color @Composable get() = MaterialTheme.colorScheme.surfaceVariant
private val Accent: Color @Composable get() = MaterialTheme.colorScheme.primary
private val AccentForeground: Color @Composable get() = MaterialTheme.colorScheme.onPrimary
private val MainText: Color @Composable get() = MaterialTheme.colorScheme.onSurface
private val SecondaryText: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant
private val HomeBackground: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFF121212) else Color(0xFFF5F5F5)
private val HomeSurface: Color @Composable get() = if (isSystemInDarkTheme()) Color(0xFF212121) else Color.White

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = android.graphics.Color.rgb(14, 13, 22)
        window.navigationBarColor = android.graphics.Color.rgb(14, 13, 22)
        window.decorView.systemUiVisibility = 0
        setContent {
            val dark = isSystemInDarkTheme()
            SideEffect {
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.isAppearanceLightStatusBars = !dark
                controller.isAppearanceLightNavigationBars = !dark
                val barColor = if (dark) android.graphics.Color.rgb(14, 13, 22) else android.graphics.Color.rgb(245, 247, 250)
                window.statusBarColor = barColor
                window.navigationBarColor = barColor
            }
            FrameApp()
        }
    }
}

@Composable
private fun FrameApp() {
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    val landscape = configuration.screenWidthDp > configuration.screenHeightDp
    val repository = remember { ProjectRepository(context) }
    val renderer = remember { MediaRenderer(context, repository) }
    val preferences = remember { context.getSharedPreferences("editor_preferences", android.content.Context.MODE_PRIVATE) }
    var clipTapOpensTools by remember { mutableStateOf(preferences.getBoolean("clipTapOpensTools", false)) }
    var showPreferences by remember { mutableStateOf(false) }
    var showToolOrder by remember { mutableStateOf(false) }
    var showPrivacy by remember { mutableStateOf(false) }
    var toolOrder by remember { mutableStateOf(AndroidToolOrder.decode(preferences.getString(AndroidToolOrder.PREFERENCE_KEY, null))) }
    var snapStrength by remember { mutableStateOf(runCatching { SnapStrength.valueOf(preferences.getString("keyframeSnap", "WEAK") ?: "WEAK") }.getOrDefault(SnapStrength.WEAK)) }
    val initialProjects = remember(repository) { runCatching { repository.projects() } }
    val projects = remember { mutableStateListOf<EditProject>().apply { addAll(initialProjects.getOrDefault(emptyList())) } }
    var current by remember { mutableStateOf<EditProject?>(null) }
    var error by remember { mutableStateOf<String?>(initialProjects.exceptionOrNull()?.let { editorFailure(context,it,R.string.l10n_project_list) }) }
    var exportFile by remember { mutableStateOf<File?>(null) }
    var exporting by remember { mutableStateOf(false) }
    var exportProgress by remember { mutableStateOf(ExportProgress()) }
    var exportResultSummary by remember { mutableStateOf<String?>(null) }
    var exportName by remember { mutableStateOf("FRAME.mp4") }
    var serviceResultId by remember { mutableStateOf<String?>(null) }
    var serviceExporting by remember { mutableStateOf(false) }
    var deleteOriginalsDefault by remember { mutableStateOf(preferences.getBoolean(OriginalVideoDeletion.PREFERENCE_KEY, false)) }
    var deleteOriginalsAfterExport by rememberSaveable { mutableStateOf(deleteOriginalsDefault) }
    var exportOriginals by remember { mutableStateOf<OriginalVideoDeletionRequest?>(null) }
    var pendingOriginalDeletion by remember { mutableStateOf<OriginalVideoDeletionRequest?>(null) }
    val notificationPermission=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()){ /* Service works even if notifications are denied. */ }
    LaunchedEffect(Unit){
        ExportJobs.recover(context.applicationContext)
        ExportJobs.state.collect{state->
            when(state){
                is ExportJobs.State.Running->{serviceExporting=true;exporting=true;exportProgress=state.progress}
                is ExportJobs.State.Complete->{
                    serviceExporting=false;exporting=false;serviceResultId=state.id
                    exportFile=state.file;exportName=state.name;exportProgress=state.progress
                    exportResultSummary=state.progress.summary?:context.getString(R.string.export_complete_title)
                    exportOriginals=state.projectId?.let { OriginalVideoDeletionRequest(it,state.originals) }
                }
                is ExportJobs.State.Failed->{serviceExporting=false;exporting=false;error=state.message;ExportJobs.acknowledge(context,state.id)}
                ExportJobs.State.Cancelled->{serviceExporting=false;exporting=false;ExportJobs.acknowledge(context)}
                ExportJobs.State.Idle->Unit
            }
        }
    }
    val screen = LocalView.current
    DisposableEffect(exporting, screen) {
        val previous = screen.keepScreenOn
        if (exporting) screen.keepScreenOn = true
        onDispose { screen.keepScreenOn = previous }
    }
    DisposableEffect(renderer) { onDispose { renderer.cancel() } }
    var renameProject by remember { mutableStateOf<EditProject?>(null) }
    var renameText by remember { mutableStateOf("") }
    var deleteProject by remember { mutableStateOf<EditProject?>(null) }
    val scope = rememberCoroutineScope()
    var importing by remember { mutableStateOf(false) }
    var showCreationRatio by rememberSaveable { mutableStateOf(false) }
    var pendingCreationRatio by rememberSaveable { mutableStateOf("source") }
    var savingExport by remember { mutableStateOf(false) }
    var pendingBackup by remember { mutableStateOf<EditProject?>(null) }
    var backupBusy by remember { mutableStateOf(false) }
    val backupPicker=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri ->
        val target=pendingBackup;pendingBackup=null
        if(uri!=null && target!=null && !backupBusy) {
            backupBusy=true
            scope.launch {
                try {
                    withContext(Dispatchers.IO) {
                        context.contentResolver.openOutputStream(uri)?.use { repository.writeBackup(target,it) } ?: error("Cannot open destination")
                    }
                    android.widget.Toast.makeText(context,R.string.parity_completion_backup_done,android.widget.Toast.LENGTH_SHORT).show()
                } catch(e:CancellationException) { throw e } catch(e:Exception) { error=editorFailure(context,e,R.string.l10n_backup_failed) }
                finally { backupBusy=false }
            }
        }
    }
    val restorePicker=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if(uri!=null && !backupBusy && current==null) {
            backupBusy=true
            scope.launch {
                try {
                    val restored=withContext(Dispatchers.IO) {
                        context.contentResolver.openInputStream(uri)?.use { repository.restoreBackup(it) } ?: error("Cannot open backup")
                    }
                    projects.add(0,restored)
                    android.widget.Toast.makeText(context,R.string.parity_completion_restore_done,android.widget.Toast.LENGTH_SHORT).show()
                } catch(e:CancellationException) { throw e } catch(e:Exception) { error=editorFailure(context,e,R.string.l10n_backup_failed) }
                finally { backupBusy=false }
            }
        }
    }
    var tutorialRevision by remember { mutableIntStateOf(0) }
    var showTutorialWelcome by remember { mutableStateOf(false) }
    var welcomeFromCenter by remember { mutableStateOf(false) }
    var showTutorialCenter by remember { mutableStateOf(false) }
    var showTutorialSettings by remember { mutableStateOf(false) }
    var settingsFromCenter by remember { mutableStateOf(false) }
    var practiceLoading by remember { mutableStateOf(false) }
    var practiceSandbox by remember { mutableStateOf<AndroidPracticeSandbox?>(null) }
    var practiceProject by remember { mutableStateOf<EditProject?>(null) }
    var practiceProgress by remember { mutableStateOf<AndroidTutorialProgress?>(null) }
    var tutorialTip by remember { mutableStateOf<AndroidTutorialTopic?>(null) }
    val showTutorialHome = remember(tutorialRevision) { preferences.getBoolean(AndroidTutorialPreferences.HOME, true) }
    val tutorialHighlights = remember(tutorialRevision) { preferences.getBoolean(AndroidTutorialPreferences.HIGHLIGHTS, true) }
    val tutorialTipsEnabled = remember(tutorialRevision) { preferences.getBoolean(AndroidTutorialPreferences.TIPS, true) }
    var seenTutorialTips by remember(tutorialRevision) { mutableStateOf(AndroidTutorialPreferences.ids(preferences, AndroidTutorialPreferences.SEEN_TIPS)) }
    val activeRepository = practiceSandbox?.repository ?: repository
    val practiceRenderer = remember(practiceSandbox) { practiceSandbox?.let { MediaRenderer(context, it.repository) } }
    val activeRenderer = practiceRenderer ?: renderer
    DisposableEffect(practiceSandbox, practiceRenderer) {
        val sandbox = practiceSandbox
        onDispose { practiceRenderer?.cancel(); sandbox?.close() }
    }
    fun finishPractice() {
        if (exporting || savingExport || importing) return
        practiceProject = null; practiceProgress = null; practiceSandbox = null
        showTutorialCenter = true
    }
    fun updateProgress(next: AndroidTutorialProgress) {
        if (next == practiceProgress) return
        practiceProgress = next
        if (next.complete) AndroidTutorialPreferences.mark(preferences, AndroidTutorialPreferences.COMPLETED, next.lesson.name)
    }
    fun offerTutorialTip(topic: AndroidTutorialTopic) {
        if (practiceSandbox != null || tutorialTip != null || !tutorialTipsEnabled) return
        if (topic.name in seenTutorialTips) return
        seenTutorialTips = seenTutorialTips + topic.name
        tutorialTip = topic
        AndroidTutorialPreferences.mark(preferences, AndroidTutorialPreferences.SEEN_TIPS, topic.name)
    }
    LaunchedEffect(tutorialTip) {
        val tip = tutorialTip ?: return@LaunchedEffect
        kotlinx.coroutines.delay(6500)
        if (tutorialTip == tip) tutorialTip = null
    }
    LaunchedEffect(tutorialRevision, current, showPreferences, showTutorialCenter, showTutorialSettings, practiceSandbox, importing, showCreationRatio) {
        if (current == null && practiceSandbox == null && !showPreferences && !showTutorialCenter &&
            !showTutorialSettings && !importing && !practiceLoading && !showCreationRatio &&
            preferences.getBoolean(AndroidTutorialPreferences.AUTO_INTRO, true) &&
            !preferences.getBoolean(AndroidTutorialPreferences.INTRO_SEEN, false)) {
            welcomeFromCenter = false; showTutorialWelcome = true
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        val creationRatio = pendingCreationRatio
        pendingCreationRatio = "source"
        if (uris.isNotEmpty() && !importing && practiceSandbox == null) {
            val existing = current
            importing = true
            scope.launch {
                try {
                    val updated = withContext(Dispatchers.IO) {
                        if (existing == null) repository.importProject(context, uris, creationRatio)
                        else existing.copy(clips = existing.clips + repository.importClips(context, existing.id, uris))
                    }
                    if (existing == null) projects.add(0, updated)
                    current = updated
                } catch (failure: CancellationException) { throw failure }
                catch (failure: Exception) { error = editorFailure(context,failure,R.string.l10n_media_import_failed) }
                finally { importing = false }
            }
        }
    }
    val exporterPicker = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("video/mp4")) { uri ->
        val source = exportFile
        if (uri != null && source != null && !savingExport) {
            savingExport = true
            scope.launch {
                try {
                    withContext(Dispatchers.IO) {
                        context.contentResolver.openOutputStream(uri)?.use { output -> source.inputStream().use { input -> input.copyTo(output) } }
                            ?: error(context.getString(R.string.l10n_destination_failed))
                    }
                    source.delete()
                    serviceResultId?.let{ExportJobs.acknowledge(context,it)};serviceResultId=null
                    exportFile = null
                    exportOriginals=exportOriginals?.copy(outputUri=uri.toString())
                    if(deleteOriginalsAfterExport) pendingOriginalDeletion=exportOriginals?.takeIf { it.sources.isNotEmpty() }
                } catch (failure: Exception) { error = editorFailure(context,failure,R.string.l10n_save_output_failed) }
                finally { savingExport = false }
            }
        }
    }

    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) FrameDarkColors else FrameLightColors) {
        Surface(Modifier.fillMaxSize().background(Background).safeDrawingPadding(), color = Background) {
            val editingProject = practiceProject ?: current
            val isPracticeEditor = practiceSandbox != null
            Column(Modifier.fillMaxSize()) {
                practiceProgress?.let { progress ->
                    AndroidPracticeBanner(progress, !exporting && !savingExport && !importing) { finishPractice() }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) {
            if (editingProject == null) HomeScreen(
                projects = projects,
                repository = repository,
                tutorialsVisible = showTutorialHome,
                onTutorials = { showTutorialCenter = true },
                onPreferences = { showPreferences = true },
                onCreate = { pendingCreationRatio = "source"; picker.launch(arrayOf("video/*", "image/*")) },
                onTemplate = { showCreationRatio = true },
                onOpen = { current = it },
                onRename = { renameProject = it; renameText = it.name },
                onDuplicate = { project ->
                    if (!importing && !backupBusy) {
                        importing = true
                        scope.launch {
                            try { val copy = withContext(Dispatchers.IO) { repository.duplicate(project) }; projects.add(0, copy) }
                            catch (e: CancellationException) { throw e }
                            catch (e: Exception) { error = editorFailure(context,e,R.string.l10n_copy_failed) }
                            finally { importing = false }
                        }
                    }
                },
                onDelete = { deleteProject = it },
                onBackup = { if(!backupBusy) { pendingBackup=it;backupPicker.launch(it.name+".frame.zip") } },
                onRestore = { if(!backupBusy)restorePicker.launch(arrayOf("application/zip","application/octet-stream","application/x-zip-compressed")) },
            ) else key(editingProject.id) { EditorScreen(
                initialProject = editingProject,
                repository = activeRepository,
                practiceProgress = practiceProgress,
                tutorialHighlights = tutorialHighlights,
                onPracticeSave = { project -> if (practiceSandbox?.project?.id == project.id) practiceProgress?.let { updateProgress(it.observeSave(project)) } },
                onPracticeScrub = { time, project -> if (practiceSandbox?.project?.id == project.id) practiceProgress?.let { updateProgress(it.observeScrub(time, project)) } },
                onTutorialTip = ::offerTutorialTip,
                landscape = landscape,
                clipTapOpensTools = clipTapOpensTools,
                snapStrength = snapStrength,
                toolOrder = toolOrder,
                exportSuspended = exporting,
                onPreferences = {
                    if (practiceSandbox != null) { settingsFromCenter = false; showTutorialSettings = true }
                    else showPreferences = true
                },
                onBack = {
                    if (isPracticeEditor) {
                        if (practiceSandbox?.project?.id == editingProject.id) finishPractice()
                    } else if (current?.id == editingProject.id) {
                        runCatching {
                            current?.let(repository::save)
                            repository.projects()
                        }.onSuccess { loaded -> projects.clear(); projects.addAll(loaded); current = null }
                            .onFailure { error = editorFailure(context,it,R.string.l10n_project_save_failed) }
                    }
                },
                onProjectChange = { updated ->
                    if (isPracticeEditor) {
                        if (practiceSandbox?.project?.id == updated.id) practiceProject = updated
                    } else if (current?.id == updated.id) current = updated
                },
                onExport = { project ->
                    if (project.clips.isEmpty()) { error = context.getString(R.string.l10n_empty_export); return@EditorScreen }
                    if(exporting||savingExport||exportFile!=null){error=context.getString(R.string.frame_export_pending);return@EditorScreen}
                    exportOriginals=null
                    pendingOriginalDeletion=null
                    deleteOriginalsAfterExport=deleteOriginalsDefault
                    if(!isPracticeEditor){
                        runCatching{ExportJobs.start(context,project)}.onSuccess{
                            exporting=true;serviceExporting=true;exportResultSummary=null;exportProgress=ExportProgress()
                            if(Build.VERSION.SDK_INT>=33&&context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=android.content.pm.PackageManager.PERMISSION_GRANTED&&
                                !preferences.getBoolean("export_notification_requested",false)){
                                preferences.edit().putBoolean("export_notification_requested",true).apply()
                                notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
                            }
                        }.onFailure{error=editorFailure(context,it,R.string.frame_export_failed)}
                        return@EditorScreen
                    }
                    exporting = true
                    exportResultSummary = null
                    exportProgress = ExportProgress()
                    val directory = File(context.cacheDir, "FRAME-Exports-v2")
                    directory.mkdirs()
                    val cutoff = System.currentTimeMillis() - 86_400_000L
                    directory.listFiles()?.filter { it.extension == "mp4" && it.lastModified() < cutoff }?.forEach { it.delete() }
                    val output = File(directory, "FRAME-${java.util.UUID.randomUUID()}.mp4")
                    runCatching { activeRenderer.export(project, output, { exportProgress = it }) { result ->
                        exporting = false
                        result.onSuccess {
                            exportFile = it
                            exportName = "${project.name}.mp4"
                            exportResultSummary = exportProgress.summary
                            if (exportResultSummary == null) exporterPicker.launch(exportName)
                        }
                            .onFailure { error = editorFailure(context,it,R.string.l10n_export_failed) }
                    } }.onFailure {
                        exporting = false
                        error = editorFailure(context,it,R.string.l10n_export_start_failed)
                    }
                },
                onImport = { if (practiceSandbox == null) picker.launch(arrayOf("video/*", "image/*")) },
                onError = { error = it },
            ) }
                    tutorialTip?.takeIf { editingProject != null && practiceSandbox == null }?.let { tip ->
                        Surface(Modifier.align(Alignment.TopCenter).padding(10.dp), shape = RoundedCornerShape(12.dp), tonalElevation = 6.dp) {
                            Row(Modifier.padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(tip.detail), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                                TextButton(onClick = { tutorialTip = null }) { Text(stringResource(R.string.tutorial_close)) }
                            }
                        }
                    }
                }
            }
        }
        if (showTutorialWelcome) AndroidTutorialWelcome {
            preferences.edit().putBoolean(AndroidTutorialPreferences.INTRO_SEEN, true).apply()
            showTutorialWelcome = false
            if (welcomeFromCenter) { welcomeFromCenter = false; showTutorialCenter = true }
        }
        if (showTutorialCenter) AndroidTutorialCenter(preferences, onClose = { showTutorialCenter = false },
            onWelcome = { showTutorialCenter = false; welcomeFromCenter = true; showTutorialWelcome = true },
            onSettings = { showTutorialCenter = false; settingsFromCenter = true; showTutorialSettings = true },
            onPractice = { lesson ->
                if (!practiceLoading && !exporting && !importing) {
                    showTutorialCenter = false; practiceLoading = true; tutorialTip = null
                    scope.launch {
                        try {
                            val sandbox = withContext(Dispatchers.IO) { AndroidPracticeSandbox.prepare(context) }
                            practiceSandbox = sandbox; practiceProject = sandbox.project
                            practiceProgress = AndroidTutorialProgress(lesson)
                        } catch (failure: Exception) {
                            error = context.getString(R.string.tutorial_practice_error)
                            showTutorialCenter = true
                        } finally { practiceLoading = false }
                    }
                }
            })
        if (showTutorialSettings) AndroidTutorialSettings(preferences, onChanged = {
            tutorialRevision++
            if (!preferences.getBoolean(AndroidTutorialPreferences.TIPS, true)) tutorialTip = null
        }, onClose = {
            showTutorialSettings = false
            if (settingsFromCenter) { settingsFromCenter = false; showTutorialCenter = true }
            else if (practiceSandbox == null) showPreferences = true
        })
        if (practiceLoading) AlertDialog(onDismissRequest = {}, title = { Text(stringResource(R.string.tutorial_practice)) },
            text = { CircularProgressIndicator() }, confirmButton = {})
        if (showCreationRatio) CreationRatioWorkspace(onClose = { showCreationRatio = false }, onChoose = { ratio ->
            pendingCreationRatio = ratio
            showCreationRatio = false
            picker.launch(arrayOf("video/*", "image/*"))
        })
        if (showPreferences) AndroidEditorWorkspace(
            onDismissRequest = { showPreferences = false }, title = { Text(stringResource(R.string.android_shared_ui_040)) },
            text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.parity_ui_clip_tools), modifier = Modifier.weight(1f))
                    androidx.compose.material3.Switch(checked = clipTapOpensTools, onCheckedChange = {
                        clipTapOpensTools = it
                        preferences.edit().putBoolean("clipTapOpensTools", it).apply()
                    })
                }
                Text(stringResource(R.string.parity_ui_clip_tools_hint), color = SecondaryText, fontSize = 12.sp)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.frame_original_delete_default), modifier = Modifier.weight(1f))
                    androidx.compose.material3.Switch(checked = deleteOriginalsDefault, onCheckedChange = {
                        deleteOriginalsDefault = it
                        preferences.edit().putBoolean(OriginalVideoDeletion.PREFERENCE_KEY, it).apply()
                    })
                }
                TextButton(onClick = { showPreferences = false; showToolOrder = true }) {
                    Text(context.getString(R.string.tool_order_title))
                }
                TextButton(onClick = { showPreferences = false; showTutorialCenter = true }) { Text(stringResource(R.string.tutorial_title)) }
                TextButton(onClick = { showPreferences = false; settingsFromCenter = false; showTutorialSettings = true }) { Text(stringResource(R.string.tutorial_settings)) }
                TextButton(onClick = { showPreferences = false; showPrivacy = true }) { Text(stringResource(R.string.frame_privacy_title)) }
                Text(stringResource(R.string.parity_ui_snap))
                Row(Modifier.horizontalScroll(rememberScrollState())) { SnapStrength.entries.forEach { strength ->
                    androidx.compose.material3.FilterChip(selected = snapStrength == strength, onClick = { snapStrength = strength; preferences.edit().putString("keyframeSnap", strength.name).apply() }, label = { Text(stringResource(when(strength) { SnapStrength.OFF -> R.string.parity_ui_off; SnapStrength.WEAK -> R.string.parity_ui_weak; SnapStrength.NORMAL -> R.string.parity_ui_normal; SnapStrength.STRONG -> R.string.parity_ui_strong })) })
                } }
            } }, confirmButton = { TextButton(onClick = { showPreferences = false }) { Text(stringResource(R.string.android_shared_ui_027)) } },
        )
        if (showPrivacy) AndroidEditorWorkspace(onDismissRequest = { showPrivacy = false; showPreferences = true },
            title = { Text(stringResource(R.string.frame_privacy_title)) },
            text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.frame_privacy_body)); Text("FRAME "+BuildConfig.VERSION_NAME, color=SecondaryText)
            } }, confirmButton = { TextButton(onClick = { showPrivacy = false; showPreferences = true }) { Text(stringResource(R.string.android_shared_ui_027)) } })
        if (showToolOrder) AndroidToolOrderDialog(toolOrder, onChange = { order ->
            toolOrder = order
            preferences.edit().putString(AndroidToolOrder.PREFERENCE_KEY, order.encode()).apply()
        }, onClose = { showToolOrder = false; showPreferences = true })
        if (importing || savingExport) AlertDialog(onDismissRequest = {}, title = { Text(stringResource(if(importing) R.string.l10n_import_media else R.string.l10n_saving_video)) },
            text = { CircularProgressIndicator(color = Accent) }, confirmButton = {})
        if (exporting) AlertDialog(
            onDismissRequest = {},
            title = { Text(stringResource(R.string.l10n_export_mp4)) },
            text = { Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val fraction = exportProgress.fraction
                if (fraction == null) {
                    CircularProgressIndicator(color = Accent)
                    Text(stringResource(R.string.l10n_preparing_encoder))
                } else {
                    CircularProgressIndicator(progress = { fraction }, color = Accent)
                    Text(String.format(Locale.getDefault(), "%.1f%%", fraction * 100))
                }
                Text(stringResource(R.string.l10n_elapsed,exportProgress.elapsedSeconds.toLong(),android.text.format.Formatter.formatFileSize(context,exportProgress.bytes)), fontSize = 12.sp)
                if (BuildConfig.DEBUG && exportProgress.peakPssBytes > 0) {
                    val peak = context.getString(R.string.export_peak_pss, android.text.format.Formatter.formatFileSize(context, exportProgress.peakPssBytes))
                    Text(context.getString(R.string.export_debug_only_label, peak), fontSize = 12.sp)
                }
                if (exportProgress.waiting) Text(stringResource(R.string.l10n_export_wait), fontSize = 12.sp)
                Text(stringResource(if(serviceExporting)R.string.frame_export_background_hint else R.string.android_shared_ui_003), fontSize = 11.sp, color = SecondaryText)
            } },
            confirmButton = { TextButton(onClick = { if(serviceExporting)runCatching{ExportJobs.cancel(context)}.onFailure{error=editorFailure(context,it,R.string.frame_export_failed)} else { activeRenderer.cancel(); exporting = false } }) { Text(stringResource(R.string.android_shared_ui_035)) } },
        )
        if (!exporting && !savingExport && pendingOriginalDeletion==null) exportResultSummary?.let { summary ->
            val diagnostics = if (BuildConfig.DEBUG) exportProgress.diagnosticsSummary else null
            AlertDialog(onDismissRequest = { if (exportFile == null) { exportResultSummary = null; exportOriginals = null } },
                title = { Text(context.getString(R.string.export_complete_title)) },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(summary)
                        if (exportOriginals?.sources?.isNotEmpty() == true) {
                            if (exportFile != null) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    androidx.compose.material3.Checkbox(checked = deleteOriginalsAfterExport, onCheckedChange = { deleteOriginalsAfterExport = it })
                                    Text(stringResource(R.string.frame_original_delete_also))
                                }
                            } else {
                                TextButton(onClick = { pendingOriginalDeletion = exportOriginals }) {
                                    Text(stringResource(R.string.frame_original_delete_also))
                                }
                            }
                            Text(stringResource(R.string.frame_original_delete_warning), fontSize = 12.sp)
                        }
                        if (diagnostics != null) {
                            Text(context.getString(R.string.export_debug_only_label, context.getString(R.string.export_measurements_title)))
                            Text(diagnostics, fontSize = 12.sp)
                            TextButton(onClick = {
                                val clipboard = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                                clipboard.setPrimaryClip(android.content.ClipData.newPlainText(
                                    context.getString(R.string.export_measurements_title), "$summary\n$diagnostics"))
                            }) {
                                Text(context.getString(R.string.export_debug_only_label, context.getString(R.string.export_copy_measurements)))
                            }
                        }
                    }
                },
                confirmButton = { TextButton(onClick = {
                    if (exportFile != null) exporterPicker.launch(exportName) else { exportResultSummary = null; exportOriginals = null }
                }) { Text(stringResource(if(exportFile!=null) R.string.l10n_save_video else R.string.l10n_done)) } },
                dismissButton = { Row {
                    if (exportFile != null) TextButton(onClick = {
                        exportFile?.delete(); serviceResultId?.let{ExportJobs.acknowledge(context,it)};serviceResultId=null; exportFile = null; exportResultSummary = null; exportOriginals = null
                    }) { Text(stringResource(R.string.l10n_discard)) }
                } })
        }
        pendingOriginalDeletion?.let { request ->
            OriginalVideoDeletionDialog(repository, request, onFinished = { deleted ->
                pendingOriginalDeletion = null
                if (deleted) exportOriginals = null
            }, onError = { error = it })
        }
        if (backupBusy) AlertDialog(onDismissRequest={},title={Text(stringResource(R.string.parity_completion_backup_busy))},text={LinearProgressIndicator(Modifier.fillMaxWidth())},confirmButton={})
    error?.let { message -> AlertDialog(onDismissRequest = { error = null }, title = { Text(stringResource(R.string.android_shared_ui_008)) }, text = { Text(message) }, confirmButton = { TextButton(onClick = { error = null }) { Text(stringResource(R.string.android_shared_ui_049)) } }) }
        renameProject?.let { project -> AlertDialog(
            onDismissRequest = { renameProject = null }, title = { Text(stringResource(R.string.android_shared_ui_044)) },
            text = { androidx.compose.material3.OutlinedTextField(value = renameText, onValueChange = { renameText = it }, singleLine = true, label = { Text(stringResource(R.string.android_shared_ui_043)) }) },
            confirmButton = { TextButton(onClick = { runCatching { repository.rename(project, renameText); repository.projects() }.onSuccess { loaded -> projects.clear(); projects.addAll(loaded); renameProject = null }.onFailure { renameProject = null; error = editorFailure(context,it,R.string.l10n_rename_failed) } }) { Text(stringResource(R.string.android_shared_ui_031)) } },
            dismissButton = { TextButton(onClick = { renameProject = null }) { Text(stringResource(R.string.android_shared_ui_035)) } },
        ) }
        deleteProject?.let { project -> AlertDialog(
            onDismissRequest = { deleteProject = null }, title = { Text(stringResource(R.string.android_shared_ui_042)) },
            text = { Text(stringResource(R.string.l10n_delete_project_notice)) },
            confirmButton = { TextButton(onClick = { runCatching { repository.delete(project) }.onSuccess { preferences.edit().remove("cursor.${project.id}").apply(); projects.removeAll { it.id == project.id }; deleteProject = null }.onFailure { deleteProject = null; error = editorFailure(context,it,R.string.l10n_delete_failed) } }) { Text(stringResource(R.string.android_shared_ui_015)) } },
            dismissButton = { TextButton(onClick = { deleteProject = null }) { Text(stringResource(R.string.android_shared_ui_035)) } },
        ) }
    }
}

@Composable
private fun HomeScreen(
    projects: List<EditProject>, repository: ProjectRepository, tutorialsVisible: Boolean, onTutorials: () -> Unit,
    onPreferences: () -> Unit, onCreate: () -> Unit, onTemplate: () -> Unit, onOpen: (EditProject) -> Unit,
    onRename: (EditProject) -> Unit, onDuplicate: (EditProject) -> Unit, onDelete: (EditProject) -> Unit,
    onBackup: (EditProject) -> Unit, onRestore: () -> Unit,
) {
    var query by remember { mutableStateOf("") }
    var newestFirst by remember { mutableStateOf(true) }
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences("editor_preferences", android.content.Context.MODE_PRIVATE) }
    var listLayout by remember { mutableStateOf(prefs.getBoolean("homeListLayout", false)) }
    val configuration = LocalConfiguration.current
    val list = listLayout || configuration.screenWidthDp < 340 || configuration.fontScale >= 1.5f
    val columns = (configuration.screenWidthDp / 185).coerceIn(2, 5)
    val shown = projects.filter { it.name.contains(query, true) }.let {
        if (newestFirst) it.sortedByDescending(EditProject::modifiedAt) else it.sortedBy { p -> p.name.lowercase(Locale.ROOT) }
    }
    Column(Modifier.fillMaxSize().background(HomeBackground), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 1100.dp).fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Rounded.CenterFocusStrong, null, tint = Accent, modifier = Modifier.size(26.dp))
                Text("FRAME", color = MainText, fontSize = 28.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                IconButton(onClick = onPreferences, modifier = Modifier.size(44.dp)) {
                    Icon(Icons.Rounded.Settings, stringResource(R.string.home_settings), tint = MainText)
                }
            }
            if (configuration.fontScale >= 1.5f) {
                HomeActionTile(Modifier.fillMaxWidth(), stringResource(R.string.home_new), Icons.Rounded.Add, true, onCreate)
                HomeActionTile(Modifier.fillMaxWidth(), stringResource(R.string.parity_ui_ratio_template), Icons.Rounded.GridView, false, onTemplate)
            } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                HomeActionTile(Modifier.weight(1f), stringResource(R.string.home_new), Icons.Rounded.Add, true, onCreate)
                HomeActionTile(Modifier.weight(1f), stringResource(R.string.parity_ui_ratio_template), Icons.Rounded.GridView, false, onTemplate)
            }
        }
        LazyColumn(Modifier.weight(1f).widthIn(max = 1100.dp).fillMaxWidth().padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp)) {
            if (query.isBlank()) projects.maxByOrNull { it.modifiedAt }?.let { recent ->
                item(key = "recent:" + recent.id) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(stringResource(R.string.parity_ui_continue_editing), color = MainText, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                        Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(HomeSurface)
                            .clickable { onOpen(recent) }.padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            ProjectCover(recent, repository, Modifier.fillMaxWidth().aspectRatio(2f))
                            Text(recent.name, color = MainText, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.home_recent), color = MainText, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    if (projects.isNotEmpty()) {
                        IconButton(onClick = { newestFirst = !newestFirst }, modifier = Modifier.size(44.dp)) {
                            Icon(Icons.Rounded.Sort, stringResource(if (newestFirst) R.string.home_newest else R.string.home_name_order), tint = SecondaryText)
                        }
                        IconButton(onClick = { listLayout = !listLayout; prefs.edit().putBoolean("homeListLayout", listLayout).apply() },
                            enabled = configuration.screenWidthDp >= 340 && configuration.fontScale < 1.5f, modifier = Modifier.size(44.dp)) {
                            Icon(if (list) Icons.Rounded.ViewList else Icons.Rounded.GridView, stringResource(R.string.home_recent), tint = SecondaryText)
                        }
                    }
                }
            }
            if (projects.isNotEmpty()) item {
                androidx.compose.material3.OutlinedTextField(value = query, onValueChange = { query = it },
                    modifier = Modifier.fillMaxWidth(), singleLine = true, shape = RoundedCornerShape(10.dp),
                    leadingIcon = { Icon(Icons.Rounded.Search, null, tint = SecondaryText) },
                    placeholder = { Text(stringResource(R.string.home_search), fontSize = 14.sp) })
            }
            if (projects.isEmpty()) item {
                Column(Modifier.fillMaxWidth().padding(vertical = 32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    Icon(Icons.Rounded.Movie, null, tint = SecondaryText, modifier = Modifier.size(44.dp))
                    Text(stringResource(R.string.home_empty), color = MainText, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    Text(stringResource(R.string.home_empty_hint), color = SecondaryText, fontSize = 14.sp, textAlign = TextAlign.Center)
                    TextButton(onClick = onCreate) { Text(stringResource(R.string.home_choose_video), color = Accent) }
                }
            } else if (shown.isEmpty()) item { Text(stringResource(R.string.home_no_results), Modifier.fillMaxWidth().padding(vertical = 24.dp), color = SecondaryText) }
            else if (list) items(shown, key = { "list:" + it.id }) { project ->
                ProjectCard(project, repository, true, onClick = { onOpen(project) }, onRename = { onRename(project) }, onDuplicate = { onDuplicate(project) }, onDelete = { onDelete(project) }, onBackup = { onBackup(project) })
            } else items(shown.chunked(columns), key = { row -> "grid:" + row.first().id }) { row ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    row.forEach { project ->
                        key(project.id) {
                            Box(Modifier.weight(1f)) {
                                ProjectCard(project, repository, false, onClick = { onOpen(project) }, onRename = { onRename(project) }, onDuplicate = { onDuplicate(project) }, onDelete = { onDelete(project) }, onBackup = { onBackup(project) })
                            }
                        }
                    }
                    repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
            item { TextButton(onClick=onRestore, modifier=Modifier.fillMaxWidth().heightIn(min=44.dp)) { Text(stringResource(R.string.parity_completion_restore)) } }
            if (tutorialsVisible) item {
                HorizontalDivider(color = Elevated)
                TextButton(onClick = onTutorials, modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp)) { Text(stringResource(R.string.tutorial_title), color = SecondaryText) }
            }
            item { Spacer(Modifier.height(30.dp)) }
        }
    }
}

@Composable
private fun HomeActionTile(modifier: Modifier, title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, primary: Boolean, action: () -> Unit) {
    val foreground = if (primary) AccentForeground else MainText
    Column(modifier.clip(RoundedCornerShape(12.dp)).background(if (primary) Accent else HomeSurface)
        .clickable(onClick = action).heightIn(min = 104.dp).padding(14.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(icon, null, tint = foreground, modifier = Modifier.size(28.dp))
        Text(title, color = foreground, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
internal fun CreationRatioWorkspace(onClose: () -> Unit, onChoose: (String) -> Unit) {
    var ratio by rememberSaveable { mutableStateOf("source") }
    AndroidEditorWorkspace(onDismissRequest = onClose, title = { Text(stringResource(R.string.parity_ui_ratio_template)) },
        text = {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ProjectCanvasRatios.choices.entries.chunked(2).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEach { (id, value) ->
                            androidx.compose.material3.OutlinedCard(onClick = { ratio = id }, modifier = Modifier.weight(1f),
                                border = androidx.compose.foundation.BorderStroke(1.dp, if (ratio == id) Accent else Elevated)) {
                                Column(Modifier.fillMaxWidth().padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                    Box(Modifier.height(64.dp), contentAlignment = Alignment.Center) {
                                        val aspect = (value ?: 16.0 / 9).toFloat()
                                        Box(Modifier.width((54f * minOf(aspect, 1f)).dp).height((54f / maxOf(aspect, 1f)).dp)
                                            .border(2.dp, if (ratio == id) Accent else SecondaryText, RoundedCornerShape(4.dp)))
                                    }
                                    Text(if (id == "source") stringResource(R.string.parity_original) else id, color = MainText)
                                }
                            }
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }, confirmButton = { TextButton(onClick = { onChoose(ratio) }) { Text(stringResource(R.string.tutorial_next)) } },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.android_shared_ui_035)) } })
}

@Composable
private fun ProjectCover(project: EditProject, repository: ProjectRepository, modifier: Modifier) {
    val clip = project.clips.firstOrNull()
    Box(modifier.clip(RoundedCornerShape(8.dp)).background(HomeSurface)) {
        if (clip != null) {
            val media = repository.mediaFile(project, clip)
            val times = remember(clip.start) { listOf((clip.start * 1_000_000).toLong().coerceAtLeast(0L)) }
            val frame = clipThumbnails(media, times, clip.isImage)[times.first()]
            ClipThumbnail(frame, Modifier.fillMaxSize(), clip.appearance.pose.rotation, clip.appearance.mirror)
        } else Icon(Icons.Rounded.Movie, null, tint = Accent, modifier = Modifier.align(Alignment.Center).size(28.dp))
        Text(project.duration.timeLabel(), Modifier.align(Alignment.BottomEnd).padding(6.dp)
            .clip(CircleShape).background(Color.Black.copy(alpha = .58f)).padding(6.dp),
            color = Color.White, fontSize = 11.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

@Composable
private fun ProjectCard(project: EditProject, repository: ProjectRepository, list: Boolean, onClick: () -> Unit, onRename: () -> Unit, onDuplicate: () -> Unit, onDelete: () -> Unit, onBackup: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val info: @Composable (Modifier) -> Unit = { modifier ->
        Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(project.name, color = MainText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = if (list) 2 else 1, overflow = TextOverflow.Ellipsis)
            Text(pluralStringResource(R.plurals.home_clip_count, project.clips.size, project.clips.size, project.duration.timeLabel()), color = SecondaryText, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(project.modifiedAt.take(10), color = SecondaryText, fontSize = 11.sp)
        }
    }
    val options: @Composable () -> Unit = {
        Box {
            IconButton(onClick = { menu = true }, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Rounded.MoreHoriz, stringResource(R.string.home_project_menu, project.name), tint = SecondaryText)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(stringResource(R.string.home_rename)) }, onClick = { menu = false; onRename() })
                DropdownMenuItem(text = { Text(stringResource(R.string.home_duplicate)) }, onClick = { menu = false; onDuplicate() })
                DropdownMenuItem(text={Text(stringResource(R.string.parity_completion_backup))},onClick={menu=false;onBackup()})
                HorizontalDivider()
                DropdownMenuItem(text = { Text(stringResource(R.string.home_delete), color = MaterialTheme.colorScheme.error) }, onClick = { menu = false; onDelete() })
            }
        }
    }
    if (list) Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(HomeSurface).clickable(onClick = onClick).padding(10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        ProjectCover(project, repository, Modifier.width(104.dp).aspectRatio(16f/9))
        info(Modifier.weight(1f))
        options()
    } else Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(HomeSurface).clickable(onClick = onClick).padding(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        ProjectCover(project, repository, Modifier.fillMaxWidth().aspectRatio(16f/9))
        Row(verticalAlignment = Alignment.CenterVertically) { info(Modifier.weight(1f)); options() }
    }
}

@Composable
internal fun EditorScreen(
    initialProject: EditProject,
    repository: ProjectRepository,
    landscape: Boolean,
    clipTapOpensTools: Boolean,
    snapStrength: SnapStrength,
    toolOrder: AndroidToolOrder,
    practiceProgress: AndroidTutorialProgress?,
    tutorialHighlights: Boolean,
    onPracticeSave: (EditProject) -> Unit,
    onPracticeScrub: (Double, EditProject) -> Unit,
    onTutorialTip: (AndroidTutorialTopic) -> Unit,
    exportSuspended: Boolean,
    onPreferences: () -> Unit,
    onBack: () -> Unit,
    onProjectChange: (EditProject) -> Unit,
    onExport: (EditProject) -> Unit,
    onImport: () -> Unit,
    onError: (String) -> Unit,
) {
    val context = LocalContext.current
    var project by remember(initialProject.id) { mutableStateOf(initialProject) }
    val cursorPreferences = remember { context.getSharedPreferences("editor_preferences", android.content.Context.MODE_PRIVATE) }
    val cursorKey = "cursor.${initialProject.id}"
    val restoredTime = remember(initialProject.id) {
        if (practiceProgress != null) 0f else cursorPreferences.getFloat(cursorKey, 0f).takeIf { it.isFinite() }?.coerceIn(0f, initialProject.duration.toFloat()) ?: 0f
    }
    val restoredClip = remember(initialProject.id) {
        var offset = 0.0
        initialProject.clips.firstOrNull { clip ->
            offset += clip.duration
            restoredTime.toDouble() < offset
        } ?: initialProject.clips.lastOrNull()
    }
    var selectedId by remember(initialProject.id) { mutableStateOf<String?>(null) }
    var selectedTrackId by remember(initialProject.id) { mutableStateOf<String?>(null) }
    var requestAudioTab by remember { mutableIntStateOf(0) }
    var requestExport by remember { mutableStateOf(false) }
    var requestAudio by remember { mutableStateOf<String?>(null) }
    var requestPip by remember { mutableStateOf<String?>(null) }
    var requestPipTool by remember { mutableStateOf(AndroidToolbarTool.ADJUST) }
    var requestDrawing by remember { mutableStateOf<String?>(null) }
    var requestSticker by remember{mutableStateOf<String?>(null)}
    var requestSubtitleAction by remember{mutableStateOf<Pair<String,String>?>(null)}
    var requestMotion by remember { mutableStateOf(false) }
    var requestTransition by remember { mutableStateOf<String?>(null) }
    var requestProxy by remember { mutableStateOf(false) }
    var showProjectTemplate by remember { mutableStateOf(false) }
    var showTrackManager by remember{mutableStateOf(false)}
    var trimPreview by remember{mutableStateOf<TrimPreviewFrame?>(null)}
    var collapsedGroups by rememberSaveable { mutableStateOf(arrayListOf<String>()) }
    var fitZoom by remember { mutableFloatStateOf(1f) }
    var editorNotice by remember { mutableStateOf<Pair<Long,String>?>(null) }
    val undoNotice=stringResource(R.string.frame_history_undo)
    val redoNotice=stringResource(R.string.frame_history_redo)
    LaunchedEffect(editorNotice) { if(editorNotice!=null) { delay(1800); editorNotice=null } }
    var laneDensity by rememberSaveable { mutableIntStateOf(1) }
    var waveformVisible by rememberSaveable { mutableStateOf(true) }
    var previewFraction by rememberSaveable { mutableFloatStateOf(.40f) }
    var activeTool by remember(initialProject.id) { mutableStateOf("") }
    var textDialog by remember { mutableStateOf(false) }
    var textDraft by remember { mutableStateOf("") }
    var saveTextPosition by remember{mutableStateOf(false)}
    var applyTextPositionToAll by remember{mutableStateOf(false)}
    var draftOverlay by remember { mutableStateOf<TextOverlay?>(null) }
    var textTab by remember { mutableStateOf("입력") }
    val fontScope=rememberCoroutineScope()
    var fontBusy by remember{mutableStateOf(false)}
    val fontPicker=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        val target=draftOverlay?.id
        if(uri!=null&&target!=null&&!fontBusy){
            val base=project
            fontBusy=true
            fontScope.launch{
                val output=repository.assetFile(base,"font_"+java.util.UUID.randomUUID()+".font")
                var keep=false
                try{
                    withContext(Dispatchers.IO){
                        context.contentResolver.openInputStream(uri)?.use{input->
                            output.parentFile?.mkdirs()
                            output.outputStream().use{out->
                                val bytes=ByteArray(8192);var total=0
                                while(true){
                                    val count=input.read(bytes);if(count<0)break
                                    total+=count;require(total<=16*1024*1024){"Font file too large"}
                                    out.write(bytes,0,count)
                                }
                            }
                        }?:error("Cannot read font")
                        val magic=ByteArray(4)
                        java.io.DataInputStream(output.inputStream()).use{it.readFully(magic)}
                        require(magic.contentEquals(byteArrayOf(0,1,0,0))||magic.contentEquals("OTTO".toByteArray())||magic.contentEquals("ttcf".toByteArray())){"Unsupported font format"}
                        android.graphics.Typeface.createFromFile(output)
                    }
                    if(textDialog&&draftOverlay?.id==target&&project.id==base.id){
                        draftOverlay=draftOverlay?.copy(font="asset:"+output.name)
                        keep=true
                    }
                }catch(e:CancellationException){throw e}catch(e:Exception){onError(editorFailure(context,e,R.string.frame_font_invalid))}
                finally{if(!keep)output.delete();fontBusy=false}
            }
        }
    }
    val dictation = remember(initialProject.id) { TextDictationController(context) }
    var dictationLanguage by remember { mutableStateOf(cursorPreferences.getString("editor.dictation.language", "").orEmpty()) }
    var dictationError by remember { mutableStateOf<String?>(null) }
    var pendingDictationTarget by remember { mutableStateOf<String?>(null) }
    var showDictationLanguages by remember { mutableStateOf(false) }
    var showOverlayTracking by remember { mutableStateOf(false) }
    var dictationLanguageSearch by remember { mutableStateOf("") }
    val draftUndo = remember { mutableStateListOf<TextOverlay>() }
    val draftRedo = remember { mutableStateListOf<TextOverlay>() }
    var keyAdjustmentStart by remember { mutableStateOf<TextOverlay?>(null) }
    var animationTab by remember { mutableStateOf("인") }
    var animationPreviewSeconds by remember { mutableFloatStateOf(0f) }
    var animationPreviewRevision by remember { mutableStateOf(0) }
    var detailOwnsPreview by remember(initialProject.id) { mutableStateOf(false) }
    val previewSuspended=exportSuspended||detailOwnsPreview
    var showPause by remember { mutableStateOf(false) }
    var isPlaying by remember { mutableStateOf(false) }
    var playhead by remember(initialProject.id) { mutableFloatStateOf(restoredTime) }
    var zoom by remember { mutableFloatStateOf(1f) }
    val undoStack = remember(initialProject.id) { ArrayDeque<ProjectSnapshot>() }
    val redoStack = remember(initialProject.id) { ArrayDeque<ProjectSnapshot>() }
    LaunchedEffect(initialProject.id) {
        val history = repository.history(initialProject.id)
        undoStack.clear(); undoStack.addAll(history.undo.takeLast(50))
        redoStack.clear(); redoStack.addAll(history.redo.takeLast(50))
    }
    val multiplePreviewInputs = remember(project.clips,project.videoLayers) { needsMultiplePreviewInputs(project) }
    // CompositionPlayer is recreated for EOS replay; a stale EOS callback from the
    // previous composition must not cancel the new playback request.
    var playerRevision by remember(initialProject.id) { mutableIntStateOf(0) }
    var restartAt by remember(initialProject.id) { mutableStateOf<Double?>(null) }
    var rebuildAt by remember(initialProject.id) { mutableStateOf<Double?>(null) }
    var clipDeletion by remember(initialProject.id) { mutableStateOf<EditClip?>(null) }
    var clipOriginalDelete by remember(initialProject.id) { mutableStateOf<OriginalVideoDeletionRequest?>(null) }
    val player = remember(initialProject.id,multiplePreviewInputs,playerRevision) { createPreviewPlayer(context,multiplePreviewInputs) }
    val index = remember(project.clips) { MainClipIndex(project.clips) }
    val selected = project.clips.firstOrNull { it.id == selectedId } ?: index.locate(playhead.toDouble())?.clip
    var previewClipId by remember(initialProject.id) { mutableStateOf(restoredClip?.id) }
    val previewClip = project.clips.firstOrNull { it.id == previewClipId } ?: selected
    var preparedProject by remember(player) { mutableStateOf<EditProject?>(null) }
    fun previewModel(value: EditProject) = value.copy(overlays = emptyList(), exportOptions = ExportOptions())
    val previewSeeks = remember(player) { PreviewSeekQueue() }
    val previewWatch = remember(player) { PreviewProgressWatch() }
    fun preparePreview(time: Double, resume: Boolean = false, coalesce: Boolean = false): Boolean {
        if (previewSuspended || needsMultiplePreviewInputs(project)!=multiplePreviewInputs) return false
        val currentIndex = if (index.clips === project.clips) index else MainClipIndex(project.clips)
        val location = currentIndex.locate(time) ?: return false
        val position = PreviewSeekPolicy.clipFramePosition(location.time, project.duration, currentIndex.start(location.clip.id) ?: 0.0)
        previewClipId = location.clip.id
        val model = previewModel(project)
        try {
            if (preparedProject != model || player.playbackState == Player.STATE_IDLE || player.playerError != null) {
                previewSeeks.clear()
                player.pause()
                player.setComposition(ProjectComposition.build(model, repository, preview = true), position)
                preparedProject = model
                player.prepare()
            } else if (coalesce) {
                previewSeeks.offer(position)
            } else {
                previewSeeks.clear()
                if (PreviewSeekPolicy.needsSeek(player.currentPosition, position) || player.playbackState == Player.STATE_ENDED) player.seekTo(position)
            }
            player.playWhenReady = resume
            return true
        } catch (failure: Exception) {
            previewSeeks.clear(); preparedProject = null
            runCatching { player.stop() }
            onError(editorFailure(context,failure,R.string.l10n_preview_prepare))
            return false
        }
    }
    fun togglePreviewPlayback() {
        if (previewSuspended || project.duration <= 0) return
        previewWatch.reset()
        if(restartAt!=null) { restartAt=null;showPause=false;player.pause();return }
        val atEnd=PreviewSeekPolicy.shouldRestart(playhead.toDouble(),project.duration,player.playbackState==Player.STATE_ENDED)
        if (!atEnd && player.playWhenReady && player.playbackState!=Player.STATE_ENDED) {
            player.pause()
            if (!previewSeeks.hasPending && preparedProject != null && player.playbackState==Player.STATE_READY) {
                val time = player.currentPosition / 1000.0
                (if (index.clips === project.clips) index else MainClipIndex(project.clips)).locate(time)?.let { playhead = it.time.toFloat(); previewClipId = it.clip.id }
            }
            return
        }
        val target = PreviewSeekPolicy.playStart(playhead.toDouble(),0.0,project.duration)
        if(atEnd) {
            // Invalidate the old prepared graph before pause can deliver an EOS callback.
            restartAt=0.0
            preparedProject=null
            previewSeeks.clear()
            player.pause()
            showPause=true
            playhead=0f
            playerRevision++
            return
        }
        playhead = target.toFloat()
        if(preparePreview(target, resume = true)) player.play()
    }

    fun commit(candidate: EditProject, recordUndo: Boolean = true, removalTime: Double? = null, nextClipId: String? = null): Boolean {
        val adjusted = if(recordUndo) candidate.followDrawingFrames(project) else candidate
        val resolved=if(recordUndo&&adjusted.tracks!=TimelineTracks())adjusted.copy(tracks=adjusted.freezeTracks())else adjusted
        val updated=if(recordUndo)resolved.copy(compoundGroups=resolved.validCompounds())else resolved
        if (updated == project) return true
        if(recordUndo&&!project.permitsTrackEdit(updated)){onError(context.getString(R.string.frame_track_locked_notice));return false}
        previewWatch.reset()
        player.pause()
        try { repository.save(updated) }
        catch (e: Exception) { onError(editorFailure(context,e,R.string.l10n_project_save_failed)); return false }
        if (recordUndo) {
            undoStack.addLast(ProjectSnapshot.of(project))
            while (undoStack.size > 50) undoStack.removeFirst()
            redoStack.clear()
        }
        val oldPreview = previewModel(project)
        project = updated
        runCatching { repository.saveHistory(updated.id, undoStack.toList(), redoStack.toList()) }
            .onFailure { onError(editorFailure(context,it,R.string.l10n_history_failed)) }
        onProjectChange(updated)
        if (practiceProgress != null) onPracticeSave(updated)
        selectedId = updated.clips.firstOrNull { it.id == (nextClipId ?: selectedId) }?.id
        selectedTrackId=selectedTrackId?.takeIf{id->updated.overlays.any{it.id==id}||updated.audio.any{it.id==id}||updated.videoLayers.any{it.id==id}||updated.clips.any{"original:"+it.id==id&&!it.originalAudioDetached}}
        if(selectedId==null && activeTool=="편집") activeTool=""
        if (oldPreview != previewModel(updated)) {
            val location = MainClipIndex(updated.clips).locate(removalTime ?: playhead.toDouble())
            if (location != null) {
                playhead = location.time.toFloat()
                if (removalTime != null) {
                    // Discard the old graph and its callbacks after deleting a timeline range.
                    previewSeeks.clear(); preparedProject=null; restartAt=null; rebuildAt=location.time
                    previewClipId=nextClipId ?: location.clip.id
                    showPause=false; isPlaying=false
                    playerRevision++
                } else if(needsMultiplePreviewInputs(updated)==multiplePreviewInputs) preparePreview(location.time)
            } else {
                previewSeeks.clear(); previewClipId = null; preparedProject = null; playhead = 0f
                player.stop()
            }
        }
        return true
    }

    LaunchedEffect(initialProject) {
        // 편집 중 파일 추가로 부모가 같은 프로젝트의 새 스냅샷을 전달합니다.
        if (initialProject != project) commit(initialProject)
    }

    val latestCursor = rememberUpdatedState(playhead.coerceIn(0f, project.duration.toFloat()))
    val latestTextDialog = rememberUpdatedState(textDialog)
    LaunchedEffect(initialProject.id) {
        if (practiceProgress != null) return@LaunchedEffect
        while (true) {
            kotlinx.coroutines.delay(1000)
            if (!latestTextDialog.value && cursorPreferences.getFloat(cursorKey, -1f) != latestCursor.value) {
                cursorPreferences.edit().putFloat(cursorKey, latestCursor.value).apply()
            }
        }
    }
    DisposableEffect(player) {
        onDispose {
            if (practiceProgress == null && !latestTextDialog.value) cursorPreferences.edit().putFloat(cursorKey, latestCursor.value).apply()
            player.release()
        }
    }
    LaunchedEffect(player, project.id, previewSuspended) {
        if (previewSuspended) {
            restartAt=null
            previewSeeks.clear(); player.pause(); player.stop(); preparedProject = null
        } else {
            val restart=restartAt
            val rebuild=rebuildAt
            restartAt=null; rebuildAt=null
            if(rebuild!=null) {
                playhead=rebuild.toFloat()
                preparePreview(rebuild)
            } else if(restart!=null) {
                playhead=restart.toFloat()
                if(preparePreview(restart,resume=true))player.play()
            } else preparePreview(playhead.toDouble())
        }
    }
    DisposableEffect(player) {
        val epoch=playerRevision
        showPause = restartAt!=null || player.playWhenReady && player.playbackState != Player.STATE_ENDED
        isPlaying = player.isPlaying
        val listener = object : Player.Listener {
            override fun onEvents(player: Player, events: Player.Events) {
                if(epoch==playerRevision)showPause = restartAt!=null || player.playWhenReady && player.playbackState != Player.STATE_ENDED
            }
            override fun onIsPlayingChanged(playing: Boolean) { if(epoch==playerRevision)isPlaying = playing }
            override fun onPlaybackStateChanged(state:Int) {
                if(epoch!=playerRevision)return
                if(state==Player.STATE_ENDED && restartAt==null && preparedProject!=null && !previewSeeks.hasPending && playhead>=project.duration-.25) {
                    MainClipIndex(project.clips).locate(project.duration)?.let {
                        playhead=it.time.toFloat();previewClipId=it.clip.id
                    }
                    player.pause()
                }
            }
            override fun onPlayerError(error: PlaybackException) {
                if(epoch!=playerRevision)return
                showPause = false; isPlaying = false; previewSeeks.clear(); preparedProject = null
                player.pause()
                onError(error.errorCodeName + ": " + (editorFailure(context,error,R.string.l10n_preview_failed)))
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }
    LaunchedEffect(player,project.clips, previewSuspended) {
        while (!previewSuspended) {
            val pending = previewSeeks.take()
            if (pending != null) previewWatch.reset()
            if (pending != null && preparedProject != null) {
                try {
                    if (PreviewSeekPolicy.needsSeek(player.currentPosition, pending) || player.playbackState == Player.STATE_ENDED)
                        player.seekTo(pending)
                } catch (failure: Exception) {
                    preparedProject = null; player.pause()
                    onError(editorFailure(context,failure,R.string.l10n_seek_failed))
                }
            } else if (preparedProject != null && (player.isPlaying ||
                    (player.playWhenReady && player.playbackState == Player.STATE_ENDED))) {
                val ended = player.playbackState == Player.STATE_ENDED
                val t = if (ended) index.duration else player.currentPosition / 1000.0
                index.locate(t)?.let { location ->
                    playhead = location.time.toFloat(); previewClipId = location.clip.id
                }
                if (ended) player.pause()
            }
            if (preparedProject != null && player.playWhenReady && player.playbackState != Player.STATE_ENDED) {
                when(previewWatch.observe(android.os.SystemClock.elapsedRealtime(),player.currentPosition)) {
                    PreviewProgressWatch.Action.NONE -> Unit
                    PreviewProgressWatch.Action.RETRY -> {
                        // Preserve the project-time cursor and all effects/audio; never silently substitute the raw video.
                        val retryAt=playhead.toDouble()
                        player.pause()
                        player.stop()
                        preparedProject=null
                        preparePreview(retryAt,resume=true)
                    }
                    PreviewProgressWatch.Action.FAIL -> {
                        player.pause()
                        preparedProject=null
                        player.stop()
                        onError(context.getString(R.string.l10n_preview_stalled))
                    }
                }
            } else previewWatch.reset()
            kotlinx.coroutines.delay(33)
        }
    }

    val seekToTimeline: (Float) -> Unit = { fraction ->
        val location = index.locate(fraction.coerceIn(0f, 1f) * index.duration)
        if (location != null) {
            restartAt=null
            playhead = location.time.toFloat()
            player.pause()
            if(player.playbackState==Player.STATE_ENDED && location.time<project.duration-.05){
                // A seek away from EOS must recreate the player, not reuse its terminal graph.
                preparedProject=null;previewSeeks.clear();playerRevision++
            }else preparePreview(location.time, coalesce = true)
            if (practiceProgress != null && !textDialog) onPracticeScrub(location.time, project)
            else if (!textDialog) onTutorialTip(AndroidTutorialTopic.TIMELINE)
        }
    }
    fun undoEditor() {
        if(undoStack.isEmpty())return
        val previous=undoStack.removeLast();redoStack.addLast(ProjectSnapshot.of(project))
        if(!commit(previous.applyTo(project),false)){redoStack.removeLast();undoStack.addLast(previous)}
        else { selectedId=null;selectedTrackId=null;activeTool="";editorNotice=android.os.SystemClock.uptimeMillis() to undoNotice }
    }
    fun redoEditor() {
        if(redoStack.isEmpty())return
        val next=redoStack.removeLast();undoStack.addLast(ProjectSnapshot.of(project))
        if(!commit(next.applyTo(project),false)){undoStack.removeLast();redoStack.addLast(next)}
        else { selectedId=null;selectedTrackId=null;activeTool="";editorNotice=android.os.SystemClock.uptimeMillis() to redoNotice }
    }
    fun deleteMainClip(clip: EditClip, deleteOriginal: Boolean = false) {
        val plan = removeMainClip(project, clip.id) ?: return
        if (commit(plan.project, removalTime = plan.time, nextClipId = plan.nextId)) {
            selectedTrackId=null
            if (deleteOriginal && !clip.suppressOriginalDeletionForFragment && practiceProgress == null) {
                clip.originalVideoSource?.let { source ->
                    clipOriginalDelete=OriginalVideoDeletionRequest(project.id,listOf(source),includeCurrentProject=true)
                }
            }
        }
    }
    fun requestMainClipDeletion(clip: EditClip) {
        if(project.clips.size<=1)return
        val source=clip.originalVideoSource
        val sharesSource=project.clips.any { it.id!=clip.id && (it.fileName==clip.fileName ||
            (source!=null && it.originalVideoSource?.identity==source.identity)) } ||
            project.videoLayers.any { it.clip.fileName==clip.fileName || (source!=null && it.clip.originalVideoSource?.identity==source.identity) }
        if(practiceProgress!=null || clip.suppressOriginalDeletionForFragment || source==null || sharesSource) deleteMainClip(clip)
        else { player.pause(); clipDeletion=clip }
    }
    clipDeletion?.let { clip ->
        var deleteOriginal by remember(clip.id) { mutableStateOf(cursorPreferences.getBoolean(OriginalVideoDeletion.PREFERENCE_KEY,false)) }
        AlertDialog(onDismissRequest={clipDeletion=null},
            title={Text(stringResource(R.string.frame_original_clip_delete_title))},
            text={
                Column {
                    Row(verticalAlignment=Alignment.CenterVertically) {
                        androidx.compose.material3.Checkbox(checked=deleteOriginal,onCheckedChange={deleteOriginal=it})
                        Text(stringResource(R.string.frame_original_delete_also))
                    }
                    Text(stringResource(R.string.frame_original_delete_warning),fontSize=12.sp)
                }
            },
            confirmButton={TextButton(onClick={clipDeletion=null;deleteMainClip(clip,deleteOriginal)}){Text(stringResource(R.string.frame_original_delete_confirm))}},
            dismissButton={TextButton(onClick={clipDeletion=null}){Text(stringResource(R.string.android_shared_ui_035))}})
    }
    clipOriginalDelete?.let { request ->
        OriginalVideoDeletionDialog(repository,request,onFinished={clipOriginalDelete=null},onError=onError)
    }
    fun basicVideoAction(entry:AndroidToolbarTool) {
        val clip=selected?:return
        val i=project.clips.indexOf(clip)
        val next=when(entry){
            AndroidToolbarTool.SPLIT->splitClip(project,clip,playhead)
            AndroidToolbarTool.TRIM_START->trimClip(project,clip,playhead,true)
            AndroidToolbarTool.TRIM_END->trimClip(project,clip,playhead,false)
            AndroidToolbarTool.DUPLICATE->if(i>=0)project.copy(clips=project.clips.toMutableList().apply{add(i+1,clip.copy(id=java.util.UUID.randomUUID().toString().uppercase()))})else null
            AndroidToolbarTool.DELETE->{requestMainClipDeletion(clip);null}
            else->null
        }
        next?.let{commit(it)}
    }
    fun previewTrim(id:String,leading:Boolean,delta:Double?) {
        if(delta==null){trimPreview=null;return}
        val clip=project.clips.firstOrNull{it.id==id}?:return
        if(project.trackState(id).locked||project.tracks.states["main"]?.locked==true)return
        val group=project.validCompounds().firstOrNull{id in it.members}
        if(group!=null){
            val plan=project.trimCompoundEdge(group,leading,delta)?:return
            val edge=plan.edgeClip
            trimPreview=TrimPreviewFrame(repository.mediaFile(project,edge),if(leading)edge.start else (edge.end-.001).coerceAtLeast(edge.start),edge.isImage,plan.duration)
            return
        }
        val draft=trimTimelineEdge(clip,leading,delta)
        trimPreview=TrimPreviewFrame(repository.mediaFile(project,clip),if(leading)draft.start else draft.end.coerceAtLeast(draft.start+.001)-.001,clip.isImage,draft.duration)
    }
    fun trimSelectedEdge(id:String,leading:Boolean,delta:Double) {
        trimPreview=null
        val clip=project.clips.firstOrNull{it.id==id}?:return
        val group=project.validCompounds().firstOrNull{id in it.members}
        if(group!=null){
            val plan=project.trimCompoundEdge(group,leading,delta)?:return
            if(plan.project!=project)commit(plan.project,nextClipId=plan.edgeClip.id)
            return
        }
        val trimmed=trimTimelineEdge(clip,leading,delta)
        if(trimmed!=clip)commit(project.copy(clips=project.clips.map{if(it.id==id)trimmed else it}))
    }
    fun toggleWorkspaceKey() {
        val track = selectedTrackId
        if(track!=null) {
            val overlay=project.overlays.firstOrNull{it.id==track}
            val audio=project.audio.firstOrNull{it.id==track}
            val pip=project.videoLayers.firstOrNull{it.id==track}
            val t=playhead.toDouble()
            if(project.trackState(track).locked||project.trackState(track).hidden)return
            val linked=project.clips.firstOrNull{"original:"+it.id==track&&!it.originalAudioDetached}
            if(overlay!=null && t in overlay.start..overlay.end) {
                val key=nearestWorkspaceKey(overlay.keyframes.map{it.time},t)
                val next=if(key!=null)overlay.copy(keyframes=overlay.keyframes.filterNot{abs(it.time-key)<=.001})
                    else overlay.withKey(t,overlay.poseAt(t))
                commit(project.copy(overlays=project.overlays.map{if(it.id==overlay.id)next else it}))
            } else if(audio!=null && t in audio.start..audio.end) {
                val source=audio.sourceAt(t)
                val key=audio.gainKeys.minByOrNull{abs(it.sourceTime-source)}?.takeIf{abs(it.sourceTime-source)/audio.playbackSpeed<=1.0/60}
                val next=if(key!=null)audio.copy(gainKeys=audio.gainKeys.filterNot{it==key})
                    else audio.withGainKey(source,audio.gainEvaluator().gainAt(source))
                commit(project.copy(audio=project.audio.map{if(it.id==audio.id)next else it}))
            } else if(pip!=null) {
                val next=pip.togglePlacementKey(t)
                if(next!=pip)commit(project.copy(videoLayers=project.videoLayers.map{if(it.id==pip.id)next else it}))
            } else if(linked!=null) {
                val local=t-(index.start(linked.id)?:return)
                if(local !in 0.0..linked.duration)return
                val source=linked.timeMap.sourceAt(local)
                val a=linked.appearance
                val key=a.originalGainKeys.filter{it.sourceTime in linked.start..linked.end}.minByOrNull{abs(linked.timeMap.localAt(it.sourceTime)-local)}?.takeIf{abs(linked.timeMap.localAt(it.sourceTime)-local)<=1.0/60}
                val updated=if(key!=null)a.copy(originalGainKeys=a.originalGainKeys.filterNot{it==key})
                    else a.withOriginalGainKey(source,AudioGainEvaluator(a.volume,a.originalGainKeys).gainAt(source))
                commit(project.copy(clips=project.clips.map{if(it.id==linked.id)it.copy(appearance=updated)else it}))
            }
            return
        }
        val clip=selected?:return
        val local=playhead.toDouble()-(index.start(clip.id)?:return)
        if(local !in 0.0..clip.duration)return
        val time=clip.timeMap.sourceAt(local)
        val a=clip.appearance
        val key=a.keys.filter{it.sourceTime in clip.start..clip.end}.minByOrNull{abs(clip.timeMap.localAt(it.sourceTime)-local)}
            ?.takeIf{abs(clip.timeMap.localAt(it.sourceTime)-local)<=1.0/60}
        if(key==null && a.panZoomStart!=null && a.panZoomEnd!=null)return
        val next=if(key!=null)a.copy(keys=a.keys.filterNot{it==key},panZoomStart=null,panZoomEnd=null)
            else a.withKey(time,a.poseAt(time)).copy(panZoomStart=null,panZoomEnd=null)
        commit(project.copy(clips=project.clips.map{if(it.id==clip.id)it.copy(appearance=next)else it}))
    }
    fun clearTimelineSelection() { selectedId=null; selectedTrackId=null; activeTool="" }
    fun selectTrack(id:String) { player.pause(); selectedId=null; selectedTrackId=id; activeTool="" }
    fun openAudioDetail(id:String,tab:Int) { selectTrack(id);requestAudioTab=tab;requestAudio=id }
    fun selectTimelineClip(id: String) {
        player.pause()
        val clip = project.clips.firstOrNull { it.id == id } ?: return
        selectedTrackId=null; selectedId = id
        activeTool = if (clipTapOpensTools) "편집" else ""
    }

    fun beginDictation(targetId: String) {
        if (!textDialog || textTab != "입력" || draftOverlay?.id != targetId) return
        player.pause()
        dictationError = null
        dictation.start(textDraft, dictationLanguage, onUpdate = { value ->
            if (textDialog && draftOverlay?.id == targetId && textTab == "입력") {
                textDraft = value
                draftOverlay = draftOverlay?.copy(text = value)
            }
        }, onError = { message ->
            if (textDialog && draftOverlay?.id == targetId) dictationError = message
        })
    }
    val microphonePermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val target = pendingDictationTarget
        pendingDictationTarget = null
        if (target != null && textDialog && textTab == "입력" && draftOverlay?.id == target) {
            if (granted) beginDictation(target)
            else dictationError = context.getString(R.string.l10n_mic_settings)
        }
    }
    val lifecycle = remember(context) {
        generateSequence(context) { (it as? ContextWrapper)?.baseContext?.takeIf { next -> next !== it } }
            .filterIsInstance<LifecycleOwner>().firstOrNull()?.lifecycle
    }
    DisposableEffect(dictation, lifecycle,player) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP || event == Lifecycle.Event.ON_DESTROY) {
                player.pause()
                pendingDictationTarget = null
                dictation.cancel()
            }
        }
        lifecycle?.addObserver(observer)
        onDispose {
            lifecycle?.removeObserver(observer)
            pendingDictationTarget = null
            dictation.cancel()
        }
    }
    LaunchedEffect(textDialog, textTab, draftOverlay?.id, exportSuspended) {
        if (!textDialog || textTab != "입력" || exportSuspended) {
            pendingDictationTarget = null
            dictation.cancel()
            showDictationLanguages = false
        }
    }

    fun startTextMode(item: TextOverlay? = null, initialTab:String = "입력") {
        if (project.duration <= 0.0) return
        if(item!=null&&project.trackState(item.id).locked){onError(context.getString(R.string.frame_track_locked_notice));return}
        onTutorialTip(AndroidTutorialTopic.TEXT)
        pendingDictationTarget = null; dictation.cancel(); dictationError = null
        player.pause()
        val start = playhead.toDouble().coerceIn(0.0, (project.duration - 0.1).coerceAtLeast(0.0))
        draftOverlay = item ?: TextOverlay(text = "", x=project.defaultTextPosition.x,y=project.defaultTextPosition.y,start = start, end = minOf(project.duration, start + 3.0))
        saveTextPosition=false;applyTextPositionToAll=false
        draftUndo.clear(); draftRedo.clear(); keyAdjustmentStart = null
        textDraft = draftOverlay?.text.orEmpty()
        if(item!=null) selectTrack(item.id)
        textTab = initialTab
        animationTab = "인"
        animationPreviewSeconds = 0f
        textDialog = true
        val draft = draftOverlay ?: return
        if (playhead.toDouble() !in draft.start..draft.end || playhead.toDouble() >= project.duration) {
            seekToTimeline((draft.start / project.duration).toFloat())
        }
    }

    fun updateTextDraft(change: (TextOverlay) -> TextOverlay) {
        draftOverlay = draftOverlay?.let(change)
    }

    fun recordKeyChange(change: (TextOverlay) -> TextOverlay) {
        val before = draftOverlay ?: return
        val after = change(before)
        if (before == after) return
        draftUndo.add(before); if (draftUndo.size > 50) draftUndo.removeAt(0)
        draftRedo.clear(); draftOverlay = after
    }
    fun adjustKey(change: (com.jongseowon.frameeditor.model.TextPose) -> com.jongseowon.frameeditor.model.TextPose) {
        val before = draftOverlay ?: return
        val t = playhead.toDouble().coerceIn(before.start, before.end)
        if (keyAdjustmentStart == null) keyAdjustmentStart = before
        draftOverlay = before.withKey(t, change(before.poseAt(t)))
    }
    fun finishKeyAdjustment() {
        val previous = keyAdjustmentStart
        keyAdjustmentStart = null
        if (previous != null && previous != draftOverlay) {
            draftUndo.add(previous); if (draftUndo.size > 50) draftUndo.removeAt(0)
            draftRedo.clear()
        }
    }

    fun closeTextMode(save: Boolean) {
        pendingDictationTarget = null; dictation.cancel(); dictationError = null
        showDictationLanguages = false
        showOverlayTracking = false
        val final = draftOverlay?.copy(text = textDraft.trim())
        if (save && final != null && (final.text.isNotBlank() || final.imageFile != null || final.drawing != null)) {
            // 기존 텍스트의 레이어 순서를 그대로 유지합니다.
            val overlays = if (project.overlays.any { it.id == final.id })
                project.overlays.map { if (it.id == final.id) final else it }
            else project.overlays + final
            val position=TextPosition(final.x,final.y)
            val updated=if(applyTextPositionToAll&&!final.sticker)overlays.map{if(!it.sticker&&it.id!=final.id)it.withBasePosition(position.x,position.y)else it}else overlays
            if (!commit(project.copy(overlays = updated,defaultTextPosition=if(saveTextPosition&&!final.sticker)position else project.defaultTextPosition))) return
            selectTrack(final.id)
        }
        textDialog = false
        draftOverlay = null
        draftUndo.clear(); draftRedo.clear(); keyAdjustmentStart = null
    }

    BackHandler(enabled = practiceProgress != null && !textDialog && !exportSuspended) { onBack() }
    BackHandler(enabled = textDialog) { closeTextMode(false) }
    val trackOverlay=project.overlays.firstOrNull{it.id==selectedTrackId}
    val trackAudio=project.audio.firstOrNull{it.id==selectedTrackId}
    val trackOriginal=project.clips.firstOrNull{"original:"+it.id==selectedTrackId&&!it.originalAudioDetached}
    val trackPip=project.videoLayers.firstOrNull{it.id==selectedTrackId}
    val trackKeyEnabled=when {
        selectedTrackId==null -> null
        trackOverlay!=null -> playhead.toDouble() in trackOverlay.start..trackOverlay.end
        trackPip!=null -> trackPip.layout==null&&!project.trackState(trackPip.id).locked&&!project.trackState(trackPip.id).hidden&&playhead.toDouble() in trackPip.start..trackPip.end
        trackAudio!=null -> playhead.toDouble() in trackAudio.start..trackAudio.end
        trackOriginal!=null -> (index.start(trackOriginal.id)?:-1.0).let{playhead.toDouble() in it..(it+trackOriginal.duration)}
        else -> false
    }
    val trackHasKey=when {
        selectedTrackId==null -> null
        trackOverlay!=null -> nearestWorkspaceKey(trackOverlay.keyframes.map{it.time},playhead.toDouble())!=null
        trackPip!=null -> trackPip.placementKeyAt(playhead.toDouble())!=null
        trackAudio!=null -> trackAudio.gainKeys.any{abs(it.sourceTime-trackAudio.sourceAt(playhead.toDouble()))/trackAudio.playbackSpeed<=1.0/60}
        trackOriginal!=null -> trackOriginal.appearance.originalGainKeys.any{it.sourceTime in trackOriginal.start..trackOriginal.end && abs(trackOriginal.timeMap.localAt(it.sourceTime)+(index.start(trackOriginal.id)?:0.0)-playhead)<=1.0/60}
        else -> false
    }
    fun openSelectedMotion() {
        when {
            trackOverlay!=null -> startTextMode(trackOverlay,"키프레임")
            trackPip!=null && trackPip.layout==null && !project.trackState(trackPip.id).locked && !project.trackState(trackPip.id).hidden -> {requestPipTool=AndroidToolbarTool.KEYFRAMES;requestPip=trackPip.id}
            trackAudio!=null -> openAudioDetail(trackAudio.id,3)
            trackOriginal!=null -> openAudioDetail("original:"+trackOriginal.id,2)
            selectedTrackId==null -> requestMotion=true
        }
    }
    val selectedTrackToolbar:@Composable ()->Unit = {
        val tools=mutableListOf<FrameTrackAction>()
        if(trackOverlay!=null) {
            val item=trackOverlay
            fun action(label:Int,icon:androidx.compose.ui.graphics.vector.ImageVector,tab:String)=
                FrameTrackAction(label,icon){startTextMode(item,tab)}
            val split=FrameTrackAction(R.string.parity_completion_split_overlay,Icons.Rounded.ContentCut,item.splitAt(playhead.toDouble())!=null){
                item.splitAt(playhead.toDouble())?.let{parts->if(commit(project.copy(overlays=project.overlays.flatMap{if(it.id==item.id)listOf(parts.first,parts.second)else listOf(it)})))selectTrack(parts.first.id)}
            }
            val duplicate=FrameTrackAction(R.string.tool_order_duplicate,Icons.Rounded.ContentCopy){
                val copy=item.copy(id=java.util.UUID.randomUUID().toString().uppercase())
                if(commit(project.copy(overlays=project.overlays+copy)))selectTrack(copy.id)
            }
            val delete=FrameTrackAction(R.string.android_shared_ui_039,Icons.Rounded.Delete){if(commit(project.copy(overlays=project.overlays.filterNot{it.id==item.id})))clearTimelineSelection()}
            val more=action(R.string.frame_audio_actions,Icons.Rounded.MoreHoriz,if(item.sticker)"시간" else "고급")
            when{
                item.drawing!=null->{
                    tools.add(split)
                    tools.add(FrameTrackAction(R.string.frame_text_edit,Icons.Rounded.Edit){requestDrawing=item.id})
                    tools.add(action(AndroidToolbarTool.ADJUST.titleRes,Icons.Rounded.CropFree,"입력"))
                    tools.add(action(AndroidToolbarTool.ANIMATION.titleRes,Icons.Rounded.Animation,"애니메이션"))
                    tools.add(action(R.string.tool_order_keyframes,Icons.Rounded.Diamond,"키프레임"))
                    tools.add(more);tools.add(delete)
                }
                item.sticker->{
                    tools.add(FrameTrackAction(R.string.frame_sticker_replace,Icons.Rounded.Star){requestSticker=item.id})
                    tools.add(split)
                    tools.add(action(AndroidToolbarTool.ADJUST.titleRes,Icons.Rounded.CropFree,"입력"))
                    tools.add(action(AndroidToolbarTool.ANIMATION.titleRes,Icons.Rounded.Animation,"애니메이션"))
                    tools.add(FrameTrackAction(R.string.advanced_track_subject,Icons.Rounded.CenterFocusStrong){startTextMode(item,"키프레임");showOverlayTracking=true})
                    tools.add(duplicate);tools.add(delete);tools.add(more)
                }
                else->{
                    tools.add(action(R.string.frame_text_edit,Icons.Rounded.Edit,"입력"));tools.add(split)
                    tools.add(action(AndroidToolbarTool.STYLE.titleRes,Icons.Rounded.AutoAwesome,"스타일"))
                    tools.add(action(AndroidToolbarTool.FONT.titleRes,Icons.Rounded.TextFields,"글꼴"))
                    tools.add(action(AndroidToolbarTool.COLOR.titleRes,Icons.Rounded.ColorLens,"색상"))
                    tools.add(action(AndroidToolbarTool.TEXT_BACKGROUND.titleRes,Icons.Rounded.Layers,"배경"))
                    tools.add(action(AndroidToolbarTool.ANIMATION.titleRes,Icons.Rounded.Animation,"애니메이션"))
                    tools.add(duplicate);tools.add(delete);tools.add(more)
                    tools.add(FrameTrackAction(R.string.tool_order_translation,Icons.Rounded.Translate,project.translationEligible(item)){requestSubtitleAction="translate" to item.id})
                    if(project.subtitleGroups().any{g->g.members.any{it.id==item.id||it.subtitleSourceId==item.id}})tools.add(FrameTrackAction(R.string.parity17_manage_groups,Icons.Rounded.Layers){requestSubtitleAction="group" to item.id})
                }
            }
        } else if(trackAudio!=null || trackOriginal!=null) {
            val id=selectedTrackId.orEmpty()
            if(trackAudio!=null) {
                tools.add(FrameTrackAction(R.string.android_shared_ui_012,Icons.Rounded.ContentCut,trackAudio.split(playhead.toDouble())!=null){
                    trackAudio.split(playhead.toDouble())?.let{parts->if(commit(project.copy(audio=project.audio.flatMap{if(it.id==trackAudio.id)listOf(parts.first,parts.second)else listOf(it)})))selectTrack(parts.first.id)}
                })
                tools.add(FrameTrackAction(R.string.frame_audio_speed,Icons.Rounded.Speed){openAudioDetail(id,2)})
            }
            tools.add(FrameTrackAction(R.string.tool_order_volume,Icons.Rounded.VolumeUp){openAudioDetail(id,0)})
            tools.add(FrameTrackAction(R.string.frame_audio_fade,Icons.Rounded.GraphicEq){openAudioDetail(id,1)})
            if(trackAudio!=null) {
                tools.add(FrameTrackAction(R.string.android_shared_ui_011,Icons.Rounded.ContentCopy){
                    val next=project.duplicateAudio(trackAudio.id)
                    if (next == project) onError(context.getString(R.string.frame_audio_range_error))
                    else if (commit(next)) {
                        val sourceIndex = next.audio.indexOfFirst { it.id == trackAudio.id }
                        selectTrack(next.audio[sourceIndex + 1].id)
                    }
                })
                val reconnect=project.reconnectOriginalAudio(id)
                if(reconnect!=null)tools.add(FrameTrackAction(R.string.frame_reconnect_audio,Icons.Rounded.Link){if(commit(reconnect))clearTimelineSelection()})
                tools.add(FrameTrackAction(R.string.frame_noise_gate,Icons.Rounded.Mic){openAudioDetail(id,4)})
                tools.add(FrameTrackAction(R.string.android_shared_ui_015,Icons.Rounded.Delete){if(commit(project.copy(audio=project.audio.filterNot{it.id==trackAudio.id})))clearTimelineSelection()})
            } else {
                tools.add(FrameTrackAction(R.string.frame_detach_audio,Icons.Rounded.LinkOff){openAudioDetail(id,0)})
                tools.add(FrameTrackAction(R.string.frame_noise_gate,Icons.Rounded.Mic){openAudioDetail(id,0)})
            }
        } else if(trackPip!=null) {
            val v=trackPip
            fun detail(entry:AndroidToolbarTool,icon:androidx.compose.ui.graphics.vector.ImageVector,enabled:Boolean=true)=
                FrameTrackAction(entry.titleRes,icon,enabled){requestPipTool=entry;requestPip=v.id}
            if(v.clip.isImage)tools.add(detail(AndroidToolbarTool.PHOTO_DURATION,Icons.Rounded.Schedule))
            tools.add(FrameTrackAction(AndroidToolbarTool.SPLIT.titleRes,Icons.Rounded.ContentCut,playhead.toDouble()>v.start+.05&&playhead.toDouble()<v.end-.05){
                project.splitPip(v.id,playhead.toDouble())?.let{(next,id)->if(commit(next))selectTrack(id)}
            })
            if(!v.clip.isImage)tools.add(detail(AndroidToolbarTool.SPEED,Icons.Rounded.Speed))
            tools.add(detail(AndroidToolbarTool.VIDEO_ROTATE,Icons.Rounded.Replay))
            tools.add(detail(AndroidToolbarTool.VIDEO_CROP,Icons.Rounded.CropFree))
            tools.add(detail(AndroidToolbarTool.VIDEO_SCALE,Icons.Rounded.Tune))
            tools.add(detail(AndroidToolbarTool.VIDEO_POSITION,Icons.Rounded.CenterFocusStrong))
            if(!v.clip.isImage)tools.add(detail(AndroidToolbarTool.VOLUME,Icons.Rounded.VolumeUp))
            tools.add(detail(AndroidToolbarTool.VIDEO_OPACITY,Icons.Rounded.ColorLens))
            tools.add(detail(AndroidToolbarTool.ANIMATION,Icons.Rounded.Animation))
            tools.add(detail(AndroidToolbarTool.MASK,Icons.Rounded.PictureInPictureAlt))
            tools.add(FrameTrackAction(AndroidToolbarTool.DUPLICATE.titleRes,Icons.Rounded.ContentCopy){project.duplicatePip(v.id)?.let{(next,id)->if(commit(next))selectTrack(id)}})
            tools.add(FrameTrackAction(AndroidToolbarTool.DELETE.titleRes,Icons.Rounded.Delete){if(commit(project.copy(videoLayers=project.videoLayers.filterNot{it.id==v.id})))clearTimelineSelection()})
            tools.add(detail(AndroidToolbarTool.MORE,Icons.Rounded.MoreHoriz))
        }
        FrameTrackToolbar(if(selectedTrackId?.let{project.trackState(it).locked}==true)tools.filter{it.label==R.string.parity17_manage_groups} else tools,{clearTimelineSelection()})
    }
    val animationPreviewDuration = draftOverlay?.let { draft ->
        val kind = when (animationTab) { "인" -> draft.animationIn; "아웃" -> draft.animationOut; else -> draft.animationLoop }
        val length = (draft.end - draft.start).coerceAtLeast(0.0)
        val span = minOf(0.5, length / 2)
        if (kind == "none") 0f else when (animationTab) {
            "아웃" -> (span + 0.25).toFloat()
            "루프" -> minOf(1.0, length).toFloat()
            else -> span.toFloat()
        }
    } ?: 0f
    LaunchedEffect(textDialog, textTab, animationTab, animationPreviewRevision, draftOverlay?.animationIn, draftOverlay?.animationOut, draftOverlay?.animationLoop) {
        animationPreviewSeconds = 0f
        if (textDialog && textTab == "애니메이션") {
            val started = android.os.SystemClock.elapsedRealtime()
            while (animationPreviewSeconds < animationPreviewDuration) {
                kotlinx.coroutines.delay(33)
                animationPreviewSeconds = minOf(animationPreviewDuration, (android.os.SystemClock.elapsedRealtime() - started) / 1000f)
            }
        }
    }
    Box(Modifier.fillMaxSize()) {
    if (textDialog && draftOverlay != null) {
        val draft = draftOverlay!!
        // 빈 입력의 샘플은 미리보기에만 사용하며 프로젝트에는 저장하지 않습니다.
        val sampleActive = textTab == "애니메이션" && animationPreviewSeconds < animationPreviewDuration
        val displayDraft = draft.copy(text = draft.text.ifEmpty { context.getString(R.string.l10n_text_input) },
            animationIn = if (sampleActive && animationTab == "인") draft.animationIn else "none",
            animationOut = if (sampleActive && animationTab == "아웃") draft.animationOut else "none",
            animationLoop = if (sampleActive && animationTab == "루프") draft.animationLoop else "none")
        val previewOverlays = if (project.overlays.any { it.id == draft.id })
            project.overlays.map { if (it.id == draft.id) displayDraft else it }
        else project.overlays + displayDraft
        val previewProject = project.copy(overlays = previewOverlays)
        val previewTime = if (sampleActive) {
            val span = minOf(0.5, (draft.end - draft.start).coerceAtLeast(0.001) / 2)
            if (animationTab == "아웃") minOf(draft.end, draft.end - span + animationPreviewSeconds).toFloat()
            else minOf(draft.end, draft.start + animationPreviewSeconds).coerceAtLeast(draft.start).toFloat()
        } else playhead
        val preview: @Composable (Modifier) -> Unit = { modifier ->
            previewSurface(player, previewClip, previewProject, repository, previewTime, {}, modifier,
                showAdd = false, suppressAnimation = !sampleActive, editingTextId = draft.id,
                showSelection = textTab == "입력" || textTab == "키프레임", canResize = textTab == "입력",
                onOverlaySelect = { if (it.id == draft.id) textTab = "입력" },
                onOverlayMove = { id, dx, dy ->
                    if (id == draft.id) updateTextDraft { current ->
                        if (textTab == "키프레임") {
                            val t = playhead.toDouble().coerceIn(current.start, current.end)
                            val pose = current.poseAt(t)
                            current.withKey(t, pose.copy(x = pose.x + dx, y = pose.y + dy))
                        } else current.copy(x = (current.x + dx).coerceIn(0f, 1f), y = (current.y + dy).coerceIn(0f, 1f),
                            keyframes = current.keyframes.map { key -> key.copy(pose = key.pose.copy(
                                x = (key.pose.x + dx).coerceIn(0f, 1f), y = (key.pose.y + dy).coerceIn(0f, 1f))) })
                    }
                }, onOverlayResize = { hit, factor, finished ->
                    val current = draftOverlay
                    if (current != null && current.id == hit.item.id) {
                        // 시작 스냅샷의 배율만 갱신합니다. 샘플 문구·서식·다른 속성은 저장하지 않습니다.
                        val resized = hit.item.resizedFromCorner(factor, hit.time)
                        val before = current.copy(scale = hit.item.scale, keyframes = hit.item.keyframes)
                        val after = current.copy(scale = resized.scale, keyframes = resized.keyframes)
                        draftOverlay = after
                        if (finished && before != after) {
                            draftUndo.add(before); if (draftUndo.size > 50) draftUndo.removeAt(0)
                            draftRedo.clear()
                        }
                    }
                })
        }
        val panel: @Composable (Modifier) -> Unit = { modifier ->
            val focusManager = LocalFocusManager.current
            Column(modifier.background(SurfaceColor).padding(horizontal = 10.dp, vertical = 6.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(modifier = Modifier.size(44.dp), onClick = { focusManager.clearFocus(); closeTextMode(false) }) {
                        Icon(Icons.Rounded.Close, stringResource(R.string.android_shared_ui_035), tint = SecondaryText)
                    }
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(if (draft.sticker) R.string.tool_order_group_sticker else R.string.tool_order_group_text), color = MainText, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(stringResource(R.string.android_shared_ui_019), color = SecondaryText, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    val canConfirm = !dictation.busy && pendingDictationTarget == null
                    IconButton(modifier = Modifier.size(44.dp), enabled = canConfirm,
                        onClick = { focusManager.clearFocus(); closeTextMode(true) }) {
                        Box(Modifier.size(40.dp).background(Accent.copy(alpha = if (canConfirm) 1f else .4f), CircleShape),
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.Check, stringResource(R.string.android_shared_ui_027), tint = AccentForeground)
                        }
                    }
                }
                Box(Modifier.fillMaxWidth().height(1.dp).background(Elevated))
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    val tabs = toolOrder.items(if (draft.sticker) AndroidToolOrderGroup.STICKER else AndroidToolOrderGroup.TEXT).mapNotNull { entry ->
                        val (tab, icon) = when (entry) {
                            AndroidToolbarTool.ADJUST -> "입력" to Icons.Rounded.Tune
                            AndroidToolbarTool.INPUT -> "입력" to Icons.Rounded.Keyboard
                            AndroidToolbarTool.STYLE -> "스타일" to Icons.Rounded.AutoAwesome
                            AndroidToolbarTool.COLOR -> "색상" to Icons.Rounded.ColorLens
                            AndroidToolbarTool.FONT -> "글꼴" to Icons.Rounded.TextFields
                            AndroidToolbarTool.ALIGNMENT -> "정렬" to Icons.Rounded.FormatAlignCenter
                            AndroidToolbarTool.TEXT_BACKGROUND -> "배경" to Icons.Rounded.Layers
                            AndroidToolbarTool.TEXT_SPACING -> "간격" to Icons.Rounded.FormatLineSpacing
                            AndroidToolbarTool.TEXT_OUTLINE -> "외곽선" to Icons.Rounded.TextFields
                            AndroidToolbarTool.TEXT_SHADOW -> "그림자" to Icons.Rounded.Layers
                            AndroidToolbarTool.TEXT_BOX -> "텍스트 상자" to Icons.Rounded.CropFree
                            AndroidToolbarTool.TEXT_ADVANCED -> "고급" to Icons.Rounded.Tune
                            AndroidToolbarTool.ANIMATION -> "애니메이션" to Icons.Rounded.Animation
                            AndroidToolbarTool.KEYFRAMES -> "키프레임" to Icons.Rounded.Diamond
                            AndroidToolbarTool.TIME -> "시간" to Icons.Rounded.Schedule
                            else -> return@mapNotNull null
                        }
                        Triple(tab,icon,if(tab=="입력" && draft.sticker)AndroidToolbarTool.ADJUST.titleRes else if(tab=="입력") {
                            if(project.overlays.any{it.id==draft.id})R.string.frame_text_edit else R.string.frame_text_input
                        } else entry.titleRes)
                    }
                    tabs.forEach { (tab, icon, title) ->
                        val active = textTab == tab || (tab=="고급" && textTab in listOf("키프레임","시간","정렬"))
                        Column(Modifier.width(64.dp).clip(RoundedCornerShape(8.dp))
                            .background(if (active) Accent.copy(alpha = 0.14f) else Color.Transparent)
                            .clickable {
                                if (tab != "입력") {
                                    focusManager.clearFocus()
                                    pendingDictationTarget = null
                                    dictation.cancel()
                                }
                                textTab = tab
                                if (tab == "애니메이션") animationPreviewSeconds = 0f
                            }.semantics { this.selected = active }.padding(horizontal = 4.dp, vertical = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            if(tab=="키프레임") FrameKeyframeIcon(false,null,if(active)Accent else SecondaryText,Modifier.size(18.dp))
                            else Icon(icon, null, tint = if (active) Accent else SecondaryText, modifier = Modifier.size(18.dp))
                            Text(stringResource(title), color = if (active) Accent else SecondaryText, fontSize = 11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                        }
                    }
                }
                Box(Modifier.fillMaxWidth().height(1.dp).background(Elevated))
                if (textTab == "입력" && draft.sticker) {
                    Column {
                        if(draft.drawing!=null) TextButton(onClick={
                            val updated=project.copy(overlays=project.overlays.map { if(it.id==draft.id)draft else it })
                            if(commit(updated)){closeTextMode(false);requestDrawing=draft.id}
                        }) { Text(stringResource(R.string.parity_completion_drawing)) }
                        KeyValueSlider(stringResource(R.string.l10n_size), draft.scale, .35f..10f, { value -> updateTextDraft { it.copy(scale = value) } }, {})
                        KeyValueSlider("X", draft.x, 0f..1f, { value -> updateTextDraft { it.copy(x = value) } }, {})
                        KeyValueSlider("Y", draft.y, 0f..1f, { value -> updateTextDraft { it.copy(y = value) } }, {})
                        TextButton(onClick = { updateTextDraft { it.copy(x = .5f, y = .5f, scale = 1f) } }) { Text(stringResource(R.string.android_shared_ui_034)) }
                    }
                } else if (textTab == "입력") {
                    Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            androidx.compose.material3.OutlinedTextField(value = textDraft, onValueChange = { value ->
                                if (!dictation.busy && pendingDictationTarget == null) {
                                    textDraft = value
                                    updateTextDraft { it.copy(text = value) }
                                }
                            }, enabled = !dictation.busy && pendingDictationTarget == null,
                                modifier = Modifier.weight(1f).padding(vertical = 8.dp),
                                maxLines = 3, label = { Text(stringResource(R.string.android_shared_ui_023)) })
                            IconButton(enabled = pendingDictationTarget == null &&
                                dictation.phase != TextDictationController.Phase.FINISHING, onClick = {
                                focusManager.clearFocus()
                                if (dictation.busy) dictation.stop()
                                else {
                                    dictationError = null
                                    if (!dictation.isSupported()) {
                                        dictationError = context.getString(R.string.l10n_dictation_android)
                                    } else {
                                        player.pause()
                                        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                                            beginDictation(draft.id)
                                        } else {
                                            pendingDictationTarget = draft.id
                                            microphonePermission.launch(Manifest.permission.RECORD_AUDIO)
                                        }
                                    }
                                }
                            }) {
                                Icon(if (dictation.busy) Icons.Rounded.Stop else Icons.Rounded.Mic,
                                    contentDescription = stringResource(if(dictation.busy) R.string.l10n_dictation_stop else R.string.l10n_dictation_start),
                                    tint = if (dictation.busy) Color(0xFFFF7777) else Accent)
                            }
                        }
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Text(when {
                                pendingDictationTarget != null -> "마이크 권한 확인 중…"
                                dictation.phase == TextDictationController.Phase.PREPARING -> "마이크 준비 중…"
                                dictation.phase == TextDictationController.Phase.LISTENING -> "듣는 중…"
                                dictation.phase == TextDictationController.Phase.FINISHING -> "마지막 음성 인식 중…"
                                else -> "말해서 텍스트 입력"
                            }, modifier = Modifier.weight(1f), fontSize = 11.sp, color = SecondaryText)
                            TextButton(enabled = !dictation.busy && pendingDictationTarget == null, onClick = {
                                focusManager.clearFocus()
                                dictationLanguageSearch = ""
                                showDictationLanguages = true
                            }) {
                                Text(if(dictationLanguage.isBlank()) stringResource(R.string.l10n_system_language) else
                                    Locale.forLanguageTag(dictationLanguage).getDisplayName(Locale.getDefault()),
                                    color = Accent, maxLines = 1)
                            }
                        }
                        dictationError?.let { Text(it, color = Color(0xFFFF9999), fontSize = 12.sp) }
                    }
                    if (showDictationLanguages) {
                        val languages = remember {
                            Locale.getAvailableLocales().filter { it.language.isNotBlank() }
                                .distinctBy { it.toLanguageTag() }
                                .sortedBy { it.getDisplayName(Locale.getDefault()) }
                        }
                        fun chooseLanguage(tag: String) {
                            dictationLanguage = tag
                            cursorPreferences.edit().putString("editor.dictation.language", tag).apply()
                            dictationError = null
                            showDictationLanguages = false
                        }
                        val filtered = remember(languages, dictationLanguageSearch) {
                            languages.filter { locale ->
                                locale.getDisplayName(Locale.getDefault()).contains(dictationLanguageSearch, ignoreCase = true) ||
                                    locale.toLanguageTag().contains(dictationLanguageSearch, ignoreCase = true)
                            }
                        }
                        AlertDialog(onDismissRequest = { showDictationLanguages = false },
                            title = { Text(stringResource(R.string.android_shared_ui_029)) },
                            text = {
                                Column {
                                    Text(stringResource(R.string.l10n_dictation_support), fontSize = 12.sp)
                                    androidx.compose.material3.OutlinedTextField(dictationLanguageSearch,
                                        { dictationLanguageSearch = it }, label = { Text(stringResource(R.string.android_shared_ui_022)) },
                                        modifier = Modifier.fillMaxWidth(), singleLine = true)
                                    TextButton(onClick = { chooseLanguage("") }) { Text(stringResource(R.string.android_shared_ui_018)) }
                                    LazyColumn(Modifier.height(230.dp)) {
                                        items(filtered, key = { it.toLanguageTag() }) { locale ->
                                            TextButton(onClick = { chooseLanguage(locale.toLanguageTag()) }) {
                                                Text(locale.getDisplayName(Locale.getDefault()) + "  (" + locale.toLanguageTag() + ")")
                                            }
                                        }
                                    }
                                }
                            },
                            confirmButton = { TextButton(onClick = { showDictationLanguages = false }) { Text(stringResource(R.string.android_shared_ui_006)) } })
                    }
                } else if (textTab in listOf("배경","간격","외곽선","그림자","텍스트 상자","고급")) {
                    Column(Modifier.weight(1f,fill=false).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                        val design=draft.design
                        fun updateDesign(change:(TextDesign)->TextDesign) { updateTextDraft{it.copy(design=change(it.design))} }
                        TextButton(onClick={
                            when(textTab) {
                                "배경" -> updateDesign{it.copy(background=null,backgroundGradientEnd=null,backgroundGradientAngle=0f,backgroundBorderWidth=0f,backgroundBorderColor=0xFFFFFFFFL)}
                                "간격" -> updateDesign{it.copy(lineSpacing=0f,letterSpacing=0f)}
                                "외곽선" -> updateDesign{it.copy(outlineWidth=0f,outlineColor=0xFF000000L)}
                                "그림자" -> updateDesign{it.copy(shadowRadius=0f,shadowDistance=2f,shadowColor=0xFF000000L)}
                                "텍스트 상자" -> updateTextDraft{it.withBasePosition(.5f,.5f).copy(scale=1f,alignment="center")}
                                "고급" -> updateDesign{it.copy(bold=null,italic=false,gradientEnd=null,gradientAngle=0f,curve=0f)}
                            }
                        }) { Text(stringResource(R.string.android_shared_ui_034)) }
                        when(textTab) {
                            "배경","외곽선","그림자" -> {
                                val selectedColor=when(textTab) {
                                    "배경" -> design.background
                                    "외곽선" -> design.outlineColor
                                    else -> design.shadowColor
                                }
                                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                                    for(value in listOf(0x00000000L,0xA6000000L,0xFF000000L,0xFFFFFFFFL,0xFFFF334FL,0xFFFFD84DL,0xFF58A6FFL,0xFFB48BFFL)) {
                                        Box(Modifier.size(44.dp).clip(CircleShape).background(Color(value))
                                            .border(if(selectedColor==value)3.dp else 1.dp,if(selectedColor==value)Accent else SecondaryText,CircleShape)
                                            .clickable{updateDesign{d->when(textTab) {
                                                "배경" -> d.copy(background=value)
                                                "외곽선" -> d.copy(outlineColor=value,outlineWidth=if(d.outlineWidth==0f)2f else d.outlineWidth)
                                                else -> d.copy(shadowColor=value,shadowRadius=if(d.shadowRadius==0f)4f else d.shadowRadius)
                                            }}},contentAlignment=Alignment.Center) {
                                            if(value==0L)Text("×",color=MainText)
                                        }
                                    }
                                }
                                if(textTab=="배경"){
                                    Row(verticalAlignment=Alignment.CenterVertically){
                                        Text(stringResource(R.string.parity15_background_gradient),Modifier.weight(1f))
                                        androidx.compose.material3.Switch(design.backgroundGradientEnd!=null,{enabled->updateDesign{it.copy(backgroundGradientEnd=if(enabled)0xFFB48BFFL else null)}})
                                    }
                                    if(design.backgroundGradientEnd!=null){
                                        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                                            for(value in listOf(0xFF000000L,0xFFFFFFFFL,0xFFFF334FL,0xFFFFD84DL,0xFF58A6FFL,0xFFB48BFFL)){
                                                Box(Modifier.size(36.dp).clip(CircleShape).background(Color(value)).border(if(design.backgroundGradientEnd==value)3.dp else 1.dp,Accent,CircleShape).clickable{updateDesign{it.copy(backgroundGradientEnd=value)}})
                                            }
                                        }
                                        KeyValueSlider(stringResource(R.string.parity15_background_gradient),design.backgroundGradientAngle,0f..360f,{v->updateDesign{it.copy(backgroundGradientAngle=v)}},{})
                                    }
                                    KeyValueSlider(stringResource(R.string.parity15_background_border),design.backgroundBorderWidth,0f..12f,{v->updateDesign{it.copy(backgroundBorderWidth=v)}},{})
                                    if(design.backgroundBorderWidth>0f){
                                        Text(stringResource(R.string.parity15_border_color))
                                        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                                            for(value in listOf(0xFF000000L,0xFFFFFFFFL,0xFFFF334FL,0xFFFFD84DL,0xFF58A6FFL,0xFFB48BFFL)){
                                                Box(Modifier.size(36.dp).clip(CircleShape).background(Color(value)).border(if(design.backgroundBorderColor==value)3.dp else 1.dp,Accent,CircleShape).clickable{updateDesign{it.copy(backgroundBorderColor=value)}})
                                            }
                                        }
                                    }
                                }
                                if(textTab=="외곽선") KeyValueSlider(stringResource(R.string.frame_text_outline),design.outlineWidth,0f..8f,{v->updateDesign{it.copy(outlineWidth=v)}},{})
                                if(textTab=="그림자") {
                                    KeyValueSlider(stringResource(R.string.frame_text_blur),design.shadowRadius,0f..12f,{v->updateDesign{it.copy(shadowRadius=v)}},{})
                                    KeyValueSlider(stringResource(R.string.frame_text_distance),design.shadowDistance,0f..12f,{v->updateDesign{it.copy(shadowDistance=v)}},{})
                                }
                            }
                            "간격" -> {
                                KeyValueSlider(stringResource(R.string.frame_text_line_spacing),design.lineSpacing,0f..30f,{v->updateDesign{it.copy(lineSpacing=v)}},{})
                                KeyValueSlider(stringResource(R.string.frame_text_letter_spacing),design.letterSpacing,-.1f.. .5f,{v->updateDesign{it.copy(letterSpacing=v)}},{})
                            }
                            "텍스트 상자" -> {
                                KeyValueSlider("X",draft.x,0f..1f,{v->updateTextDraft{it.withBasePosition(v,it.y)}},{})
                                KeyValueSlider("Y",draft.y,0f..1f,{v->updateTextDraft{it.withBasePosition(it.x,v)}},{})
                                if(!draft.sticker){
                                    TextButton(onClick={updateTextDraft{it.withBasePosition(project.defaultTextPosition.x,project.defaultTextPosition.y)}}){Text(stringResource(R.string.frame_text_use_default_position))}
                                    Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.frame_text_save_default_position),Modifier.weight(1f));androidx.compose.material3.Switch(saveTextPosition,{saveTextPosition=it})}
                                    Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.frame_text_apply_all_positions),Modifier.weight(1f));androidx.compose.material3.Switch(applyTextPositionToAll,{applyTextPositionToAll=it})}
                                }
                                KeyValueSlider(stringResource(R.string.android_shared_ui_036),draft.scale,.35f..2f,{v->updateTextDraft{it.copy(scale=v)}},{})
                                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                                    for((value,label) in listOf("left" to "←","center" to "↔","right" to "→")) {
                                        androidx.compose.material3.FilterChip(selected=draft.alignment==value,onClick={updateTextDraft{it.copy(alignment=value)}},label={Text(label)})
                                    }
                                }
                            }
                            "고급" -> {
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text(stringResource(R.string.frame_text_bold),Modifier.weight(1f))
                                    androidx.compose.material3.Switch(checked=design.bold?: (draft.style!="cinema"),onCheckedChange={v->updateDesign{it.copy(bold=v)}})
                                }
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text(stringResource(R.string.frame_text_italic),Modifier.weight(1f))
                                    androidx.compose.material3.Switch(checked=design.italic,onCheckedChange={v->updateDesign{it.copy(italic=v)}})
                                }
                                Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.frame_text_gradient),Modifier.weight(1f));androidx.compose.material3.Switch(design.gradientEnd!=null,{v->updateDesign{it.copy(gradientEnd=if(v)0xFFBAA8FFL else null)}})}
                                if(design.gradientEnd!=null){
                                    Row(horizontalArrangement=Arrangement.spacedBy(4.dp)){
                                        for(c in listOf(0xFFFFFFFFL,0xFFBAA8FFL,0xFFFF5577L,0xFFFFD166L,0xFF59A6FFL))androidx.compose.material3.FilterChip(design.gradientEnd==c,{updateDesign{it.copy(gradientEnd=c)}},{Box(Modifier.size(18.dp).background(Color(c)))})
                                    }
                                    KeyValueSlider(stringResource(R.string.frame_text_gradient_angle),design.gradientAngle,-180f..180f,{v->updateDesign{it.copy(gradientAngle=v)}},{})
                                }
                                KeyValueSlider(stringResource(R.string.frame_text_curve),design.curve,-80f..80f,{v->updateDesign{it.copy(curve=v)}},{})
                                TextButton(onClick={textTab="키프레임"}) { FrameKeyframeIcon(false,null,Accent,Modifier.size(22.dp));Text(stringResource(R.string.tool_order_keyframes)) }
                                TextButton(onClick={textTab="시간"}) { Text(stringResource(AndroidToolbarTool.TIME.titleRes)) }
                            }
                        }
                    }
                } else if (textTab == "키프레임") {
                    val keyTime = playhead.toDouble().coerceIn(draft.start, draft.end)
                    val pose = draft.poseAt(keyTime)
                    val existing = draft.keyframes.any { kotlin.math.abs(it.time - keyTime) < 0.002 }
                    Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                        TextButton(enabled=!dictation.busy,onClick={player.pause();showOverlayTracking=true}){Text(stringResource(R.string.advanced_track_subject))}
                        if(showOverlayTracking)OverlayTrackingWorkspace(project,draft,repository,playhead.toDouble(),{showOverlayTracking=false},onError){updated->
                            recordKeyChange{updated};showOverlayTracking=false
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            TextButton(enabled = draftUndo.isNotEmpty(), onClick = {
                                draftOverlay?.let { draftRedo.add(it) }; draftOverlay = draftUndo.removeAt(draftUndo.lastIndex)
                            }) { Text(stringResource(R.string.android_shared_ui_020)) }
                            TextButton(enabled = draftRedo.isNotEmpty(), onClick = {
                                draftOverlay?.let { draftUndo.add(it) }; draftOverlay = draftRedo.removeAt(draftRedo.lastIndex)
                            }) { Text(stringResource(R.string.android_shared_ui_004)) }
                            TextButton(onClick = {
                                recordKeyChange { item ->
                                    if (existing) item.copy(keyframes = item.keyframes.filter { kotlin.math.abs(it.time - keyTime) >= 0.002 })
                                    else item.withKey(keyTime, pose)
                                }
                            }) { FrameKeyframeIcon(existing,null,Accent,Modifier.size(22.dp));Text(stringResource(if(existing)R.string.parity_key_remove else R.string.parity_key_add)) }
                        }
                        Slider(value = keyTime.toFloat(), valueRange = draft.start.toFloat()..maxOf(draft.start.toFloat() + 0.001f, draft.end.toFloat()),
                            onValueChange = { if (project.duration > 0) seekToTimeline((it / project.duration).toFloat()) })
                        Row(Modifier.horizontalScroll(rememberScrollState())) {
                            draft.keyframes.forEach { key ->
                                TextButton(onClick = { seekToTimeline((key.time / project.duration).toFloat()) }) { Text(key.time.timeLabel()) }
                            }
                        }
                        fun resetPose() = recordKeyChange { it.withKey(keyTime, com.jongseowon.frameeditor.model.TextPose(0.5f, 0.5f)) }
                        TextButton(onClick = { resetPose() }) { Text(stringResource(R.string.l10n_reset)) }
                        KeyValueSlider("X", pose.x, 0f..1f, { value -> adjustKey { it.copy(x = value) } }, ::finishKeyAdjustment)
                        KeyValueSlider("Y", pose.y, 0f..1f, { value -> adjustKey { it.copy(y = value) } }, ::finishKeyAdjustment)
                        KeyValueSlider(stringResource(R.string.l10n_size), pose.scale, 0.35f..(if (draft.sticker) 10f else 2f), { value -> adjustKey { it.copy(scale = value) } }, ::finishKeyAdjustment)
                        KeyValueSlider(stringResource(R.string.l10n_rotation), pose.rotation, -360f..360f, { value -> adjustKey { it.copy(rotation = value) } }, ::finishKeyAdjustment)
                        KeyValueSlider(stringResource(R.string.l10n_opacity), pose.opacity, 0f..1f, { value -> adjustKey { it.copy(opacity = value) } }, ::finishKeyAdjustment)
                    }
                } else if (textTab == "시간") {
                    val duration = project.duration.toFloat().coerceAtLeast(0.001f)
                    val minSpan = minOf(0.05f, duration)
                    Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                        KeyValueSlider(stringResource(R.string.l10n_start), draft.start.toFloat(), 0f..maxOf(0f, draft.end.toFloat() - minSpan),
                            { value -> updateTextDraft { it.copy(start = value.toDouble().coerceIn(0.0, maxOf(0.0, it.end - minSpan)), keyframes = it.keyframes.filter { key -> key.time >= value.toDouble() }) } }, {})
                        KeyValueSlider(stringResource(R.string.l10n_end), draft.end.toFloat(), minOf(duration, draft.start.toFloat() + minSpan)..duration,
                            { value -> updateTextDraft { it.copy(end = value.toDouble(), keyframes = it.keyframes.filter { key -> key.time <= value.toDouble() }) } }, {})
                        val savedLayer=project.overlays.any { it.id==draft.id }
                        if(savedLayer) TextButton(enabled=draft.splitAt(playhead.toDouble())!=null && (draft.text.isNotBlank()||draft.imageFile!=null),onClick={
                            val parts=draft.copy(text=textDraft.trim()).splitAt(playhead.toDouble())
                            if(parts!=null && commit(project.copy(overlays=project.overlays.flatMap { if(it.id==draft.id)listOf(parts.first,parts.second)else listOf(it) })))closeTextMode(false)
                        }) { Text(stringResource(R.string.parity_completion_split_overlay)) }
                        if (project.overlays.any { it.id == draft.id }) TextButton(onClick = {
                            commit(project.copy(overlays = project.overlays.filterNot { it.id == draft.id }))
                            closeTextMode(false)
                        }) { Text(stringResource(R.string.android_shared_ui_039), color = Color.Red) }
                    }
                } else {
                    if (textTab == "애니메이션") {
                        Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            listOf("인" to stringResource(R.string.l10n_start), "아웃" to stringResource(R.string.l10n_end), "루프" to stringResource(R.string.l10n_loop)).forEach { (part, label) ->
                                val active = animationTab == part
                                TextButton(modifier = Modifier.weight(1f).background(if (active) Accent.copy(alpha = 0.12f) else Elevated, RoundedCornerShape(8.dp)),
                                    onClick = { animationTab = part; animationPreviewSeconds = 0f; animationPreviewRevision++ }) {
                                    Text(label, color = if (active) Accent else SecondaryText, fontSize = 12.sp)
                                }
                            }
                        }
                        TextButton(enabled = animationPreviewDuration > 0, onClick = { animationPreviewSeconds = 0f; animationPreviewRevision++ }) {
                            Text(stringResource(R.string.android_shared_ui_050), fontSize = 12.sp, color = Accent)
                        }
                    }
                    androidx.compose.runtime.key(textTab) {
                        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            when (textTab) {
                                "스타일" -> listOf(stringResource(R.string.l10n_default_style) to "default", stringResource(R.string.l10n_clean_style) to "clean", stringResource(R.string.l10n_paper_style) to "paper", stringResource(R.string.l10n_violet_style) to "violet", stringResource(R.string.l10n_cinema_style) to "cinema").forEach { (label, value) ->
                                    TextFormatCard(label, draft.style == value, onClick = {
                                        updateTextDraft { it.copy(style = value, color = if (value == "paper") 0xFF1F1F1FL else 0xFFFFFFFFL) }
                                    }) {
                                        Text("Aa", color = if (value == "paper") Color(0xFF1F1F1F) else Color.White,
                                            fontSize = 20.sp, fontWeight = textStyleWeight(value),
                                            modifier = Modifier.background(textStyleBackground(value), RoundedCornerShape(4.dp)).padding(horizontal = 7.dp))
                                    }
                                }
                                "색상" -> listOf(stringResource(R.string.l10n_white) to 0xFFFFFFFFL, stringResource(R.string.l10n_black_color) to 0xFF000000L, stringResource(R.string.l10n_red) to 0xFFFF334FL,
                                    stringResource(R.string.l10n_orange) to 0xFFFF8C42L, stringResource(R.string.l10n_yellow) to 0xFFFFD84DL, stringResource(R.string.l10n_green) to 0xFF73DC82L, stringResource(R.string.l10n_blue) to 0xFF58A6FFL, stringResource(R.string.l10n_purple) to 0xFFB48BFFL).forEach { (label, value) ->
                                    TextFormatCard(label, draft.color == value, onClick = { updateTextDraft { it.copy(color = value) } }) {
                                        Box(Modifier.size(28.dp).background(Color(value), CircleShape).border(1.dp, SecondaryText, CircleShape))
                                    }
                                }
                                "글꼴" -> listOf(stringResource(R.string.l10n_system_font) to "system", stringResource(R.string.l10n_serif_font) to "serif", stringResource(R.string.l10n_mono_font) to "mono").forEach { (label, value) ->
                                    TextFormatCard(label, draft.font == value, onClick = { updateTextDraft { it.copy(font = value) } }) {
                                        Text("Aa", color = MainText, fontSize = 22.sp, fontFamily = textFontFamily(value))
                                    }
                                }
                                "정렬" -> listOf(stringResource(R.string.l10n_left) to "left", stringResource(R.string.l10n_center) to "center", stringResource(R.string.l10n_right) to "right").forEach { (label, value) ->
                                    TextFormatCard(label, draft.alignment == value, onClick = { updateTextDraft { it.copy(alignment = value) } }) {
                                        Column(Modifier.width(28.dp), horizontalAlignment = when (value) {
                                            "left" -> Alignment.Start
                                            "right" -> Alignment.End
                                            else -> Alignment.CenterHorizontally
                                        }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            listOf(26, 16, 21).forEach { w -> Box(Modifier.width(w.dp).height(2.dp).background(MainText, CircleShape)) }
                                        }
                                    }
                                }
                                "애니메이션" -> {
                                    val options = if (animationTab == "루프") listOf(stringResource(R.string.l10n_none) to "none", stringResource(R.string.l10n_pulse) to "pulse", stringResource(R.string.l10n_float) to "float", stringResource(R.string.l10n_blink) to "blink")
                                    else listOf(stringResource(R.string.l10n_none) to "none", stringResource(R.string.l10n_fade) to "fade", stringResource(R.string.l10n_zoom) to "zoom", stringResource(R.string.l10n_left) to "left", stringResource(R.string.l10n_right) to "right", stringResource(R.string.l10n_up) to "up", stringResource(R.string.l10n_down) to "down")
                                    options.forEach { (label, value) ->
                                        val current = when (animationTab) { "인" -> draft.animationIn; "아웃" -> draft.animationOut; else -> draft.animationLoop }
                                        TextFormatCard(label, current == value, onClick = {
                                            updateTextDraft {
                                                when (animationTab) {
                                                    "인" -> it.copy(animationIn = value)
                                                    "아웃" -> it.copy(animationOut = value)
                                                    else -> it.copy(animationLoop = value)
                                                }
                                            }
                                            animationPreviewSeconds = 0f; animationPreviewRevision++
                                        }) { Text(when (value) {
                                            "none" -> "—"; "left" -> "←"; "right" -> "→"; "up" -> "↑"; "down" -> "↓"
                                            "zoom" -> "↗"; "pulse" -> "♡"; "float" -> "≈"; "blink" -> "✦"; else -> "◐"
                                        }, color = MainText, fontSize = 20.sp) }
                                    }
                                }
                            }
                        }
                    }
                }
                if(textTab=="글꼴"){
                    Row(verticalAlignment=Alignment.CenterVertically){
                        TextButton(enabled=!fontBusy,onClick={fontPicker.launch(arrayOf("*/*"))}){Text(stringResource(R.string.frame_font_import))}
                        if(fontBusy)CircularProgressIndicator(Modifier.size(18.dp))
                        if(draft.font.startsWith("asset:"))Text(stringResource(R.string.frame_font_custom),fontSize=11.sp,color=Accent)
                    }
                }
                if (textTab == "글꼴") Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.android_shared_ui_036), color = MainText, fontSize = 12.sp)
                    Slider(value = draft.fontSize.coerceIn(8f, 96f), onValueChange = { value -> updateTextDraft { it.copy(fontSize = value) } }, modifier = Modifier.weight(1f), valueRange = 8f..96f)
                    Text("${draft.fontSize.toInt()}", color = Accent, fontSize = 12.sp)
                    TextButton(onClick = { updateTextDraft { it.copy(fontSize = 24f) } }) { Text(stringResource(R.string.android_shared_ui_034), fontSize = 11.sp) }
                }
            }
        }
        FrameEditorSplit(if(draft.sticker)"sticker-detail" else "text",preview={modifier->
            Column(modifier){
                preview(Modifier.weight(1f).fillMaxWidth())
                EditorModeTransport(playhead,project.duration,showPause,seekToTimeline,{togglePreviewPlayback()},enabled=!dictation.busy)
            }
        },panel=panel,initialPanelFraction=if(textTab=="입력"&&!draft.sticker).40f else .65f)
    } else {
        val normalWorkspace:@Composable (@Composable ()->Unit)->Unit={toolbar->
        if (landscape) {
        Row(Modifier.fillMaxSize().background(Background).padding(bottom = 4.dp)) {
            Column(Modifier.weight(1.15f).fillMaxHeight()) {
                previewSurface(player, previewClip, project, repository, playhead, { startTextMode() }, Modifier.weight(1f).fillMaxWidth(), onOverlaySelect = { if(practiceProgress!=null)startTextMode(it)else selectTrack(it.id) }, trimPreview=trimPreview, tutorialTextHighlight = tutorialHighlights && practiceProgress?.current == AndroidTutorialStep.TEXT)
                playbackControls(player, showPause, playhead, project, selected, onSeek = seekToTimeline,
                    onTogglePlayback={togglePreviewPlayback()},onToggleKey={toggleWorkspaceKey()},onOpenMotion={openSelectedMotion()},trackKeyEnabled=trackKeyEnabled,trackKeyState=trackHasKey,canOpenTrackKey=trackOverlay!=null||trackAudio!=null||trackOriginal!=null||(trackPip!=null&&trackPip.layout==null&&!project.trackState(trackPip.id).locked&&!project.trackState(trackPip.id).hidden),zoom=zoom,onZoom={zoom=it},laneDensity=laneDensity,onDensity={laneDensity=it},waveform=waveformVisible,onWaveform={waveformVisible=it},fitZoom=fitZoom,collapsedGroups=collapsedGroups,onToggleGroup={group->collapsedGroups=ArrayList(if(group in collapsedGroups)collapsedGroups-group else collapsedGroups+group)})
            }
            Column(Modifier.weight(1f).fillMaxHeight()) {
                editorHeader(project, undoStack, redoStack, onBack, { player.pause(); onPreferences() }, onUndo = ::undoEditor, onRedo = ::redoEditor, onExport = { requestExport = true },
                    onPreviewSettings={ player.pause();requestProxy=true }, onPreviewOriginals={commit(project.copy(proxySources=emptySet()))},
                    onTemplate={player.pause();showProjectTemplate=true}, canPreview=(project.clips+project.videoLayers.map{it.clip}).any{!it.isImage}, canSettings=practiceProgress==null)
                toolbar()
        if(selectedTrackId!=null) selectedTrackToolbar()
                toolPanel(project, selected, activeTool, toolOrder, practiceProgress, tutorialHighlights, onTool = { activeTool = it }, onImport = onImport, onSplit = {
                    selected?.let { clip -> splitClip(project, clip, playhead)?.let { updated -> commit(updated) } }
                }, onDuplicate = { selected?.let { clip ->
                    val i = project.clips.indexOf(clip)
                    if (i >= 0) commit(project.copy(clips = project.clips.toMutableList().apply { add(i + 1, clip.copy(id = java.util.UUID.randomUUID().toString().uppercase())) }))
                } }, onTrimStart = { selected?.let { trimClip(project, it, playhead, true)?.let { updated -> commit(updated) } } }, onTrimEnd = { selected?.let { trimClip(project, it, playhead, false)?.let { updated -> commit(updated) } } }, onDelete = {
                    selected?.let(::requestMainClipDeletion)
                }, onSpeed = { clip, speed ->
                    val source = index.locate(playhead.toDouble())
                    val updated = project.copy(clips = project.clips.map { if (it.id == clip.id) it.copy(speed = speed.toDouble(),speedCurve=null) else it })
                    source?.let { playhead = (MainClipIndex(updated.clips).global(it.clip.id, it.source) ?: 0.0).toFloat() }
                    commit(updated)
                }, onUndo = {
                    if (undoStack.isNotEmpty()) {
                        val previous=undoStack.removeLast(); redoStack.addLast(ProjectSnapshot.of(project))
                        if (!commit(previous.applyTo(project), false)) { redoStack.removeLast(); undoStack.addLast(previous) }
                    }
                }, onRedo = {
                    if (redoStack.isNotEmpty()) {
                        val next=redoStack.removeLast(); undoStack.addLast(ProjectSnapshot.of(project))
                        if (!commit(next.applyTo(project), false)) { undoStack.removeLast(); redoStack.addLast(next) }
                    }
                }, landscape = true)
                timelinePanel(project, repository, selectedId, zoom, playhead, landscape = true, onDragBegin = { player.pause() }, onZoom = { zoom = it }, onSelect = { id -> selectTimelineClip(id) }, onClearSelection={clearTimelineSelection()}, onMove = { id, delta ->
                    val from = project.clips.indexOfFirst { it.id == id }
                    val to = (from + delta).coerceIn(0, project.clips.lastIndex)
                    if (from >= 0 && from != to) commit(project.moveMainUnit(id,to))
                }, onSeek = seekToTimeline, onTextSelect = { if(practiceProgress!=null)startTextMode(it) else selectTrack(it.id) }, snapStrength = snapStrength, laneDensity=laneDensity, waveformVisible=waveformVisible,onImport=onImport, onAudioSelect = { if(practiceProgress!=null)openAudioDetail(it,0) else selectTrack(it) }, onPipSelect = { selectTrack(it);if(practiceProgress!=null)requestPip=it }, selectedTrackId=selectedTrackId,collapsedGroups=collapsedGroups,onFitZoom={fitZoom=it},onTrimEdge={id,leading,delta->trimSelectedEdge(id,leading,delta)},onTrimPreview={id,leading,delta->previewTrim(id,leading,delta)},onLayerTrim={id,leading,edge->commit(project.trimLayerTimelineEdge(id,leading,edge))},onManageTracks={showTrackManager=true},onLaneDrop={id,lane,delta->commit(project.dragLaneItem(id,lane,delta))},onTransition={id->selectTimelineClip(id);requestTransition=id},
                    onAudioMove = { item, delta -> commit(project.copy(audio = project.audio.map { if (it.id == item.id) it.moveBy(delta, project.duration) else it })) },
                    onPipMove = { item, delta -> commit(project.copy(videoLayers = project.videoLayers.map { if (it.id == item.id) it.copy(start = (it.start + delta).coerceIn(0.0, (project.duration - it.clip.duration).coerceAtLeast(0.0))) else it })) },
                    onTextMove = { item, delta -> commit(project.copy(overlays = project.overlays.map { if (it.id == item.id) it.moveBy(delta, project.duration) else it })) },
                    modifier = Modifier.weight(1f).tutorialHighlight(tutorialHighlights && practiceProgress?.current == AndroidTutorialStep.SCRUB))
            }
        }
    } else Column(Modifier.fillMaxSize().background(Background)) {
        editorHeader(project, undoStack, redoStack, onBack, { player.pause(); onPreferences() }, onUndo = ::undoEditor, onRedo = ::redoEditor, onExport = { requestExport = true },
                    onPreviewSettings={ player.pause();requestProxy=true }, onPreviewOriginals={commit(project.copy(proxySources=emptySet()))},
                    onTemplate={player.pause();showProjectTemplate=true}, canPreview=(project.clips+project.videoLayers.map{it.clip}).any{!it.isImage}, canSettings=practiceProgress==null)
        previewSurface(player, previewClip, project, repository, playhead, { startTextMode() }, Modifier.fillMaxWidth().weight(previewFraction), onOverlaySelect = { if(practiceProgress!=null)startTextMode(it)else selectTrack(it.id) }, trimPreview=trimPreview, tutorialTextHighlight = tutorialHighlights && practiceProgress?.current == AndroidTutorialStep.TEXT)
        WorkspaceResizeHandle(onDelta={previewFraction=(previewFraction+it/600f).coerceIn(.22f,.72f)})
        playbackControls(player, showPause, playhead, project, selected, onSeek = seekToTimeline,
                    onTogglePlayback={togglePreviewPlayback()},onToggleKey={toggleWorkspaceKey()},onOpenMotion={openSelectedMotion()},trackKeyEnabled=trackKeyEnabled,trackKeyState=trackHasKey,canOpenTrackKey=trackOverlay!=null||trackAudio!=null||trackOriginal!=null||(trackPip!=null&&trackPip.layout==null&&!project.trackState(trackPip.id).locked&&!project.trackState(trackPip.id).hidden),zoom=zoom,onZoom={zoom=it},laneDensity=laneDensity,onDensity={laneDensity=it},waveform=waveformVisible,onWaveform={waveformVisible=it},fitZoom=fitZoom,collapsedGroups=collapsedGroups,onToggleGroup={group->collapsedGroups=ArrayList(if(group in collapsedGroups)collapsedGroups-group else collapsedGroups+group)})
        toolbar()
        if(selectedTrackId!=null) selectedTrackToolbar()
        toolPanel(project, selected, activeTool, toolOrder, practiceProgress, tutorialHighlights, onTool = { activeTool = it }, onImport = onImport, onSplit = {
            selected?.let { clip -> splitClip(project, clip, playhead)?.let { updated -> commit(updated) } }
        }, onDuplicate = { selected?.let { clip ->
                    val i = project.clips.indexOf(clip)
                    if (i >= 0) commit(project.copy(clips = project.clips.toMutableList().apply { add(i + 1, clip.copy(id = java.util.UUID.randomUUID().toString().uppercase())) }))
                } }, onTrimStart = { selected?.let { trimClip(project, it, playhead, true)?.let { updated -> commit(updated) } } }, onTrimEnd = { selected?.let { trimClip(project, it, playhead, false)?.let { updated -> commit(updated) } } }, onDelete = {
            selected?.let(::requestMainClipDeletion)
        }, onSpeed = { clip, speed ->
                    val source = index.locate(playhead.toDouble())
                    val updated = project.copy(clips = project.clips.map { if (it.id == clip.id) it.copy(speed = speed.toDouble(),speedCurve=null) else it })
                    source?.let { playhead = (MainClipIndex(updated.clips).global(it.clip.id, it.source) ?: 0.0).toFloat() }
                    commit(updated)
                }, onUndo = {
            if (undoStack.isNotEmpty()) {
                        val previous=undoStack.removeLast(); redoStack.addLast(ProjectSnapshot.of(project))
                        if (!commit(previous.applyTo(project), false)) { redoStack.removeLast(); undoStack.addLast(previous) }
                    }
        }, onRedo = {
            if (redoStack.isNotEmpty()) {
                        val next=redoStack.removeLast(); undoStack.addLast(ProjectSnapshot.of(project))
                        if (!commit(next.applyTo(project), false)) { undoStack.removeLast(); redoStack.addLast(next) }
                    }
        }, landscape = false)
        timelinePanel(project, repository, selectedId, zoom, playhead, landscape = false, onDragBegin = { player.pause() }, onZoom = { zoom = it }, onSelect = { id -> selectTimelineClip(id) }, onClearSelection={clearTimelineSelection()}, onMove = { id, delta ->
            val from = project.clips.indexOfFirst { it.id == id }
            val to = (from + delta).coerceIn(0, project.clips.lastIndex)
            if (from >= 0 && from != to) commit(project.moveMainUnit(id,to))
        }, onSeek = seekToTimeline, onTextSelect = { if(practiceProgress!=null)startTextMode(it) else selectTrack(it.id) }, snapStrength = snapStrength, laneDensity=laneDensity, waveformVisible=waveformVisible,onImport=onImport, onAudioSelect = { if(practiceProgress!=null)openAudioDetail(it,0) else selectTrack(it) }, onPipSelect = { selectTrack(it);if(practiceProgress!=null)requestPip=it }, selectedTrackId=selectedTrackId,collapsedGroups=collapsedGroups,onFitZoom={fitZoom=it},onTrimEdge={id,leading,delta->trimSelectedEdge(id,leading,delta)},onTrimPreview={id,leading,delta->previewTrim(id,leading,delta)},onLayerTrim={id,leading,edge->commit(project.trimLayerTimelineEdge(id,leading,edge))},onManageTracks={showTrackManager=true},onLaneDrop={id,lane,delta->commit(project.dragLaneItem(id,lane,delta))},onTransition={id->selectTimelineClip(id);requestTransition=id},
                    onAudioMove = { item, delta -> commit(project.copy(audio = project.audio.map { if (it.id == item.id) it.moveBy(delta, project.duration) else it })) },
                    onPipMove = { item, delta -> commit(project.copy(videoLayers = project.videoLayers.map { if (it.id == item.id) it.copy(start = (it.start + delta).coerceIn(0.0, (project.duration - it.clip.duration).coerceAtLeast(0.0))) else it })) },
            onTextMove = { item, delta -> commit(project.copy(overlays = project.overlays.map { if (it.id == item.id) it.moveBy(delta, project.duration) else it })) },
            modifier = Modifier.fillMaxWidth().weight(1f-previewFraction).tutorialHighlight(tutorialHighlights && practiceProgress?.current == AndroidTutorialStep.SCRUB))
    }
        }
        AdvancedEditorTools(project, selected, playhead, repository, toolOrder, practiceProgress, tutorialHighlights, onTutorialTip, { player.pause() }, { commit(it) }, { startTextMode(it) }, onError, onExport, requestExport, { requestExport = false }, requestAudio, { requestAudio = null }, requestPip, { requestPip = null }, { activeTool = it }, onImport, { startTextMode() }, requestDrawing, { requestDrawing=null }, contextual=activeTool=="편집", onBasicAction={basicVideoAction(it)}, requestedMotion=requestMotion, clearMotionRequest={requestMotion=false},requestedTransition=requestTransition,clearTransitionRequest={requestTransition=null},requestedPipTool=requestPipTool,requestedSubtitleAction=requestSubtitleAction,clearSubtitleAction={requestSubtitleAction=null},showToolbar=selectedTrackId==null,requestedAudioTab=requestAudioTab,requestedProxy=requestProxy,clearProxyRequest={requestProxy=false},requestedSticker=requestSticker,clearStickerRequest={requestSticker=null},editorContent=normalWorkspace,modePreview={modifier->
            Column(modifier){
                previewSurface(player,previewClip,project,repository,playhead,{},Modifier.weight(1f).fillMaxWidth(),showAdd=false,showSelection=false)
                EditorModeTransport(playhead,project.duration,showPause,seekToTimeline,{togglePreviewPlayback()})
            }
        },onLayerSelected={selectTrack(it)},onLayerCreation={clearTimelineSelection()},onManageLayers={showTrackManager=true},onPreviewOwnershipChanged={owns->detailOwnsPreview=owns})
    }
    editorNotice?.let { (_,message) ->
        androidx.compose.material3.Surface(Modifier.align(Alignment.BottomCenter).padding(bottom=12.dp,start=16.dp,end=16.dp).testTag("editor-snackbar"),
            color=Elevated,shape=RoundedCornerShape(12.dp),shadowElevation=2.dp) {
            Row(Modifier.padding(horizontal=14.dp,vertical=10.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
                Icon(Icons.Rounded.Check,null,tint=Accent,modifier=Modifier.size(16.dp))
                Text(message,color=MainText,fontSize=12.sp)
            }
        }
    }
    }
    if(showTrackManager) TrackManagementWorkspace(project,selectedTrackId,onClose={showTrackManager=false},onChange={commit(it)})
    if(showProjectTemplate) ProjectTemplateWorkspace(project,onClose={showProjectTemplate=false},onApply={template,title->
        if(commit(template.apply(project,title)))showProjectTemplate=false
    })
}

@Composable
private fun ClipTile(clip: EditClip, media: File, selected: Boolean, width: androidx.compose.ui.unit.Dp,
                     fullWidthPx: Double, densityViewportWidthPx: Double,
                     modifier: Modifier = Modifier, visibleFrom: Double = 0.0, visibleTo: Double = 1.0, hasOriginalAudio: Boolean = false, onTrim:((Boolean,Float)->Unit)?=null,onTrimBegin:()->Unit={},onTrimPreview:((Boolean,Float?)->Unit)?=null,compoundName:String?=null,snapStrength:SnapStrength=SnapStrength.OFF,trimLeadingAllowed:Boolean=true,trimTrailingAllowed:Boolean=true,trimAnchorOverride:((Boolean)->List<Double>)?=null,onTrimGuide:((Boolean,Double?)->Unit)?=null,onSelect: () -> Unit) {
    val shape = RoundedCornerShape(7.dp)
    val density = LocalDensity.current
    val sourceDuration = if (clip.isImage) .05 else clip.end - clip.start
    val spacing = if (clip.isImage) 100.0 else TimelineFilmstrip.spacing(sourceDuration, media.length())
    val cells = remember(sourceDuration, fullWidthPx, visibleFrom, visibleTo, densityViewportWidthPx, density.density, spacing) {
        TimelineFilmstrip.visible(sourceDuration, fullWidthPx, fullWidthPx * visibleFrom,
            fullWidthPx * (visibleTo - visibleFrom), densityViewportWidthPx, density.density.toDouble(), spacing)
    }
    // One retriever for the visible cells of this clip, rather than one decoder per cell.
    val times = remember(clip.start, clip.end, clip.speed, clip.speedCurve, clip.isImage, cells) {
        cells.map { cell -> if (clip.isImage) 0L else (clip.timeMap.sourceAt(clip.duration * cell.fraction)
            .coerceIn(clip.start, clip.end) * 1_000_000).toLong() }
    }
    val thumbnails = clipThumbnails(media, times.distinct(), clip.isImage, precise = true)
    Box(
        modifier.width(width).fillMaxHeight().clip(shape).background(Elevated)
            .border(if (selected) 2.dp else 1.dp, if (selected) Accent else SecondaryText.copy(alpha = .36f), shape)
            .semantics { this.selected=selected; onClick { onSelect(); true } }.testTag("timeline-clip-"+clip.id),
    ) {
        for ((i, cell) in cells.withIndex()) {
            val time = times[i]
            key(cell.index, time) {
                val frame = thumbnails[time]
                ClipThumbnail(frame, Modifier.offset { IntOffset(cell.left, 0) }
                    .wrapContentWidth(Alignment.Start, unbounded = true)
                    .width(with(density) { (cell.right - cell.left).toDp() }).fillMaxHeight(),
                    clip.appearance.pose.rotation, clip.appearance.mirror, showPlaceholder = false)
            }
        }
        if(selected && onTrim!=null) {
            val pps=fullWidthPx/clip.duration.coerceAtLeast(.000001)
            fun align(leading:Boolean,raw:Float,velocity:Float,latch:TimelineSnapLatch):Float {
                val delta=latch.resolve(raw/pps,trimAnchorOverride?.invoke(leading)?:mainTrimSnapAnchors(clip,leading),1.0/pps,density.density,velocity,snapStrength)
                return (delta*pps).toFloat()
            }
            if(visibleFrom<=.000001 && trimLeadingAllowed) TimelineTrimHandle(Modifier.align(Alignment.CenterStart),true,clip.id,onTrimBegin,{onTrimPreview?.invoke(true,it)},align={raw,v,latch->align(true,raw,v,latch)},onLatch={onTrimGuide?.invoke(true,it)}){onTrim(true,it)}
            if(visibleTo>=.999999 && trimTrailingAllowed) TimelineTrimHandle(Modifier.align(Alignment.CenterEnd),false,clip.id,onTrimBegin,{onTrimPreview?.invoke(false,it)},align={raw,v,latch->align(false,raw,v,latch)},onLatch={onTrimGuide?.invoke(false,it)}){onTrim(false,it)}
        }
        if (hasOriginalAudio && visibleTo >= .999999) {
            Box(Modifier.align(Alignment.TopEnd).padding(4.dp)
                .background(Color.Black.copy(alpha=.65f), RoundedCornerShape(4.dp)).padding(2.dp)) {
                Icon(if (clip.originalAudioDetached) Icons.Rounded.LinkOff else Icons.Rounded.Link,
                    contentDescription = null, tint = if (clip.originalAudioDetached) Color(0xFFFFA34D) else Color.White,
                    modifier = Modifier.size(12.dp))
            }
        }
        if(compoundName!=null)Text(compoundName,Modifier.align(Alignment.TopStart).background(Color.Black.copy(alpha=.7f)).padding(3.dp),fontSize=9.sp,color=Color.White,maxLines=1)
        if (visibleFrom <= 0.000001) {
            Box(Modifier.align(Alignment.BottomStart).padding(5.dp)
                .background(Color.Black.copy(alpha = .65f), RoundedCornerShape(4.dp)).padding(4.dp)) {
                Text(clip.duration.timeLabel(), color = Color.White, fontSize = 9.sp,
                    fontWeight = FontWeight.Medium, fontFamily = FontFamily.Monospace, maxLines = 1)
            }
        }
    }
}

@Composable
private fun TimelineTrimHandle(modifier:Modifier,leading:Boolean,id:String,onBegin:()->Unit,onPreview:(Float?)->Unit,align:(Float,Float,TimelineSnapLatch)->Float={raw,_,_->raw},onLatch:(Double?)->Unit={},onFinish:(Float)->Unit) {
    val begin=rememberUpdatedState(onBegin)
    val finish=rememberUpdatedState(onFinish)
    val preview=rememberUpdatedState(onPreview)
    val resolver=rememberUpdatedState(align)
    val guide=rememberUpdatedState(onLatch)
    val haptics=androidx.compose.ui.platform.LocalHapticFeedback.current
    var dragging by remember { mutableStateOf(false) }
    val color=if(dragging)Color(0xFFFF7777)else Accent
    Box(modifier.width(18.dp).fillMaxHeight().testTag("timeline-trim-"+id+(if(leading)"-start" else "-end"))
        .pointerInput(id,leading){
            var delta=0f;var aligned=0f;var lastSample=0L
            val latch=TimelineSnapLatch()
            try{detectHorizontalDragGestures(onDragStart={delta=0f;aligned=0f;latch.reset();lastSample=android.os.SystemClock.uptimeMillis();dragging=true;begin.value();preview.value(0f)},
                onDragEnd={dragging=false;preview.value(null);finish.value(aligned);latch.reset();guide.value(null)},
                onDragCancel={dragging=false;delta=0f;aligned=0f;latch.reset();preview.value(null);guide.value(null)}) { change,amount->
                    change.consume();delta+=amount
                    val now=android.os.SystemClock.uptimeMillis()
                    val velocity=amount*1000f/(now-lastSample).coerceIn(1L,120L)
                    lastSample=now;val previous=latch.latched
                    aligned=resolver.value(delta,velocity,latch)
                    if(latch.latched!=null&&previous!=latch.latched)haptics.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.TextHandleMove)
                    guide.value(latch.latched)
                    preview.value(aligned)
                }}finally{preview.value(null);guide.value(null)}
        },contentAlignment=Alignment.Center) {
        Box(Modifier.width(4.dp).fillMaxHeight(.72f).background(color,RoundedCornerShape(2.dp)))
    }
}

// 가시 셀만 로드하고 프레임 디코딩 수 및 캐시 크기를 제한합니다.
private val clipFrameGate = Semaphore(2)
private val clipFrameCache = object : LruCache<String, Bitmap>(16 * 1024 * 1024) {
    override fun sizeOf(key: String, value: Bitmap): Int = value.allocationByteCount
}

@Composable
private fun clipThumbnails(media: File, times: List<Long>, isImage: Boolean, precise: Boolean = false): Map<Long, Bitmap> {
    val fileKey = "${media.absolutePath}|${media.lastModified()}|${media.length()}|$isImage|$precise"
    val frames = remember(fileKey) { mutableStateMapOf<Long, Bitmap>().apply {
        for (time in times) clipFrameCache.get("$fileKey|$time")?.let { put(time, it) }
    } }
    LaunchedEffect(fileKey,times) {
        frames.keys.retainAll(times.toSet())
        for(time in times)clipFrameCache.get("$fileKey|$time")?.let{frames[time]=it}
    }
    LaunchedEffect(fileKey, times) {
        if ((!precise && Build.VERSION.SDK_INT < 27) || times.all { it in frames }) return@LaunchedEffect
        withContext(Dispatchers.IO) {
            clipFrameGate.withPermit {
                var retriever: MediaMetadataRetriever? = null
                try {
                    for (time in times.distinct()) {
                        ensureActive()
                        val key = "$fileKey|$time"
                        val bitmap = clipFrameCache.get(key) ?: if (isImage) {
                            val options = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                            android.graphics.BitmapFactory.decodeFile(media.absolutePath, options)
                            options.inSampleSize = generateSequence(1) { it * 2 }.first { maxOf(options.outWidth, options.outHeight) / it <= 256 }
                            options.inJustDecodeBounds = false
                            android.graphics.BitmapFactory.decodeFile(media.absolutePath, options)
                        } else {
                            if (retriever == null) {
                                retriever = MediaMetadataRetriever()
                                retriever.setDataSource(media.absolutePath)
                            }
                            val option = if (precise) MediaMetadataRetriever.OPTION_CLOSEST else MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                            if (Build.VERSION.SDK_INT >= 27) {
                                retriever.getScaledFrameAtTime(time, option, 160, if (precise) 160 else 120)
                            } else {
                                // API 26 has no scaled extraction. Bound the full-frame allocation first.
                                val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toLongOrNull() ?: 0
                                val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toLongOrNull() ?: 0
                                if (w in 1L..8192L && h in 1L..8192L && w * h <= 8_300_000L) {
                                    retriever.getFrameAtTime(time, option)?.let { raw ->
                                        val scale = minOf(1f, 160f / maxOf(raw.width, raw.height))
                                        val small = Bitmap.createScaledBitmap(raw, (raw.width * scale).roundToInt().coerceAtLeast(1),
                                            (raw.height * scale).roundToInt().coerceAtLeast(1), true)
                                        if (small !== raw) raw.recycle()
                                        small
                                    }
                                } else null
                            }
                        }
                        if (bitmap != null) {
                            clipFrameCache.put(key, bitmap)
                            withContext(Dispatchers.Main.immediate) { frames[time] = bitmap }
                        }
                    }
                } catch (cancelled: kotlinx.coroutines.CancellationException) {
                    throw cancelled
                } catch (_: RuntimeException) {
                    // 읽을 수 없는 원본에는 기존 자리 표시자를 유지한다.
                } finally {
                    runCatching { retriever?.release() }
                }
            }
        }
    }
    return frames
}

@Composable
private fun ClipThumbnail(bitmap: Bitmap?, modifier: Modifier, rotation: Float, mirrored: Boolean, showPlaceholder: Boolean = true) {
    BoxWithConstraints(modifier.background(Elevated).clipToBounds(), contentAlignment = Alignment.Center) {
        bitmap?.let { frame ->
            val radians = Math.toRadians(rotation.toDouble())
            val c = abs(kotlin.math.cos(radians)).toFloat()
            val sn = abs(kotlin.math.sin(radians)).toFloat()
            Image(frame.asImageBitmap(), contentDescription = null,
                modifier = Modifier.requiredSize(maxWidth*c + maxHeight*sn, maxWidth*sn + maxHeight*c)
                    .graphicsLayer { rotationZ = rotation; scaleX = if (mirrored) -1f else 1f },
                contentScale = ContentScale.Crop)
        } ?: if (showPlaceholder) Icon(Icons.Rounded.Movie, contentDescription = null, tint = SecondaryText, modifier = Modifier.size(16.dp)) else Unit
    }
}

@Composable
private fun editorHeader(
    project: EditProject,
    undoStack: ArrayDeque<ProjectSnapshot>,
    redoStack: ArrayDeque<ProjectSnapshot>,
    onBack: () -> Unit,
    onPreferences: () -> Unit,
    onUndo: () -> Unit,
    onRedo: () -> Unit,
    onExport: () -> Unit,
    onPreviewSettings:()->Unit,
    onPreviewOriginals:()->Unit,
    onTemplate:()->Unit,
    canPreview:Boolean,
    canSettings:Boolean,
) {
    var menu by remember { mutableStateOf(0) }
    Row(Modifier.fillMaxWidth().background(SurfaceColor).padding(horizontal = 8.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack, modifier = Modifier.size(44.dp)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.editor_back), tint = MainText) }
        Column(Modifier.weight(1f)) { Text(project.name, color = MainText, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1); Text(stringResource(R.string.editor_saved), color = SecondaryText, fontSize = 10.sp) }
        IconButton(onClick = onUndo, enabled = undoStack.isNotEmpty(), modifier = Modifier.size(44.dp)) { Icon(Icons.Rounded.Undo, stringResource(R.string.editor_undo), tint = if (undoStack.isNotEmpty()) MainText else SecondaryText) }
        IconButton(onClick = onRedo, enabled = redoStack.isNotEmpty(), modifier = Modifier.size(44.dp)) { Icon(Icons.Rounded.Redo, stringResource(R.string.editor_redo), tint = if (redoStack.isNotEmpty()) MainText else SecondaryText) }
        Box {
            IconButton(onClick={menu=1}, modifier=Modifier.size(44.dp)) { Icon(Icons.Rounded.MoreVert,stringResource(R.string.frame_project_options),tint=MainText,modifier=Modifier.size(19.dp)) }
            DropdownMenu(expanded=menu!=0,onDismissRequest={menu=0}) {
                if(menu==1) {
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_preview_settings))},leadingIcon={Icon(Icons.Rounded.Movie,null)},onClick={menu=2})
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_edit_settings))},enabled=canSettings,leadingIcon={Icon(Icons.Rounded.Settings,null)},onClick={menu=0;onPreferences()})
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_project_template))},enabled=project.clips.isNotEmpty(),leadingIcon={Icon(Icons.Rounded.Layers,null)},onClick={menu=0;onTemplate()})
                }else {
                    DropdownMenuItem(text={Text(stringResource(R.string.editor_back))},onClick={menu=1})
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_preview_originals))},enabled=project.proxySources.isNotEmpty(),onClick={menu=0;onPreviewOriginals()})
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_preview_proxy))},enabled=canPreview,onClick={menu=0;onPreviewSettings()})
                }
            }
        }
        Box(Modifier.size(44.dp).clip(RoundedCornerShape(14.dp)).background(Accent).clickable(onClick=onExport),contentAlignment=Alignment.Center) { Icon(Icons.Rounded.NorthEast,stringResource(R.string.editor_export),tint=AccentForeground) }
    }
}

// 메뉴 선택 상태와 실제 미리보기에서 동일한 스타일 정의를 공유합니다.
private fun textStyleBackground(style: String): Color = when (style) {
    "paper" -> Color.White
    "violet" -> Color(0xFF5731BA)
    "clean", "cinema" -> Color.Transparent
    else -> Color.Black.copy(alpha = 0.65f)
}

private fun textStyleWeight(style: String): FontWeight = when (style) {
    "clean" -> FontWeight.SemiBold
    "cinema" -> FontWeight.Normal
    else -> FontWeight.Bold
}

private fun textFontFamily(font: String): FontFamily = when (font) {
    "serif" -> FontFamily.Serif
    "mono" -> FontFamily.Monospace
    else -> FontFamily.Default
}

@Composable
private fun KeyValueSlider(label: String, value: Float, range: ClosedFloatingPointRange<Float>,
                           change: (Float) -> Unit, finish: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.width(68.dp), color = MainText, fontSize = 12.sp)
        Slider(value = value.coerceIn(range), valueRange = range, onValueChange = change,
            onValueChangeFinished = finish, modifier = Modifier.weight(1f))
        Text(String.format(Locale.US, "%.2f", value), Modifier.width(48.dp), color = Accent, fontSize = 11.sp)
    }
}

@Composable
private fun TextFormatCard(label: String, active: Boolean, onClick: () -> Unit, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Column(Modifier.width(72.dp).height(66.dp).clip(shape)
        .background(if (active) Accent.copy(alpha = 0.12f) else Elevated)
        .border(1.dp, if (active) Accent else Color.Transparent, shape)
        .clickable(onClick = onClick).semantics { this.selected = active },
        verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.height(33.dp), contentAlignment = Alignment.Center) { content() }
        Text(label, color = if (active) Accent else MainText, fontSize = 11.sp, maxLines = 1)
    }
}

@Composable
private fun previewSurface(
    player: Player,
    selected: EditClip?,
    project: EditProject,
    repository: ProjectRepository,
    playhead: Float,
    onAddText: () -> Unit,
    modifier: Modifier,
    showAdd: Boolean = true,
    suppressAnimation: Boolean = false,
    editingTextId: String? = null,
    showSelection: Boolean = true,
    canResize: Boolean = false,
    onOverlaySelect: (TextOverlay) -> Unit = {},
    onOverlayMove: (String, Float, Float) -> Unit = { _, _, _ -> },
    onOverlayResize: (TextArtworkRenderer.CornerHit, Float, Boolean) -> Unit = { _, _, _ -> },
    tutorialTextHighlight: Boolean = false,
    trimPreview:TrimPreviewFrame?=null,
) {
    BoxWithConstraints(modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        if (selected != null && repository.mediaFile(project, selected).exists()) {
            key(player){androidx.compose.ui.viewinterop.AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { viewContext -> PlayerView(viewContext).apply { this.player = player; useController = false; resizeMode = androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_FIT } },
                onRelease = { it.player = null },
                update = { if (it.player !== player) it.player = player },
            )}
        } else Column(horizontalAlignment = Alignment.CenterHorizontally) { Icon(Icons.Rounded.Movie, null, tint = Color(0xFFBAA8FF), modifier = Modifier.size(34.dp)); Text(stringResource(R.string.l10n_select_clip), color = Color.LightGray) }
        var videoSize by remember(player) { mutableStateOf(player.videoSize) }
        DisposableEffect(player) {
            val listener = object : Player.Listener {
                override fun onVideoSizeChanged(size: VideoSize) { videoSize = size }
            }
            player.addListener(listener)
            onDispose { player.removeListener(listener) }
        }
        val artworkRenderer = remember(project.id) { TextArtworkRenderer { repository.assetFile(project, it) } }
        val latestOnOverlayMove = rememberUpdatedState(onOverlayMove)
        val latestSelect = rememberUpdatedState(onOverlaySelect)
        val latestResize = rememberUpdatedState(onOverlayResize)
        val density = LocalDensity.current
        val panelWidth = with(density) { maxWidth.toPx() }.coerceAtLeast(1f)
        val panelHeight = with(density) { maxHeight.toPx() }.coerceAtLeast(1f)
        val ratio = if (videoSize.width > 0 && videoSize.height > 0)
            videoSize.width * videoSize.pixelWidthHeightRatio / videoSize.height else panelWidth / panelHeight
        val frameWidth = minOf(panelWidth, panelHeight * ratio).toInt().coerceAtLeast(1)
        val frameHeight = minOf(panelHeight, panelWidth / ratio).toInt().coerceAtLeast(1)
        val left = (panelWidth - frameWidth) / 2; val top = (panelHeight - frameHeight) / 2
        val maxCornerTouch = with(density) { 44.dp.toPx() }
        val minResizeSpan = with(density) { 12.dp.toPx() }
        Canvas(Modifier.fillMaxSize()
            .pointerInput(frameWidth, frameHeight, left, top) {
                detectTapGestures { position -> artworkRenderer.hit(position.x - left, position.y - top)?.let { latestSelect.value(it) } }
            }
            .pointerInput(editingTextId, frameWidth, frameHeight, left, top, canResize, maxCornerTouch, minResizeSpan) {
                var moving: TextOverlay? = null
                var resizing: TextArtworkRenderer.CornerHit? = null
                var translation = Offset.Zero
                fun finishResize(cancelled: Boolean) {
                    resizing?.let { hit ->
                        val factor = if (cancelled) 1f else hit.corner.resizeFactor(translation.x, translation.y, minResizeSpan)
                        latestResize.value(hit, factor, true)
                    }
                    resizing = null; moving = null; translation = Offset.Zero
                }
                try {
                    detectDragGestures(onDragStart = { position ->
                        val x = position.x - left; val y = position.y - top
                        resizing = if (canResize) artworkRenderer.hitCorner(x, y, maxCornerTouch)
                            ?.takeIf { it.item.id == editingTextId } else null
                        translation = Offset.Zero
                        moving = if (resizing == null) artworkRenderer.hit(x, y)?.takeIf { it.id == editingTextId } else null
                    }, onDragEnd = { finishResize(false) }, onDragCancel = { finishResize(true) }) { change, amount ->
                        val hit = resizing
                        if (hit != null) {
                            change.consume()
                            translation += amount
                            latestResize.value(hit, hit.corner.resizeFactor(translation.x, translation.y, minResizeSpan), false)
                        } else moving?.let { item ->
                            change.consume()
                            latestOnOverlayMove.value(item.id, amount.x / frameWidth, amount.y / frameHeight)
                        }
                    }
                } finally {
                    // 회전/창 레이아웃 변경이나 편집 화면 이탈은 미확정 크기 변경을 취소합니다.
                    finishResize(true)
                }
            }) {
            val canvas = drawContext.canvas.nativeCanvas
            val checkpoint = canvas.save()
            canvas.translate(left, top)
            artworkRenderer.draw(canvas, frameWidth, frameHeight, project.visibleOverlays(), playhead.toDouble(), editingTextId,
                suppressAnimation, preview = true, showSelection = showSelection, guideUnit = density.density)
            canvas.restoreToCount(checkpoint)
        }
        if(trimPreview!=null) TrimPreviewSurface(trimPreview,Modifier.fillMaxSize())
        if (showAdd && trimPreview==null) TextButton(onClick = onAddText, modifier = Modifier.align(Alignment.TopEnd).tutorialHighlight(tutorialTextHighlight)) { Text(stringResource(R.string.editor_add_text), color = Color.White) }
        Text(stringResource(R.string.editor_preview), Modifier.align(Alignment.BottomStart).padding(12.dp).clip(CircleShape).background(Color(0x99000000)).padding(horizontal = 10.dp, vertical = 5.dp), color = Color.White, fontSize = 10.sp)
    }
}

@Composable
private fun playbackControls(player:Player,isPlaying:Boolean,playhead:Float,project:EditProject,selected:EditClip?,
    onSeek:(Float)->Unit,onTogglePlayback:()->Unit,onToggleKey:()->Unit,onOpenMotion:()->Unit,zoom:Float,onZoom:(Float)->Unit,
    laneDensity:Int,onDensity:(Int)->Unit,waveform:Boolean,onWaveform:(Boolean)->Unit,trackKeyEnabled:Boolean?=null,trackKeyState:Boolean?=null,canOpenTrackKey:Boolean=false,
    fitZoom:Float=1f,collapsedGroups:List<String> = emptyList(),onToggleGroup:(String)->Unit={}) {
    var zoomMenu by remember{mutableStateOf(false)}
    var settingsMenu by remember{mutableIntStateOf(0)}
    val clipStart=selected?.let{MainClipIndex(project.clips).start(it.id)}
    val inside=trackKeyEnabled ?: (selected!=null&&clipStart!=null&&playhead.toDouble() in clipStart..(clipStart+selected.duration))
    val hasKey=inside && (trackKeyState ?: (selected?.let{clip->clip.appearance.keys.any{it.sourceTime in clip.start..clip.end && abs(clip.timeMap.localAt(it.sourceTime)-(playhead.toDouble()-(clipStart?:0.0)))<=1.0/60}}==true))
    val canToggle=inside && (trackKeyEnabled!=null || hasKey || selected?.appearance?.panZoomStart==null || selected?.appearance?.panZoomEnd==null)
    BoxWithConstraints(Modifier.fillMaxWidth().height(48.dp).background(SurfaceColor)) {
        val button=minOf(48.dp,maxWidth/7)
        Row(Modifier.fillMaxSize(),horizontalArrangement=Arrangement.SpaceBetween,verticalAlignment=Alignment.CenterVertically){
        Row(Modifier.width(button*2),horizontalArrangement=Arrangement.Start){
        if(canOpenTrackKey || trackKeyEnabled==null&&selected!=null) {
            val toggleColor=if(!canToggle)SecondaryText.copy(alpha=.35f) else if(hasKey)Accent else MainText
            IconButton(onClick=onToggleKey,enabled=canToggle,modifier=Modifier.size(button,44.dp)){FrameKeyframeIcon(hasKey,stringResource(if(hasKey)R.string.parity_key_remove else R.string.parity_key_add),toggleColor,Modifier.size(24.dp))}
            IconButton(onClick=onOpenMotion,modifier=Modifier.size(button,44.dp)){FrameKeyframeCurveIcon(stringResource(R.string.frame_key_detail),MainText,Modifier.size(18.dp))}
        }
        }
        Row(Modifier.width(button*3),verticalAlignment=Alignment.CenterVertically) {
            IconButton(onClick={if(project.duration>0)onSeek(((playhead-1f/30)/project.duration).toFloat())},modifier=Modifier.size(button,44.dp).testTag("frame-preview-previous")){Icon(Icons.Rounded.SkipPrevious,null,tint=SecondaryText)}
            IconButton(onClick=onTogglePlayback,enabled=project.duration>0,modifier=Modifier.size(button,44.dp).testTag("frame-preview-play").semantics { stateDescription=playhead.toDouble().timeLabel() }){
                Box(Modifier.size(minOf(38.dp,button)).background(Elevated,CircleShape),contentAlignment=Alignment.Center){Icon(if(isPlaying)Icons.Rounded.Pause else Icons.Rounded.PlayArrow,stringResource(if(isPlaying)R.string.l10n_stop else R.string.l10n_play),tint=MainText)}
            }
            IconButton(onClick={if(project.duration>0)onSeek(((playhead+1f/30)/project.duration).toFloat())},modifier=Modifier.size(button,44.dp).testTag("frame-preview-next")){Icon(Icons.Rounded.SkipNext,null,tint=SecondaryText)}
        }
        Row(Modifier.width(button*2),horizontalArrangement=Arrangement.End) {
            Box {
                IconButton(onClick={zoomMenu=true},modifier=Modifier.size(button,44.dp)){Icon(Icons.Rounded.SwapHoriz,stringResource(R.string.frame_timeline_zoom))}
                DropdownMenu(expanded=zoomMenu,onDismissRequest={zoomMenu=false}){
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_zoom_out))},onClick={onZoom((zoom/1.5f).coerceIn(.05f,16f));zoomMenu=false})
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_zoom_in))},onClick={onZoom((zoom*1.5f).coerceIn(.05f,16f));zoomMenu=false})
                    DropdownMenuItem(text={Text(stringResource(R.string.frame_zoom_fit))},onClick={onZoom(fitZoom);zoomMenu=false})
                }
            }
            Box {
                IconButton(onClick={settingsMenu=1},modifier=Modifier.size(button,44.dp)){Icon(Icons.Rounded.Tune,stringResource(R.string.frame_timeline_settings),modifier=Modifier.size(18.dp))}
                DropdownMenu(expanded=settingsMenu!=0,onDismissRequest={settingsMenu=0}){
                    when(settingsMenu) {
                        1 -> {
                            DropdownMenuItem(text={Text(stringResource(R.string.frame_waveform))},leadingIcon={Icon(Icons.Rounded.GraphicEq,null)},trailingIcon={if(waveform)Icon(Icons.Rounded.Check,null)},onClick={onWaveform(!waveform)})
                            DropdownMenuItem(text={Text(stringResource(R.string.frame_track_height))},onClick={settingsMenu=2})
                            DropdownMenuItem(text={Text(stringResource(R.string.frame_group_display))},leadingIcon={Icon(Icons.Rounded.Layers,null)},onClick={settingsMenu=3})
                        }
                        2 -> {
                            DropdownMenuItem(text={Text(stringResource(R.string.editor_back))},onClick={settingsMenu=1})
                            listOf(R.string.frame_lane_small,R.string.frame_lane_standard,R.string.frame_lane_large).forEachIndexed{i,label->
                                DropdownMenuItem(text={Text(stringResource(label))},trailingIcon={if(i==laneDensity)Icon(Icons.Rounded.Check,null)},onClick={onDensity(i);settingsMenu=0})
                            }
                        }
                        3 -> {
                            DropdownMenuItem(text={Text(stringResource(R.string.editor_back))},onClick={settingsMenu=1})
                            listOf("audio" to R.string.tool_order_audio,"text" to R.string.tool_order_group_text,"sticker" to R.string.tool_order_sticker,"pip" to R.string.tool_order_pip).forEach{(id,label)->
                                DropdownMenuItem(text={Text(stringResource(label))},trailingIcon={if(id !in collapsedGroups)Icon(Icons.Rounded.Check,null)},onClick={onToggleGroup(id)})
                            }
                            Text(stringResource(R.string.frame_group_display_hint),Modifier.padding(12.dp),fontSize=11.sp,color=SecondaryText)
                        }
                    }
                }
            }
        }
    }
    }
}
@Composable
private fun WorkspaceResizeHandle(onDelta:(Float)->Unit) {
    val latest=rememberUpdatedState(onDelta)
    val density=LocalDensity.current.density
    Box(Modifier.fillMaxWidth().height(12.dp).background(SurfaceColor).pointerInput(density){
        detectVerticalDragGestures{change,amount->change.consume();latest.value(amount/density)}
    },contentAlignment=Alignment.Center){
        Box(Modifier.width(36.dp).height(3.dp).background(SecondaryText,CircleShape))
    }
}

@Composable
internal fun EditorModeTransport(playhead:Float,duration:Double,playing:Boolean,onSeek:(Float)->Unit,onToggle:()->Unit,enabled:Boolean=true){
    Column(Modifier.fillMaxWidth().background(SurfaceColor).testTag("editor-mode-transport")){
        Slider(value=if(duration>0)(playhead/duration).toFloat().coerceIn(0f,1f)else 0f,onValueChange=onSeek,
            enabled=enabled&&duration>0,modifier=Modifier.fillMaxWidth().height(32.dp).padding(horizontal=10.dp).testTag("frame-mode-seek"))
        Row(Modifier.fillMaxWidth().height(48.dp).padding(horizontal=10.dp),verticalAlignment=Alignment.CenterVertically){
            Text(playhead.toDouble().timeLabel()+" / "+duration.timeLabel(),fontSize=10.sp,color=SecondaryText,modifier=Modifier.weight(1f))
            IconButton(enabled=enabled&&duration>0,onClick=onToggle,modifier=Modifier.size(48.dp).testTag("frame-mode-play").semantics{stateDescription=playhead.toDouble().timeLabel()}){
                Icon(if(playing)Icons.Rounded.Pause else Icons.Rounded.PlayArrow,stringResource(if(playing)R.string.l10n_stop else R.string.l10n_play),tint=MainText)
            }
            Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
internal fun timelinePanel(
    project: EditProject,
    repository: ProjectRepository,
    selectedId: String?,
    zoom: Float,
    playhead: Float,
    landscape: Boolean,
    onDragBegin: () -> Unit,
    onZoom: (Float) -> Unit,
    onSelect: (String) -> Unit,
    onClearSelection:()->Unit,
    onMove: (String, Int) -> Unit,
    onSeek: (Float) -> Unit,
    onTextSelect: (TextOverlay) -> Unit,
    onTextMove: (TextOverlay, Double) -> Unit,
    snapStrength: SnapStrength,
    laneDensity:Int,waveformVisible:Boolean,onImport:()->Unit,
    onAudioSelect: (String) -> Unit,
    onPipSelect: (String) -> Unit,
    onAudioMove: (AudioLayer, Double) -> Unit,
    onPipMove: (VideoLayer, Double) -> Unit,
    modifier: Modifier,
    selectedTrackId:String?=null,
    collapsedGroups:List<String> = emptyList(),onFitZoom:(Float)->Unit={},onTrimEdge:((String,Boolean,Double)->Unit)?=null,
    onTrimPreview:((String,Boolean,Double?)->Unit)?=null,onLayerTrim:((String,Boolean,Double)->Unit)?=null,onManageTracks:(()->Unit)?=null,
    onLaneDrop:((String,String,Double)->Unit)?=null,onTransition:((String)->Unit)?=null,
) {
    val duration = project.duration
    val density = LocalDensity.current
    val anchors = remember(project) { project.timelineAnchors() }
    val mainBoundaries = remember(project.clips) { project.mainTrimBoundaries() }
    val compoundGroups = remember(project.clips,project.compoundGroups){project.validCompounds()}
    val groupByMember = remember(compoundGroups){compoundGroups.flatMap{g->g.members.map{it to g}}.toMap()}
    var magneticGuide by remember(project.id){mutableStateOf<Double?>(null)}
    val selectedTrimLimits = remember(project,selectedTrackId) { selectedTrackId?.let { id -> project.layerTrimLimits(id,true) to project.layerTrimLimits(id,false) } }
    // Linked source audio is a projection of the video, never an additional mixer input.
    val audioFiles = remember(project.id, project.clips.map { it.fileName to it.isImage }) {
        project.clips.filterNot { it.isImage }.associate { it.fileName to repository.mediaFile(project, it) }
    }
    val audioMetadata = remember(project.id) { mutableStateMapOf<String, Boolean>() }
    LaunchedEffect(audioFiles) {
        audioMetadata.keys.retainAll(audioFiles.keys)
        for ((name,file) in audioFiles) {
            ensureActive()
            if (name !in audioMetadata) {
                val hasAudio = withContext(Dispatchers.IO) {
                    val extractor = android.media.MediaExtractor()
                    try {
                        extractor.setDataSource(file.absolutePath)
                        (0 until extractor.trackCount).any { extractor.getTrackFormat(it)
                            .getString(android.media.MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                    } catch (_: Exception) { false } finally { runCatching { extractor.release() } }
                }
                audioMetadata[name] = hasAudio
            }
        }
    }
    val originalAudioItems = linkedSourceAudioSpans(project.clips) { audioMetadata[it.fileName] == true }.map { span ->
        val clip = span.clip
        TimelineLaneItem(span.id, "", span.start, span.end, clip.appearance.originalGainKeys.filter{it.sourceTime in clip.start..clip.end}.map{span.start+clip.timeMap.localAt(it.sourceTime)},
            { onAudioSelect(span.id) }, {}, if(waveformVisible) audioFiles[clip.fileName] else null,
            clip.start, clip.end, movable = false, sourceFraction = span::sourceFraction)
    }
    val latestAnchors = rememberUpdatedState(anchors)
    val latestSnap = rememberUpdatedState(snapStrength)
    val latestZoom = rememberUpdatedState(zoom)
    val latestOnZoom = rememberUpdatedState(onZoom)
    val latestOnSeek = rememberUpdatedState(onSeek)
    val latestDragBegin = rememberUpdatedState(onDragBegin)
    val latestMove = rememberUpdatedState(onMove)
    val latestSelect=rememberUpdatedState(onSelect)
    val latestClear=rememberUpdatedState(onClearSelection)
    val latestPlayhead = rememberUpdatedState(playhead.toDouble())
    val pps = with(density) { 60.dp.toPx() } * zoom.coerceIn(.05f,16f)
    val mainHeight=listOf(42.dp,56.dp,82.dp)[laneDensity.coerceIn(0,2)]
    val layout = remember(project.clips, pps) { MainTimelineDragLayout(project.clips.map { (it.duration*pps).toFloat() }, 0f) }
    var dragSource by remember { mutableStateOf<Int?>(null) }
    var dragTarget by remember { mutableStateOf<Int?>(null) }
    var dragTime by remember { mutableStateOf(0.0) }
    var fingerX by remember { mutableFloatStateOf(0f) }
    var grabOffset by remember { mutableFloatStateOf(0f) }
    var expandedHeader by rememberSaveable{mutableStateOf(false)}
    var headerMenu by remember{mutableStateOf(false)}
    val cursorColor=Accent
    val selectedLaneId=selectedTrackId
    BoxWithConstraints(modifier.fillMaxWidth().background(SurfaceColor).clipToBounds()) {
        val header=if(expandedHeader&&maxWidth>=320.dp)176.dp else minOf(if(landscape)78.dp else 94.dp,(maxWidth-1.dp).coerceAtLeast(1.dp))
        val widthPx = with(density) { (maxWidth-header).coerceAtLeast(1.dp).toPx() }
        val fit=fitTimelineZoom(widthPx,with(density){60.dp.toPx()},duration)
        LaunchedEffect(fit){onFitZoom(fit)}
        val center = if (dragSource != null) dragTime else playhead.toDouble()
        val view = TimelineViewport(duration, pps.toDouble(), widthPx.toDouble(), center)
        val latestView = rememberUpdatedState(view)
        fun updateTarget() {
            val source = dragSource ?: return
            val origin = TimelineViewport(duration, pps.toDouble(), widthPx.toDouble(), dragTime).origin
            dragTarget = layout.target(source, (fingerX-grabOffset-origin+layout.widths[source]/2).toFloat())
        }
        LaunchedEffect(dragSource, layout, widthPx) {
            if (dragSource == null) return@LaunchedEffect
            var previous = android.os.SystemClock.uptimeMillis()
            while (dragSource != null) {
                delay(16)
                val now = android.os.SystemClock.uptimeMillis()
                val delta = MainTimelineDragLayout.edgeScroll(fingerX,widthPx,density.density,((now-previous)/1000f).coerceIn(0f,.05f))
                previous = now
                dragTime = (dragTime+delta/pps).coerceIn(0.0,duration)
                updateTarget()
            }
        }
        val cursorSnap = remember(project.id) { TimelineSnapLatch() }
        val snapHaptics = androidx.compose.ui.platform.LocalHapticFeedback.current
        fun seek(time: Double, velocity: Float = 0f) {
            if (duration <= 0) return
            val previous = cursorSnap.latched
            val snapped = cursorSnap.resolve(time,latestAnchors.value,1.0/latestView.value.pps,density.density,velocity,latestSnap.value)
            if(cursorSnap.latched!=null&&previous!=cursorSnap.latched) snapHaptics.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.TextHandleMove)
            latestOnSeek.value((snapped/duration).toFloat().coerceIn(0f,1f))
        }
        var raw by remember(project.id){mutableStateOf(0.0)}
        var gestureZoom by remember(project.id){mutableFloatStateOf(1f)}
        fun hit(x:Float):Int?{
            val position=x-latestView.value.origin
            return layout.visibleIndices(position.toFloat(),position.toFloat()+.001f).firstOrNull()
        }
        fun begin(){cursorSnap.reset();raw=latestPlayhead.value;gestureZoom=latestZoom.value;latestDragBegin.value()}
        fun pan(amount:Float,velocity:Float){
            raw=(raw-amount/latestView.value.pps).coerceIn(0.0,duration)
            seek(raw,-velocity)
        }
        fun pinchBy(scale:Float){
            gestureZoom=(gestureZoom*scale).coerceIn(.05f,16f)
            latestOnZoom.value(gestureZoom)
        }
        val rulerCallbacks=rememberUpdatedState(TimelineGestureCallbacks(
            tap={x->begin();seek(latestView.value.timeAt(x.toDouble()))},begin=::begin,pan=::pan,zoom=::pinchBy))
        val mainCallbacks=rememberUpdatedState(TimelineGestureCallbacks(
            tap={x->hit(x)?.let{latestSelect.value(project.clips[it].id)}?:latestClear.value()},
            tapPosition={point->
                val i=project.clips.indexOfFirst{it.id==selectedId}
                val marker=if(i>=0&&point.y<=with(density){26.dp.toPx()}) {
                    val clip=project.clips[i]
                    val base=layout.starts[i]/pps
                    clip.appearance.keys.filter{it.sourceTime in clip.start..clip.end}.map{base+clip.timeMap.localAt(it.sourceTime)}
                        .minByOrNull{abs(latestView.value.xAt(it)-point.x)}
                        ?.takeIf{abs(latestView.value.xAt(it)-point.x)<=with(density){14.dp.toPx()}}
                }else null
                if(marker!=null&&duration>0) {latestDragBegin.value();latestOnSeek.value((marker/duration).toFloat().coerceIn(0f,1f))}
                else hit(point.x)?.let{latestSelect.value(project.clips[it].id)}?:latestClear.value()
            },
            begin=::begin,pan=::pan,zoom=::pinchBy,canHold={hit(it)!=null&&project.tracks.states["main"]?.locked!=true},
            holdStart={point->
                hit(point)?.let{index->
                    dragTime=latestPlayhead.value;fingerX=point
                    grabOffset=(point-latestView.value.origin-layout.starts[index]).toFloat()
                    dragTarget=index;dragSource=index
                }
            },
            holdMove={x->fingerX=x;updateTarget()},
            holdEnd={cancelled->
                if(!cancelled)updateTarget()
                val from=dragSource;val to=dragTarget
                dragSource=null;dragTarget=null
                if(!cancelled&&from!=null&&to!=null&&from!=to)latestMove.value(project.clips[from].id,to-from)
            }))
        val laneCallbacks=rememberUpdatedState(TimelineGestureCallbacks(begin=::begin,pan=::pan,zoom=::pinchBy,tap={latestClear.value()}))
        val seekMarker:(Double)->Unit={time->if(duration>0){latestDragBegin.value();latestOnSeek.value((time/duration).toFloat().coerceIn(0f,1f))}}
        val tickColor = SecondaryText
        val editorLanes=remember(project){project.editorLanes()}
        val laneBounds=remember(project.id){mutableStateMapOf<String,Rect>()}
        var dropLane by remember(project.id){mutableStateOf<String?>(null)}
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().height(22.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(header).fillMaxHeight(),contentAlignment=Alignment.Center){
                    Icon(Icons.Rounded.ViewSidebar,stringResource(R.string.frame_track_controls),tint=SecondaryText,modifier=Modifier.fillMaxSize().clickable{headerMenu=true}.padding(4.dp))
                    DropdownMenu(expanded=headerMenu,onDismissRequest={headerMenu=false}){
                        DropdownMenuItem(text={Text(stringResource(R.string.frame_track_controls))},onClick={expandedHeader=!expandedHeader;headerMenu=false})
                        DropdownMenuItem(text={Text(stringResource(R.string.tool_order_add))},onClick={headerMenu=false;onImport()})
                        if(onManageTracks!=null)DropdownMenuItem(text={Text(stringResource(R.string.frame_manage_tracks))},onClick={headerMenu=false;onManageTracks()})
                    }
                }
                Canvas(Modifier.weight(1f).fillMaxHeight().testTag("timeline-ruler").timelineGesture(project.id){rulerCallbacks.value}) {
                    val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
                        color=android.graphics.Color.argb(255,(tickColor.red*255).toInt(),(tickColor.green*255).toInt(),(tickColor.blue*255).toInt())
                        textSize=9.sp.toPx();textAlign=android.graphics.Paint.Align.CENTER
                    }
                    val interval = TimelineViewport.tickInterval(pps.toDouble(),density.density.toDouble())
                    var t = kotlin.math.ceil(view.timeAt(0.0)/interval)*interval
                    while(t<=view.timeAt(size.width.toDouble())+.00001) {
                        val x=view.xAt(t).toFloat()
                        drawLine(tickColor,Offset(x,size.height-7.dp.toPx()),Offset(x,size.height),1.dp.toPx())
                        drawContext.canvas.nativeCanvas.drawText(if(interval<1)String.format(Locale.US,"%.1fs",t)else t.timeLabel(),x,10.dp.toPx(),paint)
                        t+=interval
                    }
                }
            }
            LazyColumn(Modifier.fillMaxWidth().weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)) {
                item(key="main-video") {
                    Row(Modifier.fillMaxWidth().height(mainHeight), verticalAlignment=Alignment.CenterVertically) {
                        TimelineTrackLabel(Icons.Rounded.Movie,project.tracks.states["main"]?.name?.ifBlank{null}?:stringResource(R.string.frame_main_video),header,Color(0xFF59A6FF),onManageTracks?:onImport)
                        Box(Modifier.weight(1f).fillMaxHeight().background(Elevated.copy(alpha=.6f)).clipToBounds()
                            .testTag("timeline-main").timelineGesture(project.id to project.clips.map{it.id}){mainCallbacks.value}) {
                            val source=dragSource
                            val target=dragTarget
                            // Only visible slices are composed, even for hour-long videos.
                            val visible=layout.visibleIndices((-view.origin).toFloat(),(widthPx-view.origin).toFloat())
                            val candidates=if(source==null)visible else project.clips.indices
                            for (index in candidates) {
                                if(index==source || index !in project.clips.indices) continue
                                val shift=if(source!=null && target!=null) layout.neighborOffset(source,target,index) else 0f
                                val left=view.origin+layout.starts[index]+shift
                                val w=layout.widths[index].toDouble()
                                val slice=TimelineViewport.clipSlice(left,w,widthPx.toDouble()) ?: continue
                                val clip=project.clips[index]
                                val group=groupByMember[clip.id]
                                val groupSelected=group!=null&&selectedId in group.members
                                key(clip.id) {
                                    ClipTile(clip,repository.mediaFile(project,clip),selectedId==clip.id||groupSelected,
                                        with(density){slice.width.toFloat().toDp()},
                                        fullWidthPx=w,densityViewportWidthPx=widthPx.toDouble(),
                                        modifier=Modifier.offset{xOffset(slice.left)} ,
                                        visibleFrom=slice.from,visibleTo=slice.to,hasOriginalAudio=audioMetadata[clip.fileName]==true,
                                        onTrim=if(source==null && onTrimEdge!=null&&project.tracks.states["main"]?.locked!=true) { leading,dx -> onTrimEdge(clip.id,leading,dx.toDouble()/pps) } else null,
                                        onTrimPreview={leading,dx->onTrimPreview?.invoke(clip.id,leading,dx?.toDouble()?.div(pps))},
                                        onTrimBegin=onDragBegin,snapStrength=snapStrength,compoundName=group?.name,
                                        trimLeadingAllowed=group==null||clip.id==group.members.first(),
                                        trimTrailingAllowed=group==null||clip.id==group.members.last(),
                                        trimAnchorOverride=group?.let{g->{leading->project.compoundTrimAnchors(g,leading)}},
                                        onTrimGuide={leading,delta->magneticGuide=delta?.let{(if(leading)mainBoundaries[index]else mainBoundaries[index+1])+it}},
                                        onSelect={onSelect(clip.id)})
                                }
                            }
                            if(source!=null && source in project.clips.indices) {
                                val clip=project.clips[source]
                                val slice=TimelineViewport.clipSlice((fingerX-grabOffset).toDouble(),layout.widths[source].toDouble(),widthPx.toDouble())
                                if(slice!=null) ClipTile(clip,repository.mediaFile(project,clip),true,with(density){slice.width.toFloat().toDp()},
                                    fullWidthPx=layout.widths[source].toDouble(),densityViewportWidthPx=widthPx.toDouble(),
                                    modifier=Modifier.offset{xOffset(slice.left)},visibleFrom=slice.from,visibleTo=slice.to,hasOriginalAudio=audioMetadata[clip.fileName]==true,onSelect={})
                            }
                            // 인접 경계 버튼을 실제 클립 경계 좌표에 배치하고 좁은 구간은 메뉴로 묶는다.
                            if(source==null&&onTransition!=null&&project.tracks.states["main"]?.locked!=true){
                                val gap=with(density){36.dp.toPx()}
                                val groups=mutableListOf<MutableList<Pair<Int,Float>>>()
                                for(i in 1 until project.clips.size){
                                    val x=(view.origin+layout.starts[i]).toFloat()
                                    if(x<0f||x>widthPx)continue
                                    val last=groups.lastOrNull()
                                    if(last!=null&&x-last.first().second<gap)last.add(i to x)
                                    else groups.add(mutableListOf(i to x))
                                }
                                groups.forEach{group->
                                    val id=project.clips[group.first().first-1].id
                                    key(id){
                                        var expanded by remember{mutableStateOf(false)}
                                        val center=group.first().second.coerceIn(minOf(gap/2,widthPx/2),maxOf(widthPx-gap/2,widthPx/2))
                                        Box(Modifier.align(Alignment.BottomStart).offset{xOffset((center-gap/2).coerceAtLeast(0f).toDouble())}){
                                            IconButton(onClick={if(group.size==1)onTransition(id)else expanded=true},modifier=Modifier.size(36.dp).testTag("timeline-transition-"+id)){
                                                Icon(Icons.Rounded.SwapHoriz,stringResource(R.string.tool_order_transition),tint=if(project.clips[group.first().first-1].appearance.transition!="none")Accent else Color.White,modifier=Modifier.size(20.dp))
                                            }
                                            DropdownMenu(expanded=expanded,onDismissRequest={expanded=false}){
                                                group.forEach{(i,_)->DropdownMenuItem(text={Text("$i → "+(i+1))},onClick={expanded=false;onTransition(project.clips[i-1].id)})}
                                            }
                                        }
                                    }
                                }
                            }
                            // Source key times are converted through the same speed map as the clip.
                            if(source==null) Canvas(Modifier.fillMaxSize()) {
                                for(index in visible) for(k in project.clips[index].appearance.keys) {
                                    val clip=project.clips[index]
                                    if(k.sourceTime !in clip.start..clip.end) continue
                                    val x=(view.origin+layout.starts[index]+clip.timeMap.localAt(k.sourceTime)*pps).toFloat()
                                    if(x in 0f..size.width) drawTimelineDiamond(x,12.dp.toPx(),if(selectedId==clip.id)7.dp.toPx() else 5.5.dp.toPx(),if(selectedId==clip.id && abs(playhead.toDouble()-(layout.starts[index]/pps+clip.timeMap.localAt(k.sourceTime)))<1.0/60)cursorColor else Color.White)
                                }
                            }
                        }
                    }
                }
                if ("audio" !in collapsedGroups && originalAudioItems.isNotEmpty()) item(key="original-audio") {
                    SharedTimelineLane(originalAudioItems.map { item -> item.copy(title=stringResource(R.string.frame_original_audio),
                        select={ onAudioSelect(item.id) }) },
                        stringResource(R.string.frame_original_audio), view, header, Color(0xFF52D9AD), laneCallbacks.value,
                        if(waveformVisible)listOf(54.dp,68.dp,92.dp)[laneDensity.coerceIn(0,2)]else 44.dp, Icons.Rounded.Link,
                        selectedId=selectedLaneId,onSeekMarker=seekMarker,onManage=onManageTracks)
                }
                items(editorLanes.filter{(if(it.kind=="drawing")"sticker" else it.kind) !in collapsedGroups},key={it.id}){lane->
                    val state=project.tracks.states[lane.id]?:TrackState()
                    val audio=lane.kind=="audio";val pip=lane.kind=="pip";val sticker=lane.kind in listOf("sticker","drawing")
                    val color=when{audio->Color(0xFF52D9AD);pip->Color(0xFF59A6FF);sticker->Color(0xFFFFB36B);else->Color(0xFFD69CFF)}
                    val label=state.name.ifBlank{stringResource(when{audio->R.string.tool_order_audio;pip->R.string.tool_order_pip;sticker->R.string.tool_order_sticker;else->R.string.tool_order_group_text})}
                    val icon=when{audio->Icons.Rounded.MusicNote;pip->Icons.Rounded.PictureInPictureAlt;sticker->Icons.Rounded.Star;else->Icons.Rounded.TextFields}
                    val items=lane.entries.mapNotNull{e->
                        val o=project.overlays.firstOrNull{it.id==e.id};val a=project.audio.firstOrNull{it.id==e.id};val v=project.videoLayers.firstOrNull{it.id==e.id}
                        when{
                            o!=null->TimelineLaneItem(o.id,o.text,o.start,o.end,o.keyframes.map{it.time},{onTextSelect(o)},{delta->onTextMove(o,delta)},movable=!state.locked&&!o.subtitleLocked)
                            a!=null->TimelineLaneItem(a.id,a.name,a.start,a.end,a.gainKeys.filter{k->k.sourceTime in a.sourceStart..a.sourceEnd}.map{k->a.start+(k.sourceTime-a.sourceStart)/a.playbackSpeed},{onAudioSelect(a.id)},{delta->onAudioMove(a,delta)},if(waveformVisible)repository.assetFile(project,a.fileName)else null,a.sourceStart,a.sourceEnd,movable=!state.locked)
                            v!=null->TimelineLaneItem(v.id,v.clip.fileName,v.start,v.end,v.placementMarkerTimes(),{onPipSelect(v.id)},{delta->onPipMove(v,delta)},movable=!state.locked)
                            else->null
                        }
                    }
                    SharedTimelineLane(items,label,view,header,if(state.hidden)color.copy(alpha=.35f)else color,laneCallbacks.value,
                        if(audio&&waveformVisible)listOf(54.dp,68.dp,92.dp)[laneDensity.coerceIn(0,2)]else listOf(44.dp,52.dp,64.dp)[laneDensity.coerceIn(0,2)],
                        icon,selectedId=selectedLaneId,onSeekMarker=seekMarker,onManage=onManageTracks,
                        snapStrength=snapStrength,trimBoundaries=mainBoundaries,trimLimits={id,leading->if(id!=selectedTrackId)null else if(leading)selectedTrimLimits?.first else selectedTrimLimits?.second},onTrim=onLayerTrim,onMagneticGuide={magneticGuide=it},laneId=lane.id,dropHighlighted=dropLane==lane.id,onBounds={laneBounds[lane.id]=it},
                        onHover={y->dropLane=editorLanes.firstOrNull{candidate->candidate.kind==lane.kind&&candidate.kind !in collapsedGroups&&project.tracks.states[candidate.id]?.locked!=true&&project.tracks.states[candidate.id]?.hidden!=true&&laneBounds[candidate.id]?.let{y>=it.top&&y<it.bottom}==true}?.id},
                        onDrop=if(onLaneDrop==null)null else {id,shift->val target=dropLane;dropLane=null;if(target!=null)onLaneDrop(id,target,shift)},onDragClear={dropLane=null})
                }
            }
        }
        val magneticColor=Accent
        if(dragSource==null) Canvas(Modifier.matchParentSize()) {
            val x=header.toPx()+widthPx/2
            magneticGuide?.let{time->val at=header.toPx()+view.xAt(time).toFloat();if(at>=header.toPx()&&at<=size.width)drawLine(magneticColor,Offset(at,22.dp.toPx()),Offset(at,size.height),3.dp.toPx())}
            drawLine(cursorColor,xOffsetPoint(x,22.dp.toPx()),xOffsetPoint(x,size.height),2.dp.toPx())
            drawPath(androidx.compose.ui.graphics.Path().apply{moveTo(x-5.dp.toPx(),15.dp.toPx());lineTo(x+5.dp.toPx(),15.dp.toPx());lineTo(x,23.dp.toPx());close()},cursorColor)
        }
    }
}

private data class FrameTrackAction(val label:Int,val icon:androidx.compose.ui.graphics.vector.ImageVector,val enabled:Boolean=true,val action:()->Unit)
@Composable
private fun FrameTrackToolbar(actions:List<FrameTrackAction>,back:()->Unit) {
    Row(Modifier.fillMaxWidth().height(48.dp).background(SurfaceColor),verticalAlignment=Alignment.CenterVertically) {
        IconButton(onClick=back,modifier=Modifier.size(44.dp)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack,stringResource(R.string.editor_back)) }
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)) {
            actions.forEach { action ->
                TextButton(onClick=action.action,enabled=action.enabled,modifier=Modifier.width(56.dp).height(46.dp),
                    contentPadding=androidx.compose.foundation.layout.PaddingValues(2.dp)) {
                    Column(horizontalAlignment=Alignment.CenterHorizontally) {
                        val tint=if(action.enabled)MainText else SecondaryText.copy(alpha=.5f)
                        if(action.label==R.string.tool_order_keyframes) FrameKeyframeIcon(false,null,tint,Modifier.size(18.dp))
                        else Icon(action.icon,null,tint=tint,modifier=Modifier.size(18.dp))
                        Text(stringResource(action.label),fontSize=10.sp,color=tint,maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

private fun xOffset(x: Double) = IntOffset(x.roundToInt(),0)
private fun xOffsetPoint(x: Float,y: Float) = Offset(x,y)
private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawTimelineDiamond(x:Float,y:Float,r:Float,color:Color) {
    val path=androidx.compose.ui.graphics.Path().apply {
        moveTo(x,y-r);lineTo(x+r,y);lineTo(x,y+r);lineTo(x-r,y);close()
    }
    drawPath(path,Color.Black.copy(alpha=.8f),style=androidx.compose.ui.graphics.drawscope.Stroke(width=2.dp.toPx()))
    drawPath(path,color)
}

@Composable
private fun TimelineTrackLabel(icon: androidx.compose.ui.graphics.vector.ImageVector,label:String,width:androidx.compose.ui.unit.Dp,color:Color,action:()->Unit) {
    Row(Modifier.width(width).fillMaxHeight().background(Background.copy(alpha=.55f)),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f).fillMaxHeight().clickable(onClick=action),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center){
            Icon(icon,null,Modifier.size(12.dp),tint=color)
            Text(label,color=MainText,fontSize=9.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
        }
        IconButton(onClick=action,modifier=Modifier.width(28.dp).fillMaxHeight()){Icon(Icons.Rounded.MoreHoriz,label,modifier=Modifier.size(14.dp))}
    }
}

private data class TimelineLaneItem(val id:String,val title:String,val start:Double,val end:Double,val keys:List<Double>,
    val select:()->Unit,val move:(Double)->Unit,val waveFile:File?=null,val waveFrom:Double=0.0,val waveTo:Double=0.0,
    val movable:Boolean=true,val sourceFraction:((Double)->Double)?=null)

@Composable
private fun SharedTimelineLane(items:List<TimelineLaneItem>,label:String,view:TimelineViewport,
    header:androidx.compose.ui.unit.Dp,color:Color,base:TimelineGestureCallbacks,height:androidx.compose.ui.unit.Dp,icon:androidx.compose.ui.graphics.vector.ImageVector,selectedId:String?=null,onSeekMarker:(Double)->Unit={},onManage:(()->Unit)?=null,
    laneId:String?=null,dropHighlighted:Boolean=false,onBounds:(Rect)->Unit={},onHover:(Float)->Unit={},
    onDrop:((String,Double)->Unit)?=null,onDragClear:()->Unit={},snapStrength:SnapStrength=SnapStrength.OFF,
    trimBoundaries:List<Double> = emptyList(),trimLimits:(String,Boolean)->ClosedFloatingPointRange<Double>?={_,_->null},onTrim:((String,Boolean,Double)->Unit)?=null,onMagneticGuide:(Double?)->Unit={}) {
    if(items.isEmpty())return
    var held by remember {mutableStateOf<String?>(null)}
    var trimGuide by remember {mutableStateOf<Double?>(null)}
    var trimCursor by remember {mutableStateOf(0.0)}
    var rootTop by remember{mutableFloatStateOf(0f)}
    var grab by remember{mutableFloatStateOf(0f)}
    var delta by remember{mutableStateOf(0.0)}
    val density=LocalDensity.current
    val markerAccent=Accent
    val trimAccent=Accent
    val latch=remember { TimelineSnapLatch() }
    val haptics=androidx.compose.ui.platform.LocalHapticFeedback.current
    var lastX by remember{mutableFloatStateOf(0f)}
    var lastSample by remember{mutableStateOf(0L)}
    var anchorCursor by remember{mutableStateOf(0.0)}
    fun moveHeld(x:Float) {
        val item=items.firstOrNull{it.id==held}?:return
        val now=android.os.SystemClock.uptimeMillis()
        val velocity=(x-lastX)*1000f/(now-lastSample).coerceIn(1L,120L)
        lastX=x;lastSample=now
        val raw=item.start+(x-grab)/view.pps
        val previous=latch.latched
        val snapped=latch.resolve(raw,layerCursorAnchors(anchorCursor,item.end-item.start,view.duration),1.0/view.pps,density.density,velocity,snapStrength)
        delta=snapped-item.start
        if(latch.latched!=null&&previous!=latch.latched)haptics.performHapticFeedback(androidx.compose.ui.hapticfeedback.HapticFeedbackType.TextHandleMove)
        onMagneticGuide(if(latch.latched!=null)anchorCursor else null)
    }
    fun hit(x:Float)=items.firstOrNull{item->val t=(x-view.origin)/view.pps;t>=item.start&&t<item.end}
    val callbacks=rememberUpdatedState(base.copy(
        tap={x->hit(x)?.select?.invoke()?:base.tap(x)},canHold={hit(it)?.movable==true},
        tapPosition={point->
            val marker=if(point.y<=with(density){26.dp.toPx()})items.firstOrNull{it.id==selectedId}?.let{item->
                item.keys.filter{it in item.start..item.end}.minByOrNull{abs(view.xAt(it)-point.x)}?.takeIf{abs(view.xAt(it)-point.x)<=with(density){14.dp.toPx()}}
            }else null
            if(marker!=null)onSeekMarker(marker) else hit(point.x)?.select?.invoke()?:base.tap(point.x)
        },
        holdStart={x->held=hit(x)?.id;grab=x;delta=0.0;lastX=x;lastSample=android.os.SystemClock.uptimeMillis();anchorCursor=view.playhead;latch.reset()},
        holdMove={x->moveHeld(x)},
        holdMovePosition={point->moveHeld(point.x);onHover(rootTop+point.y)},
        holdEnd={cancelled->
            val item=items.firstOrNull{it.id==held}
            if(!cancelled&&item!=null){
                val shift=delta.coerceIn(-item.start,(view.duration-item.end).coerceAtLeast(-item.start))
                if(onDrop!=null)onDrop(item.id,shift)else item.move(shift)
            }
            onDragClear();held=null;delta=0.0;latch.reset();onMagneticGuide(null)
        }))
    Row(Modifier.fillMaxWidth().height(height)) {
        TimelineTrackLabel(icon,label,header,color,onManage?:{items.firstOrNull()?.select?.invoke();Unit})
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds().background(Elevated.copy(alpha=.45f))
            .onGloballyPositioned{coords->val bounds=coords.boundsInRoot();rootTop=bounds.top;onBounds(bounds)}
            .then(if(dropHighlighted)Modifier.border(2.dp,Accent)else Modifier)
            .timelineGesture(laneId?:items.map{it.id}){callbacks.value}){
            for(item in items.sortedBy{it.id==held}){
                val next=(item.start+if(held==item.id)delta else 0.0).coerceIn(0.0,(view.duration-(item.end-item.start)).coerceAtLeast(0.0))
                val slice=view.slice(next,next+item.end-item.start)?:continue
                key(item.id){
                    val active = held==item.id || selectedId==item.id
                    Box(Modifier.offset{xOffset(slice.left)}.width(with(density){slice.width.toFloat().toDp()})
                        .fillMaxHeight().padding(vertical=2.dp).clip(RoundedCornerShape(5.dp)).background(color.copy(alpha=if(active).33f else .19f))
                        .border(if(active)2.dp else 1.dp,if(active)Accent else color.copy(alpha=.4f),RoundedCornerShape(5.dp))
                        .semantics{this.selected=active;onClick{item.select();true}}.testTag("timeline-layer-"+item.id),contentAlignment=Alignment.CenterStart){
                        Column(Modifier.fillMaxSize().padding(4.dp)){
                            if (slice.from <= .000001) Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)) {
                                Icon(icon,null,tint=color,modifier=Modifier.size(10.dp))
                                Text(item.title,fontSize=10.sp,fontWeight=FontWeight.SemiBold,color=color,maxLines=1,overflow=TextOverflow.Ellipsis)
                            }
                            if(item.waveFile!=null)TimelineAudioWaveform(item.waveFile,item.waveFrom,item.waveTo,slice.from,slice.to,color,Modifier.weight(1f).fillMaxWidth(),item.sourceFraction)
                        }
                        if(selectedId==item.id && held==null && onTrim!=null && item.movable){
                            fun aligned(leading:Boolean,raw:Float,velocity:Float,latch:TimelineSnapLatch):Float {
                                val origin=if(leading)item.start else item.end
                                val bounds=trimLimits(item.id,leading)?:return 0f
                                val anchors=trimAnchors(trimBoundaries+listOf(trimCursor,if(leading)bounds.start else bounds.endInclusive),bounds)
                                val target=latch.resolve(origin+raw/view.pps,anchors,1.0/view.pps,density.density,velocity,snapStrength).coerceIn(bounds)
                                return ((target-origin)*view.pps).toFloat()
                            }
                            if(slice.from<=.000001 && trimLimits(item.id,true)!=null)
                                TimelineTrimHandle(Modifier.align(Alignment.CenterStart),true,item.id,
                                    {trimCursor=view.playhead;base.begin()},{dx->trimGuide=dx?.let{item.start+it/view.pps}},
                                    align={raw,v,latch->aligned(true,raw,v,latch)},onLatch=onMagneticGuide){onTrim(item.id,true,canonicalTrimEdge(item.start+it/view.pps,trimBoundaries+listOf(trimCursor)))}
                            if(slice.to>=.999999 && trimLimits(item.id,false)!=null)
                                TimelineTrimHandle(Modifier.align(Alignment.CenterEnd),false,item.id,
                                    {trimCursor=view.playhead;base.begin()},{dx->trimGuide=dx?.let{item.end+it/view.pps}},
                                    align={raw,v,latch->aligned(false,raw,v,latch)},onLatch=onMagneticGuide){onTrim(item.id,false,canonicalTrimEdge(item.end+it/view.pps,trimBoundaries+listOf(trimCursor)))}
                        }
                    }
                }
            }
            Canvas(Modifier.fillMaxSize()){
                trimGuide?.let{time->val x=view.xAt(time).toFloat();if(x in 0f..size.width)drawLine(trimAccent,Offset(x,0f),Offset(x,size.height),2.dp.toPx())}
                for(item in items)for(t in item.keys){
                    val next=(item.start+if(held==item.id)delta else 0.0).coerceIn(0.0,(view.duration-(item.end-item.start)).coerceAtLeast(0.0))
                    val x=view.xAt(t+next-item.start).toFloat()
                    if(x in 0f..size.width)drawTimelineDiamond(x,12.dp.toPx(),if(selectedId==item.id)7.dp.toPx() else 5.5.dp.toPx(),if(selectedId==item.id && abs(view.playhead-t)<1.0/60)markerAccent else Color.White)
                }
            }
        }
    }
}

private val timelineWaveGate=Semaphore(1)
private val timelineWaveCache=object: LruCache<String,List<com.jongseowon.frameeditor.media.AnalysisBin>>(64){}
@Composable
private fun TimelineAudioWaveform(file:File,from:Double,to:Double,visibleFrom:Double,visibleTo:Double,color:Color,modifier:Modifier,sourceFraction:((Double)->Double)?=null) {
    val key=remember(file,from,to){"${file.absolutePath}|${file.length()}|${file.lastModified()}|$from|$to"}
    var bins by remember(key){mutableStateOf(timelineWaveCache.get(key)?:emptyList())}
    LaunchedEffect(key){
        if(to<=from||bins.isNotEmpty())return@LaunchedEffect
        bins=withContext(Dispatchers.IO){timelineWaveGate.withPermit{
            timelineWaveCache.get(key)?:try{com.jongseowon.frameeditor.media.SmartEditor.envelope(file,from,to,maxOf(.05,(to-from)/512)).also{timelineWaveCache.put(key,it)}}
            catch(e:CancellationException){throw e}catch(_:Exception){emptyList()}
        }}
    }
    val peak = remember(bins) { bins.maxOfOrNull { it.rms }?.coerceAtLeast(.001) ?: .001 }
    Canvas(modifier){
        if(bins.isEmpty())return@Canvas
        val span=(visibleTo-visibleFrom).coerceAtLeast(.000001)
        val count=(size.width/2).toInt().coerceIn(1,1024)
        for(i in 0 until count){
            val fraction=visibleFrom+span*(i+.5)/count
            val pos=(sourceFraction?.invoke(fraction)?:fraction).coerceIn(0.0,1.0)
            val bin=bins[(pos*bins.size).toInt().coerceIn(bins.indices)]
            val h=(bin.rms/peak*size.height*.48).toFloat().coerceAtLeast(.5f)
            val x=size.width*i/count
            drawLine(color,Offset(x,size.height/2-h),Offset(x,size.height/2+h),1.dp.toPx())
        }
    }
}

private fun trimClip(project: EditProject, clip: EditClip, playhead: Float, leading: Boolean): EditProject? {
    val index = project.clips.indexOf(clip)
    if (index < 0) return null
    val clipStart = project.clips.take(index).sumOf(EditClip::duration)
    val localTime = (playhead - clipStart).toDouble()
    if (localTime <= 0.05 || localTime >= clip.duration - 0.05) return null
    if (clip.end - clip.start < 0.1) return null
    val sourceTime = clip.timeMap.sourceAt(localTime).coerceIn(clip.start + 0.05, clip.end - 0.05)
    val updated = if (leading) clip.copy(start = sourceTime) else clip.copy(end = sourceTime)
    return project.copy(clips = project.clips.toMutableList().apply { this[index] = updated })
}

private fun splitClip(project: EditProject, clip: EditClip, playhead: Float): EditProject? {
    val index = project.clips.indexOf(clip)
    if (index < 0) return null
    val clipStart = project.clips.take(index).sumOf(EditClip::duration)
    val sourceTime = clip.timeMap.sourceAt(playhead-clipStart)
    if (sourceTime <= clip.start + 0.05 || sourceTime >= clip.end - 0.05) return null
    val first = clip.copy(end = sourceTime, splitFragment = true, appearance = clip.appearance.copy(transition = "none", transitionTarget = null, transitionBefore = null, transitionAfter = null, animationOut = "none", fadeOut = 0.0))
    val second = clip.copy(id = java.util.UUID.randomUUID().toString().uppercase(), start = sourceTime, splitFragment = true, appearance = clip.appearance.copy(animationIn = "none", fadeIn = 0.0))
    return project.copy(clips = project.clips.toMutableList().apply { removeAt(index); add(index, second); add(index, first) })
}

@Composable
private fun toolPanel(
    project: EditProject,
    selected: EditClip?,
    activeTool: String,
    toolOrder: AndroidToolOrder,
    practiceProgress: AndroidTutorialProgress?,
    tutorialHighlights: Boolean,
    onTool: (String) -> Unit,
    onImport: () -> Unit,
    onSplit: () -> Unit,
    onDuplicate: () -> Unit,
    onTrimStart: () -> Unit,
    onTrimEnd: () -> Unit,
    onDelete: () -> Unit,
    onSpeed: (EditClip, Float) -> Unit,
    onUndo: () -> Unit,
    onRedo: () -> Unit,
    landscape: Boolean,
) {
    Column(Modifier.fillMaxWidth().background(Background)) {
        AnimatedVisibility(activeTool == "속도" && selected != null) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp)) {
                var speed by remember(selected?.id, selected?.speed) { mutableFloatStateOf((selected?.speed ?: 1.0).toFloat()) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.android_shared_ui_016), color = MainText, fontSize = 11.sp)
                    Slider(value = speed, onValueChange = { speed = it }, modifier = Modifier.weight(1f), valueRange = 0.1f..10f, onValueChangeFinished = { selected?.let { onSpeed(it, speed) } })
                    Text("${String.format(Locale.US, "%.2g", speed)}×", color = Accent, fontSize = 11.sp, modifier = Modifier.width(40.dp))
                }
            }
        }
    }
}

internal fun Double.timeLabel(): String {
    val totalMs = (this.coerceAtLeast(0.0) * 1000).toLong()
    val minutes = totalMs / 60_000
    val seconds = (totalMs / 1000) % 60
    val centiseconds = (totalMs % 1000) / 10
    return String.format(Locale.US, "%02d:%02d.%02d", minutes, seconds, centiseconds)
}



@Composable
private fun ProjectTemplateWorkspace(project:EditProject,onClose:()->Unit,onApply:(FrameProjectTemplate,Boolean)->Unit) {
    val context=LocalContext.current
    val userStore=remember{com.jongseowon.frameeditor.data.UserTemplates(context)}
    var users by remember{mutableStateOf(userStore.list())}
    val catalog=FrameProjectTemplate.catalog+users
    var saveName by remember{mutableStateOf(false)}
    var templateName by remember{mutableStateOf("")}
    var selected by remember(project.id){mutableStateOf(catalog.firstOrNull{it.id==project.recentTemplateId}?:catalog.first())}
    var addTitle by remember{mutableStateOf(false)}
    AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(stringResource(R.string.frame_project_template))},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(stringResource(R.string.frame_template_style_hint),fontSize=12.sp,color=SecondaryText)
            TextButton(onClick={saveName=!saveName}){Text(stringResource(R.string.frame_user_template_save))}
            if(saveName){
                androidx.compose.material3.OutlinedTextField(templateName,{templateName=it.take(80)},singleLine=true,modifier=Modifier.fillMaxWidth())
                TextButton(enabled=templateName.isNotBlank()&&project.clips.isNotEmpty(),onClick={if(userStore.capture(project,templateName)){users=userStore.list();saveName=false;templateName=""}}){Text(stringResource(R.string.parity_apply))}
            }
            catalog.chunked(2).forEach{row->
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                    row.forEach{template->
                        val label=if(template.id.startsWith("user:"))0 else context.resources.getIdentifier("frame_template_"+template.id,"string",context.packageName)
                        androidx.compose.material3.OutlinedCard(onClick={selected=template},modifier=Modifier.weight(1f),
                            border=androidx.compose.foundation.BorderStroke(1.dp,if(selected==template)Accent else Elevated)){
                            Column(Modifier.fillMaxWidth().padding(10.dp),verticalArrangement=Arrangement.spacedBy(6.dp)){
                                val ratio=ProjectCanvasRatios.choices[template.ratio]?:16.0/9
                                Box(Modifier.fillMaxWidth().height(48.dp),contentAlignment=Alignment.Center){
                                    Box(Modifier.width((48*minOf(1.0,ratio)).dp).height((48/maxOf(1.0,ratio)).dp)
                                        .border(2.dp,if(selected==template)Accent else SecondaryText,RoundedCornerShape(4.dp)))
                                }
                                Text(if(label!=0)stringResource(label)else template.title,fontSize=12.sp,maxLines=2)
                                Text(template.ratio,fontSize=10.sp,color=SecondaryText)
                            }
                        }
                    }
                    if(row.size==1)Spacer(Modifier.weight(1f))
                }
            }
            if(selected.id.startsWith("user:"))TextButton(onClick={if(userStore.remove(selected.id)){users=userStore.list();selected=FrameProjectTemplate.catalog.first()}}){Text(stringResource(R.string.frame_user_template_delete))}
            if(selected.intro.isNotEmpty())Row(verticalAlignment=Alignment.CenterVertically){
                Text(stringResource(R.string.frame_template_intro),Modifier.weight(1f))
                androidx.compose.material3.Switch(addTitle,{addTitle=it})
            }
        }
    },confirmButton={TextButton(onClick={onApply(selected,addTitle&&selected.intro.isNotEmpty())}){Text(stringResource(R.string.parity_apply))}},
    dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.editor_back))}})
}
