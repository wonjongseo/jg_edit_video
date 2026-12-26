package com.jongseowon.frameeditor

import androidx.compose.foundation.clickable

import androidx.compose.foundation.background

import androidx.compose.ui.input.pointer.pointerInput

import androidx.compose.foundation.gestures.detectDragGestures

import androidx.compose.foundation.gestures.detectTapGestures

import android.Manifest
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.CompositionPlayer
import androidx.media3.ui.PlayerView
import androidx.compose.ui.viewinterop.AndroidView
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.media.*
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors

/** 전용 도구에서 확정하는 변경은 하나의 이력으로 저장하고 초안과 분석은 원본을 변경하지 않습니다. */
@OptIn(UnstableApi::class)
@Composable
internal fun AdvancedEditorTools(
    project: EditProject, selected: EditClip?, playhead: Float, repository: ProjectRepository,
    toolOrder: AndroidToolOrder,
    practiceProgress: AndroidTutorialProgress?,
    tutorialHighlights: Boolean,
    onTutorialTip: (AndroidTutorialTopic) -> Unit,
    pause: () -> Unit, commit: (EditProject) -> Boolean, onSticker: (TextOverlay) -> Unit, onError: (String) -> Unit,
    onExport: (EditProject) -> Unit, exportRequested: Boolean, closeExport: () -> Unit,
    requestedAudio: String?, clearAudioRequest: () -> Unit, requestedPip: String?, clearPipRequest: () -> Unit,
    basicTool: (String) -> Unit, onImport: () -> Unit, onText: () -> Unit,
    requestedDrawing: String? = null, clearDrawingRequest: () -> Unit = {},
    contextual:Boolean=false,onBasicAction:(AndroidToolbarTool)->Unit={},requestedMotion:Boolean=false,clearMotionRequest:()->Unit={},
    showToolbar:Boolean=true, requestedAudioTab:Int=0,
    requestedProxy:Boolean=false,clearProxyRequest:()->Unit={},requestedSticker:String?=null,clearStickerRequest:()->Unit={},
    editorContent:(@Composable (@Composable ()->Unit)->Unit)?=null,
    modePreview:(@Composable (Modifier)->Unit)?=null,
    onLayerSelected:(String)->Unit={},onLayerCreation:()->Unit={},onManageLayers:()->Unit={},
    onPreviewOwnershipChanged:(Boolean)->Unit={},
    requestedTransition:String?=null,clearTransitionRequest:()->Unit={},requestedPipTool:AndroidToolbarTool=AndroidToolbarTool.ADJUST,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val latest = rememberUpdatedState(project)
    val latestTime = rememberUpdatedState(playhead.toDouble())
    var tool by remember { mutableStateOf<String?>(null) }
    var pendingTutorialTip by remember { mutableStateOf<AndroidTutorialTopic?>(null) }
    LaunchedEffect(tool, pendingTutorialTip) {
        if (tool == null) pendingTutorialTip?.let { tip ->
            pendingTutorialTip = null
            onTutorialTip(tip)
        }
    }
    var mediaBusy by remember { mutableStateOf(false) }
    var reverseJob by remember { mutableStateOf<Job?>(null) }
    var reverseRetry by remember { mutableStateOf<ReverseVideoSettings?>(null) }
    var reverseRetryMessage by remember { mutableStateOf<String?>(null) }
    var reverseProgress by remember { mutableFloatStateOf(0f) }
    var audioId by remember { mutableStateOf<String?>(null) }
    var initialAudioTab by remember { mutableIntStateOf(0) }
    var videoId by remember { mutableStateOf<String?>(null) }
    var pipDetailTool by remember{mutableStateOf(AndroidToolbarTool.ADJUST)}
    var drawingId by remember { mutableStateOf<String?>(null) }
    var replacementStickerId by remember{mutableStateOf<String?>(null)}
    LaunchedEffect(requestedSticker){if(requestedSticker!=null){pause();replacementStickerId=requestedSticker;tool="내장 스티커";clearStickerRequest()}}
    fun replaceSticker(base:EditProject,content:TextOverlay):Boolean{
        val id=replacementStickerId?:return false
        val old=base.overlays.firstOrNull{it.id==id&&it.sticker&&it.drawing==null}?:return false
        val next=old.copy(text=content.text,imageFile=content.imageFile,style=content.style)
        return commit(base.copy(overlays=base.overlays.map{if(it.id==id)next else it})).also{if(it){replacementStickerId=null;tool=null}}
    }
    LaunchedEffect(requestedDrawing) { if(requestedDrawing!=null){pause();drawingId=requestedDrawing;tool="그리기";clearDrawingRequest()} }
    var recorder by remember { mutableStateOf<MediaRecorder?>(null) }
    var recordingFile by remember { mutableStateOf<File?>(null) }
    var recordingStart by remember { mutableStateOf(0.0) }
    val audioPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null && !mediaBusy) {
            val base = latest.value; val start = latestTime.value.coerceIn(0.0, (base.duration - .01).coerceAtLeast(0.0))
            mediaBusy = true
            scope.launch {
                var file: File? = null
                try {
                    val layer = withContext(Dispatchers.IO) {
                        val imported = repository.importAsset(context, base, uri); file = imported
                        repository.audioAsset(base, imported, start)
                    }
                    check(latest.value == base) { context.getString(R.string.l10n_changed_import) }
                    if (commit(base.copy(audio = base.audio + layer))) { audioId = layer.id; if(practiceProgress!=null)tool="오디오 편집" else {tool=null;onLayerSelected(layer.id)} }
                    else file?.delete()
                } catch (e: Exception) { file?.delete(); onError(editorFailure(context,e,R.string.l10n_audio_import_failed)) }
                finally { mediaBusy = false }
            }
        }
    }
    val stickerPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null && !mediaBusy) {
            val base = latest.value; val start = latestTime.value.coerceIn(0.0, (base.duration - .1).coerceAtLeast(0.0))
            mediaBusy = true; tool = null
            scope.launch {
                var file: File? = null
                try {
                    val newFile = withContext(Dispatchers.IO) {
                        repository.importAsset(context, base, uri).also { imported ->
                            file = imported
                            val options = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                            android.graphics.BitmapFactory.decodeFile(imported.absolutePath, options)
                            require(options.outWidth > 0 && options.outHeight > 0) { context.getString(R.string.l10n_image_invalid) }
                            require(options.outMimeType != "image/gif" || maxOf(options.outWidth, options.outHeight) <= 1024) { context.getString(R.string.l10n_gif_limit) }
                            if (options.outMimeType == "image/gif") require(android.graphics.Movie.decodeFile(imported.absolutePath) != null) { context.getString(R.string.l10n_gif_failed) }
                        }
                    }
                    check(latest.value == base) { context.getString(R.string.l10n_project_changed) }
                    val overlay=TextOverlay(text = context.getString(R.string.l10n_sticker), imageFile = newFile.name, style = "clean", start = start,end = minOf(base.duration, start + 3.0))
                    if(replacementStickerId!=null){if(!replaceSticker(base,overlay))newFile.delete()}else onSticker(overlay)
                } catch (e: Exception) { file?.delete(); onError(editorFailure(context,e,R.string.l10n_sticker_import_failed)) }
                finally { mediaBusy = false }
            }
        }
    }
    val pipPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null && !mediaBusy) {
            val base = latest.value; val start = latestTime.value.coerceIn(0.0, (base.duration - .1).coerceAtLeast(0.0))
            mediaBusy = true
            scope.launch {
                var clip: EditClip? = null
                try {
                    val imported = withContext(Dispatchers.IO) { repository.importClips(context, base.id, listOf(uri)).single() }
                    clip = imported
                    check(latest.value == base) { context.getString(R.string.l10n_project_changed) }
                    val layer = VideoLayer(clip = imported.copy(end = minOf(imported.end, start.let { base.duration - it })), start = start)
                    if (commit(base.copy(videoLayers = base.videoLayers + layer))) { videoId = layer.id; tool = null;onLayerSelected(layer.id) }
                    else repository.mediaFile(base, imported).delete()
                } catch (e: Exception) { clip?.let { repository.mediaFile(base, it).delete() }; onError(editorFailure(context,e,R.string.l10n_pip_import_failed)) }
                finally { mediaBusy = false }
            }
        }
    }
    fun beginRecording() {
        if (recorder != null) return
        pause()
        val base = latest.value
        val file = repository.recordingFile(base)
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
        try {
            r.setAudioSource(MediaRecorder.AudioSource.MIC); r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC); r.setAudioSamplingRate(44100)
            r.setAudioEncodingBitRate(128000); r.setOutputFile(file.absolutePath)
            r.prepare(); r.start()
            recorder = r; recordingFile = file
            recordingStart = latestTime.value.coerceIn(0.0, (base.duration - .01).coerceAtLeast(0.0))
        } catch (e: Exception) { r.release(); file.delete(); onError(editorFailure(context,e,R.string.l10n_record_failed)) }
    }
    fun stopRecording(save: Boolean) {
        val r = recorder ?: return
        val file = recordingFile
        recorder = null; recordingFile = null
        val stopped = runCatching { r.stop() }; r.release()
        if (file == null) return
        if (!save || stopped.isFailure) {
            file.delete(); if (save) onError(context.getString(R.string.l10n_record_short)); return
        }
        val base = latest.value
        runCatching { repository.audioAsset(base, file, recordingStart).copy(voice=true) }.onSuccess {
            if (commit(base.copy(audio = base.audio + it))) { audioId = it.id; if(practiceProgress!=null)tool="오디오 편집" else {tool=null;onLayerSelected(it.id)} } else file.delete()
        }.onFailure { file.delete(); onError(editorFailure(context,it,R.string.l10n_record_save_failed)) }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) beginRecording() else onError(context.getString(R.string.l10n_mic_permission))
    }
    DisposableEffect(Unit) { onDispose { recorder?.let { runCatching { it.stop() }; it.release() }; recordingFile?.delete() } }
    LaunchedEffect(requestedAudio) { if (requestedAudio != null) { pause(); audioId = requestedAudio; initialAudioTab=requestedAudioTab; tool = if(requestedAudio.startsWith("original:")) "원본 오디오" else "오디오 편집"; clearAudioRequest() } }
    LaunchedEffect(requestedPip) { if (requestedPip != null) { pause(); videoId = requestedPip;pipDetailTool=requestedPipTool; tool = "PIP"; clearPipRequest() } }
    LaunchedEffect(requestedTransition){if(requestedTransition!=null){pause();tool="화면전환";clearTransitionRequest()}}
    LaunchedEffect(requestedMotion){if(requestedMotion){pause();tool="키프레임";clearMotionRequest()}}
    LaunchedEffect(requestedProxy){if(requestedProxy){pause();tool="프로젝트 프록시";clearProxyRequest()}}
    val toolbar:@Composable ()->Unit={
    if(showToolbar) Row(Modifier.fillMaxWidth().height(48.dp),verticalAlignment=Alignment.CenterVertically){
        if(contextual)IconButton(onClick={basicTool("")},modifier=Modifier.size(44.dp)){Icon(Icons.Rounded.ChevronLeft,stringResource(R.string.editor_back))}
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        val items=if(contextual)toolOrder.items(AndroidToolOrderGroup.VIDEO)else toolOrder.items(AndroidToolOrderGroup.GLOBAL)
        items.forEach { entry ->
            if(entry==AndroidToolbarTool.PHOTO_DURATION && selected?.isImage!=true)return@forEach
            val highlight = Modifier.testTag("frame-tool-"+entry.name).tutorialHighlight(tutorialHighlights && practiceProgress?.current?.highlights(entry) == true)
            when (entry) {
                AndroidToolbarTool.SPLIT,AndroidToolbarTool.TRIM_START,AndroidToolbarTool.TRIM_END,AndroidToolbarTool.DUPLICATE,AndroidToolbarTool.DELETE ->
                    TextButton(modifier=highlight.width(56.dp).height(46.dp),contentPadding=PaddingValues(2.dp),enabled=selected!=null&&(entry!=AndroidToolbarTool.DELETE||project.clips.size>1),onClick={onBasicAction(entry)}){AndroidEditorToolTile(entry)}
                AndroidToolbarTool.EDIT -> TextButton(modifier = highlight.width(56.dp).height(46.dp), contentPadding = PaddingValues(horizontal = 2.dp, vertical = 2.dp), enabled = selected != null, onClick = { onTutorialTip(AndroidTutorialTopic.BASIC); basicTool("편집") }) { AndroidEditorToolTile(entry) }
                AndroidToolbarTool.SPEED -> TextButton(modifier = highlight.width(56.dp).height(46.dp), contentPadding = PaddingValues(horizontal = 2.dp, vertical = 2.dp), enabled = selected != null, onClick = { onTutorialTip(AndroidTutorialTopic.VIDEO);pause();basicTool("속도") }) { AndroidEditorToolTile(entry, selected?.isToolApplied("속도") == true) }
                AndroidToolbarTool.TEXT -> TextButton(modifier = highlight.width(56.dp).height(46.dp), contentPadding = PaddingValues(horizontal = 2.dp, vertical = 2.dp), enabled = !mediaBusy && reverseJob == null && project.duration > 0, onClick = { pause(); basicTool(""); if(practiceProgress!=null)onText() else {onLayerCreation();tool="텍스트 추가"} }) { AndroidEditorToolTile(entry) }
                AndroidToolbarTool.ADD -> TextButton(enabled = practiceProgress == null, modifier = Modifier.width(56.dp).height(46.dp), contentPadding = PaddingValues(horizontal = 2.dp, vertical = 2.dp), onClick = onImport) { AndroidEditorToolTile(entry) }
                else -> {
                    val name = when (entry) {
                        AndroidToolbarTool.PHOTO_DURATION -> "사진 재생 시간"
                        AndroidToolbarTool.EFFECTS -> "효과"
                        AndroidToolbarTool.FILTER -> "필터"
                        AndroidToolbarTool.MOSAIC -> "모자이크"
                        AndroidToolbarTool.VOLUME -> "음량"
                        AndroidToolbarTool.ANIMATION -> "애니메이션"
                        AndroidToolbarTool.TRANSITION -> "화면전환"
                        AndroidToolbarTool.MASK -> "마스크"
                        AndroidToolbarTool.PAN_ZOOM -> "Pan & Zoom"
                        AndroidToolbarTool.KEYFRAMES -> "키프레임"
                        AndroidToolbarTool.REVERSE -> "역재생"
                        AndroidToolbarTool.AUDIO -> "오디오"
                        AndroidToolbarTool.STICKER -> "내장 스티커"
                        AndroidToolbarTool.PIP -> "PIP 추가"
                        AndroidToolbarTool.SMART -> SmartMode.SECTION_TITLE
                        AndroidToolbarTool.PROXY -> "프록시"
                        AndroidToolbarTool.CAPTIONS -> "자동 자막"
                        AndroidToolbarTool.TRANSLATION -> "번역"
                        AndroidToolbarTool.CANVAS -> "비율"
                        AndroidToolbarTool.FIT_SIZE -> "크기"
                        AndroidToolbarTool.VIDEO_ROTATE -> "회전"
                        AndroidToolbarTool.VIDEO_CROP -> "자르기"
                        AndroidToolbarTool.VIDEO_OPACITY -> "불투명도"
                        AndroidToolbarTool.VIDEO_POSITION -> "위치"
                        AndroidToolbarTool.VIDEO_SCALE -> "배율"
                        AndroidToolbarTool.MORE -> "영상 더보기"
                        AndroidToolbarTool.DRAWING -> "그리기"
                        AndroidToolbarTool.CAPTURE -> "프레임 캡처"
                        AndroidToolbarTool.MULTICAM -> "멀티캠"
                        AndroidToolbarTool.FREEZE -> "정지 프레임"
                        else -> return@forEach
                    }
                    val global = entry in listOf(AndroidToolbarTool.AUDIO, AndroidToolbarTool.STICKER, AndroidToolbarTool.PIP, AndroidToolbarTool.CANVAS, AndroidToolbarTool.DRAWING, AndroidToolbarTool.CAPTURE, AndroidToolbarTool.MULTICAM)
                    TextButton(modifier = highlight.width(56.dp).height(46.dp), contentPadding = PaddingValues(horizontal = 2.dp, vertical = 2.dp), enabled = !mediaBusy && reverseJob == null && project.duration > 0 && (global || selected != null) &&
                        (entry !in listOf(AndroidToolbarTool.PROXY, AndroidToolbarTool.REVERSE, AndroidToolbarTool.SMART, AndroidToolbarTool.FREEZE) || selected?.isImage != true), onClick = {
                        if (entry == AndroidToolbarTool.REVERSE) { reverseRetry = null; reverseRetryMessage = null }
                        if (entry == AndroidToolbarTool.DRAWING) drawingId=null
                        if (entry == AndroidToolbarTool.STICKER) replacementStickerId=null
                        if (entry == AndroidToolbarTool.AUDIO) { audioId=null; initialAudioTab=0;onLayerCreation() }
                        pendingTutorialTip = when (entry) {
                            AndroidToolbarTool.AUDIO -> AndroidTutorialTopic.AUDIO
                            AndroidToolbarTool.PIP -> AndroidTutorialTopic.LAYERS
                            AndroidToolbarTool.KEYFRAMES -> AndroidTutorialTopic.MOTION
                            AndroidToolbarTool.CAPTIONS, AndroidToolbarTool.TRANSLATION, AndroidToolbarTool.SMART -> AndroidTutorialTopic.SMART
                            AndroidToolbarTool.STICKER -> AndroidTutorialTopic.STICKERS
                            AndroidToolbarTool.EFFECTS, AndroidToolbarTool.FILTER, AndroidToolbarTool.MOSAIC -> AndroidTutorialTopic.EFFECTS
                            else -> AndroidTutorialTopic.VIDEO
                        }
                        pause(); if(!contextual)basicTool(""); if(entry==AndroidToolbarTool.PIP){videoId=null;onLayerCreation()}; tool = name
                    }) {
                        when (entry) {
                            AndroidToolbarTool.EFFECTS, AndroidToolbarTool.VOLUME, AndroidToolbarTool.ANIMATION,
                            AndroidToolbarTool.TRANSITION, AndroidToolbarTool.MASK, AndroidToolbarTool.PAN_ZOOM,
                            AndroidToolbarTool.KEYFRAMES, AndroidToolbarTool.REVERSE -> AndroidEditorToolTile(entry, selected?.isToolApplied(name) == true)
                            AndroidToolbarTool.FILTER -> AndroidEditorToolTile(entry, selected?.appearance?.filter?.let { it != "none" } == true)
                            AndroidToolbarTool.MOSAIC -> AndroidEditorToolTile(entry, selected?.appearance?.let { it.mosaic > 0f || it.mosaicRegions.isNotEmpty() } == true)
                            AndroidToolbarTool.CANVAS, AndroidToolbarTool.FIT_SIZE -> AndroidEditorToolTile(entry)
                            else -> AndroidEditorToolTile(entry)
                        }
                    }
                }
            }
        }
    }
    }
    }
    if (mediaBusy) AlertDialog(onDismissRequest = {}, title = { Text(stringResource(R.string.l10n_importing_media)) }, text = { CircularProgressIndicator() }, confirmButton = {})
    if (reverseJob != null) AlertDialog(onDismissRequest = {}, title = { Text(stringResource(R.string.l10n_reversing)) }, text = {
        Column {
            LinearProgressIndicator(progress = { reverseProgress })
            Text(stringResource(R.string.l10n_reverse_progress,reverseProgress*100),fontSize = 12.sp)
        }
    }, confirmButton = { TextButton(onClick = { reverseJob?.cancel() }) { Text(stringResource(R.string.android_shared_ui_035)) } })
    if (exportRequested) {
        LaunchedEffect(Unit) { pause() }
        ExportSettings(project, repository, closeExport) { options -> closeExport(); pause(); onExport(project.copy(exportOptions = options)) }
    }
    val modeContent:@Composable ()->Unit={
    when (val active = tool) {
        "사진 재생 시간" -> selected?.takeIf{it.isImage}?.let{clip->
            PhotoDurationDialog(clip.duration,3600.0,{tool=null}){seconds->
                val updated=project.withPhotoDuration(clip.id,seconds)
                if(updated!=null&&commit(updated)){tool=null;true}else false
            }
        }
        "정지 프레임" -> selected?.let{clip->
            FreezeFrameWorkspace(project,clip,repository,playhead.toDouble(),{tool=null},onError){updated->
                if(commit(updated)){tool=null;true}else false
            }
        }
        "멀티캠" -> MulticamWorkspace(project,selected,repository,{tool=null},onError) { updated ->
            if(commit(updated)){tool=null;true}else false
        }
        "속도 곡선" -> selected?.let { clip ->
            SpeedCurveWorkspace(project,clip,repository,{tool=null},onError) { updated ->
                if(commit(project.copy(clips=project.clips.map { if(it.id==clip.id)updated else it }))){tool=null;true}else false
            }
        }
        "역재생" -> selected?.let { clip ->
            var settings by remember(clip.id,reverseRetry) { mutableStateOf(reverseRetry ?: ReverseVideoSettings()) }
            AndroidEditorWorkspace(onDismissRequest = { tool = null },title = { Text(stringResource(R.string.android_shared_ui_024)) },text = {
                Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    reverseRetryMessage?.let { Text(it,color=MaterialTheme.colorScheme.error,fontSize=12.sp) }
                    Text(stringResource(R.string.android_shared_ui_046))
                    ChoiceRow(listOf("0" to stringResource(R.string.l10n_original),"854" to "480p","1280" to "720p","1920" to "1080p","2048" to "2K","3840" to "4K"),settings.longEdge.toString()) {
                        settings = settings.copy(longEdge=it.toInt())
                    }
                    Text(stringResource(R.string.android_shared_ui_041))
                    ChoiceRow(listOf("0" to stringResource(R.string.l10n_original),"24" to "24","25" to "25","30" to "30","50" to "50","60" to "60"),settings.frameRate.toString()) {
                        settings = settings.copy(frameRate=it.toInt())
                    }
                    Text(stringResource(R.string.l10n_reverse_limit),fontSize=11.sp)
                    if(clip.duration>30.0001) Text(stringResource(R.string.l10n_split_limit),color=MaterialTheme.colorScheme.error)
                }
            },confirmButton = {
                TextButton(enabled = clip.duration > .04 && clip.duration <= 30.0001 && reverseJob == null,onClick = {
                    val base = latest.value
                    val choice = settings
                    val output = repository.assetFile(base,"edited_${UUID.randomUUID()}.mp4")
                    tool = null
                    reverseProgress = 0f
                    reverseJob = scope.launch {
                        var committed = false
                        try {
                            // EGL 컨텍스트는 스레드에 귀속되므로 한 전용 스레드에서만 작업합니다.
                            val length = Executors.newSingleThreadExecutor().asCoroutineDispatcher().use { dispatcher ->
                                withContext(dispatcher) {
                                    ReverseVideoRenderer.render(repository.mediaFile(base,clip),clip,choice,output) { value ->
                                        withContext(Dispatchers.Main) { reverseProgress = value }
                                    }
                                }
                            }
                            check(latest.value == base && clip in base.clips) { context.getString(R.string.l10n_changed_retry) }
                            val reversed = clip.reversed(output.name,length)
                            committed = commit(base.copy(clips=base.clips.map { if(it.id==clip.id)reversed else it }))
                        } catch (cancel: CancellationException) { throw cancel }
                        catch (error: Exception) {
                            if (latest.value == base) {
                                val suggestion = withContext(Dispatchers.IO) { ReverseVideoRenderer.retrySuggestion(repository.mediaFile(base,clip),choice) }
                                if (latest.value == base) {
                                    reverseRetry = suggestion
                                    reverseRetryMessage = context.getString(R.string.l10n_reverse_retry,editorFailure(context,error,R.string.l10n_reverse_failed))
                                    tool = "역재생"
                                } else onError(editorFailure(context,error,R.string.l10n_reverse_failed))
                            } else onError(editorFailure(context,error,R.string.l10n_reverse_failed))
                        }
                        finally {
                            if(!committed) output.delete()
                            reverseJob = null
                        }
                    }
                }) { Text(stringResource(R.string.android_shared_ui_049)) }
            },dismissButton = { TextButton(onClick = { tool = null }) { Text(stringResource(R.string.android_shared_ui_035)) } })
        }
        "비율" -> CanvasRatioWorkspace(project,repository,playhead.toDouble(),{tool=null},onError){draft->
            if(commit(draft)){tool=null;true}else false
        }
        "프레임 혼합" -> selected?.let{clip->FrameBlendWorkspace(project,clip,repository,{tool=null},{updated->if(commit(updated)){tool=null;true}else false})}
        "복합 클립" -> CompoundWorkspace(project,selected,repository,{tool=null},{updated->if(commit(updated))tool=null})
        "손떨림 보정" -> selected?.let{clip->StabilizationWorkspace(project,clip,repository,{tool=null},{updated->if(commit(updated))tool=null})}
        "크기", "회전", "위치", "배율", "자르기", "불투명도", "크로마키", "배경 제거", "효과", "필터", "모자이크", "음량", "애니메이션", "화면전환", "마스크", "Pan & Zoom", "키프레임" -> selected?.let { clip ->
            ClipAppearanceDialog(project, clip, active, playhead.toDouble(), repository, { tool = null }, { appearance, all ->
                val next=if(active=="화면전환"){if(appearance==clip.appearance&&!all)project else project.applyTransition(clip.id,appearance,all)}else project.applyVideoEffects(clip, appearance, all)
                if(commit(next)){if(active=="화면전환")recordTransitionUsage(context,appearance.transition);tool=null}
            })
        }
        "텍스트 추가" -> if(editorContent!=null)Row(Modifier.fillMaxWidth().height(48.dp).horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically){
            IconButton(onClick={tool=null},modifier=Modifier.size(40.dp)){Icon(Icons.Rounded.ChevronLeft,stringResource(R.string.editor_back))}
            listOf(Triple(R.string.frame_text_input,Icons.Rounded.TextFields,"입력"),Triple(R.string.tool_order_captions,Icons.Rounded.Subtitles,"자동 자막"),Triple(R.string.tool_order_translation,Icons.Rounded.Translate,"번역"),Triple(R.string.parity_srt_import,Icons.Rounded.FileDownload,"SRT 가져오기"),Triple(R.string.parity_srt_export,Icons.Rounded.FileUpload,"SRT 내보내기")).forEach{(label,icon,route)->
                TextButton(enabled=route !in listOf("번역","SRT 내보내기")||project.overlays.any{!it.sticker},onClick={if(route=="입력"){tool=null;onText()}else tool=route},modifier=Modifier.width(68.dp),contentPadding=PaddingValues(2.dp)){
                    Column(horizontalAlignment=Alignment.CenterHorizontally){Icon(icon,null,modifier=Modifier.size(18.dp));Text(stringResource(label),fontSize=10.sp,maxLines=2,textAlign=TextAlign.Center)}
                }
            }
        }else AndroidEditorWorkspace(onDismissRequest={tool=null},title={Text(stringResource(R.string.parity_ui_text))},text={
            Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                    AndroidAudioSourceTile(Modifier.weight(1f),stringResource(R.string.frame_text_input),Icons.Rounded.TextFields,true){tool=null;onText()}
                    AndroidAudioSourceTile(Modifier.weight(1f),stringResource(R.string.tool_order_captions),Icons.Rounded.Subtitles,true){tool="자동 자막"}
                }
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                    AndroidAudioSourceTile(Modifier.weight(1f),stringResource(R.string.tool_order_translation),Icons.Rounded.Translate,project.overlays.any{!it.sticker}){tool="번역"}
                    AndroidAudioSourceTile(Modifier.weight(1f),stringResource(R.string.parity_srt_import),Icons.Rounded.FileDownload,true){tool="SRT 가져오기"}
                }
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                    AndroidAudioSourceTile(Modifier.weight(1f),stringResource(R.string.parity_srt_export),Icons.Rounded.FileUpload,project.overlays.any{!it.sticker&&it.text.isNotBlank()}){tool="SRT 내보내기"}
                    Spacer(Modifier.weight(1f))
                }
            }
        },confirmButton={TextButton(onClick={tool=null}){Text(stringResource(R.string.parity_close))}},
            dismissButton={TextButton(onClick={tool=null}){Text(stringResource(R.string.editor_back))}})
        "영상 더보기" -> AndroidEditorWorkspace(onDismissRequest={tool=null},title={Text(stringResource(R.string.frame_audio_actions))},text={
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                val items=listOf(
                    R.string.parity_ui_mosaic to "모자이크",R.string.tool_order_effects to "효과",R.string.parity_ui_filter to "필터",
                    R.string.parity_size to "크기",R.string.tool_order_pan_zoom to "Pan & Zoom",R.string.frame_speed_curve to "속도 곡선",
                    R.string.tool_order_reverse to "역재생",R.string.parity_completion_freeze to "정지 프레임",
                    R.string.tool_order_keyframes to "키프레임",R.string.tool_order_smart to SmartMode.SECTION_TITLE,
                    R.string.tool_order_transition to "화면전환",R.string.tool_order_volume to "음량",R.string.advanced_multicam to "멀티캠",
                    R.string.frame_chroma_key to "크로마키",R.string.frame_person_cutout to "배경 제거",R.string.frame_stabilization to "손떨림 보정",R.string.frame_frame_blend to "프레임 혼합",R.string.frame_compound to "복합 클립")
                items.chunked(3).forEach { row ->
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(4.dp)) {
                        row.forEach { (label,route) ->
                            OutlinedButton(onClick={if(route=="역재생"){reverseRetry=null;reverseRetryMessage=null};tool=route},
                                enabled=selected!=null && (selected.isImage!=true || route !in listOf("역재생","속도 곡선","정지 프레임")),
                                modifier=Modifier.weight(1f),contentPadding=PaddingValues(6.dp)) {
                                Text(stringResource(label),fontSize=11.sp,textAlign=TextAlign.Center)
                            }
                        }
                        repeat(3-row.size){Spacer(Modifier.weight(1f))}
                    }
                }
            }
        },confirmButton={TextButton(onClick={tool=null}){Text(stringResource(R.string.parity_close))}},
            dismissButton={TextButton(onClick={tool=null}){Text(stringResource(R.string.editor_back))}})
        "스티커" -> AndroidEditorWorkspace(onDismissRequest = { tool = null;replacementStickerId=null }, title = { Text(stringResource(R.string.android_shared_ui_017)) }, text = {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick={tool="내장 스티커"},modifier=Modifier.fillMaxWidth()) { Text(stringResource(R.string.android_shared_ui_017)) }
                Text(stringResource(R.string.l10n_choose_image))
                TextButton(onClick = { stickerPicker.launch(arrayOf("image/png","image/jpeg","image/webp","image/gif")) }) { Text(stringResource(R.string.l10n_import_image)) }
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) { listOf("❤️","⭐","🎉","👍","✨").forEach { emoji ->
                    TextButton(onClick = {
                        val start = playhead.toDouble().coerceIn(0.0, (project.duration - .1).coerceAtLeast(0.0))
                        tool = null
                        val overlay=TextOverlay(text=emoji,style="clean",fontSize=58f,sticker=true,start=start,end=minOf(project.duration,start+3))
                        if(replacementStickerId!=null)replaceSticker(project,overlay)else onSticker(overlay)
                    }) { Text(emoji) }
                } }
            }
        }, confirmButton = { TextButton(onClick = { tool = null }) { Text(stringResource(R.string.android_shared_ui_006)) } })
        "내장 스티커" -> SharedStickerPackWorkspace(
            dismiss={tool=null;replacementStickerId=null},onImport={stickerPicker.launch(arrayOf("image/png","image/jpeg","image/webp","image/gif"))},
            choose={motif,style ->
                if(!mediaBusy) {
                    val base=latest.value;val start=latestTime.value.coerceIn(0.0,(base.duration-.1).coerceAtLeast(0.0))
                    mediaBusy=true
                    scope.launch {
                        var output:File?=null
                        try {
                            val name="sticker_"+UUID.randomUUID()+".png"
                            val file=repository.assetFile(base,name)
                            output=file
                            withContext(Dispatchers.IO) {
                                file.parentFile?.mkdirs()
                                val bitmap=SharedStickerPack.render(motif,style,768)
                                try { file.outputStream().use { check(bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG,100,it)) } } finally { bitmap.recycle() }
                            }
                            check(latest.value==base)
                            val overlay=TextOverlay(text=SharedStickerPack.label(context,motif.title),imageFile=name,style="clean",sticker=true,start=start,end=minOf(base.duration,start+3.0),
                                animationLoop=if(style=="motion"&&motif.motion!=null) when(motif.motion) { "float","slide","swing" -> "float";"twinkle" -> "blink";else -> "pulse" } else "none")
                            val replacing=replacementStickerId!=null
                            if(if(replacing)replaceSticker(base,overlay)else commit(base.copy(overlays=base.overlays+overlay))) { output=null;tool=null;if(!replacing)onLayerSelected(overlay.id) }
                            else onError(context.getString(R.string.l10n_sticker_save))
                        } catch(e:CancellationException) { throw e }
                        catch(e:Exception) { onError(editorFailure(context,e,R.string.l10n_sticker_render)) }
                        finally { output?.delete();mediaBusy=false }
                    }
                }
            })
        "오디오", "오디오 편집" -> {
            val editingAudio = active == "오디오 편집"
            val layer = if(editingAudio) project.audio.firstOrNull { it.id == audioId } else null
            var draft by remember(layer) { mutableStateOf(layer) }
            var audioTab by remember(layer?.id,initialAudioTab) { mutableIntStateOf(initialAudioTab.coerceIn(0,4)) }
            AndroidEditorWorkspace(onDismissRequest = { stopRecording(false); tool = null }, title = { Text(stringResource(if(editingAudio) R.string.frame_edit_audio else R.string.android_shared_ui_026)) }, text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if(!editingAudio) {
                    // Six real source actions, in the same order as Apple.
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        AndroidAudioSourceTile(Modifier.weight(1f), stringResource(R.string.parity_music), Icons.Rounded.MusicNote, recorder == null) { tool = "내장 음원" }
                        AndroidAudioSourceTile(Modifier.weight(1f), stringResource(R.string.parity_sounds), Icons.Rounded.GraphicEq, recorder == null) { tool = "효과음 목록" }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        AndroidAudioSourceTile(Modifier.weight(1f), stringResource(R.string.parity_voice_generate), Icons.Rounded.RecordVoiceOver, recorder == null) { tool = "음성 생성" }
                        AndroidAudioSourceTile(Modifier.weight(1f), stringResource(if(recorder!=null)R.string.parity_ui_record_stop else R.string.parity_ui_record), if (recorder != null) Icons.Rounded.Stop else Icons.Rounded.Mic, true) {
                            if (recorder != null) stopRecording(true)
                            else if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) beginRecording()
                            else permission.launch(Manifest.permission.RECORD_AUDIO)
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        AndroidAudioSourceTile(Modifier.weight(1f), stringResource(R.string.parity_ui_import), Icons.Rounded.FolderOpen, recorder == null) { audioPicker.launch(arrayOf("audio/*")) }
                        AndroidAudioSourceTile(Modifier.weight(1f), stringResource(R.string.parity_favorites), Icons.Rounded.Star, recorder == null) { tool = "즐겨찾기 목록" }
                    }
                    }
                    draft?.let { a ->
                        Text(a.name,style=MaterialTheme.typography.titleMedium)
                        Text("${a.start.timeLabel()} – ${a.end.timeLabel()}",style=MaterialTheme.typography.labelMedium)
                        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                            listOf(R.string.tool_order_volume to Icons.Rounded.VolumeUp,
                                R.string.frame_audio_fade to Icons.Rounded.GraphicEq,
                                R.string.frame_audio_speed to Icons.Rounded.Speed,
                                R.string.tool_order_keyframes to Icons.Rounded.Diamond,
                                R.string.frame_audio_actions to Icons.Rounded.MoreHoriz).forEachIndexed { index,(title,icon) ->
                                TextButton(onClick={audioTab=index},modifier=Modifier.width(74.dp)) {
                                    Column(horizontalAlignment=Alignment.CenterHorizontally) {
                                        if(index==3) FrameKeyframeIcon(false,null,MaterialTheme.colorScheme.primary,Modifier.size(22.dp))
                                        else Icon(icon,null,tint=if(audioTab==index)MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                                        Text(stringResource(title),fontSize=11.sp,maxLines=1)
                                    }
                                }
                            }
                        }
                        HorizontalDivider()
                        AudioWaveform(repository.assetFile(project,a.fileName),a.sourceStart,a.sourceEnd)
                        if(audioTab==0) {
                        RangeControl(stringResource(R.string.tool_order_volume), a.volume, 0f..2f,percent=true) { draft = a.copy(volume = it) }
                        Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.parity15_voice_track),Modifier.weight(1f));Switch(a.voice,{draft=a.copy(voice=it,duckUnderVoice=if(it)false else a.duckUnderVoice)})}
                        Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.parity15_duck_voice),Modifier.weight(1f));Switch(a.duckUnderVoice,{draft=a.copy(duckUnderVoice=it)},enabled=!a.voice)}
                        Text(stringResource(R.string.parity15_duck_hint),fontSize=11.sp)
                        }
                        if(audioTab==1) {
                        RangeControl(stringResource(R.string.frame_fade_in), a.fadeIn.toFloat(), 0f..minOf(5f, a.duration.toFloat()).coerceAtLeast(.001f)) { draft = a.copy(fadeIn = it.toDouble()) }
                        RangeControl(stringResource(R.string.frame_fade_out), a.fadeOut.toFloat(), 0f..minOf(5f, a.duration.toFloat()).coerceAtLeast(.001f)) { draft = a.copy(fadeOut = it.toDouble()) }
                        }
                        if(audioTab==2) RangeControl("×",a.playbackSpeed.toFloat(),.25f..4f,resetValue=1f) { draft=a.copy(speed=it.toDouble()) }
                        if(audioTab==3) {
                        val sourceAtCursor=a.sourceAt(playhead.toDouble())
                        val atKey=a.gainKeys.firstOrNull { kotlin.math.abs(it.sourceTime-sourceAtCursor)<.001 }
                        Text(stringResource(R.string.parity_audio_keys,a.gainKeys.count { it.sourceTime in a.sourceStart..a.sourceEnd }))
                        Row(verticalAlignment=Alignment.CenterVertically) {
                            TextButton(onClick={
                                draft=if(atKey!=null)a.copy(gainKeys=a.gainKeys.filterNot { it==atKey })
                                    else a.withGainKey(sourceAtCursor,a.gainEvaluator().gainAt(sourceAtCursor))
                            }){FrameKeyframeIcon(atKey!=null,null,MaterialTheme.colorScheme.primary,Modifier.size(22.dp));Text(stringResource(if(atKey!=null)R.string.parity_key_remove else R.string.parity_key_add))}
                            if(a.gainKeys.isNotEmpty())TextButton(onClick={draft=a.copy(gainKeys=emptyList())}){Text(stringResource(R.string.parity_key_clear))}
                        }
                        if(atKey!=null)RangeControl(stringResource(R.string.parity_key_gain),atKey.gain,0f..2f,percent=true){draft=a.withGainKey(atKey.sourceTime,it)}
                        }
                        if(audioTab==4) {
                        Text(stringResource(R.string.frame_noise_gate_hint),fontSize=11.sp)
                        RangeControl(stringResource(R.string.frame_noise_gate),a.noiseThreshold,0f.. .15f,percent=true){draft=a.copy(noiseThreshold=it)}
                        RangeControl(stringResource(R.string.frame_audio_pitch),a.pitchSemitones,-12f..12f){draft=a.copy(pitchSemitones=it)}
                        RangeControl(stringResource(R.string.l10n_position), a.start.toFloat(), 0f..maxOf(.001f, (project.duration - a.duration).toFloat())) { draft = a.copy(start = it.toDouble()) }
                        Row(Modifier.horizontalScroll(rememberScrollState())) {
                            TextButton(onClick = {
                                val split = a.split(playhead.toDouble())
                                if (split == null) onError(context.getString(R.string.l10n_audio_split))
                                else if (commit(project.copy(audio = project.audio.flatMap { if (it.id == a.id) listOf(split.first, split.second) else listOf(it) }))) audioId = split.first.id
                            }) { Text(stringResource(R.string.android_shared_ui_012)) }
                            TextButton(onClick = {
                                val updated = project.copy(audio = project.audio.map { if (it.id == a.id) a else it }).duplicateAudio(a.id)
                                if (updated.audio.size == project.audio.size) onError(context.getString(R.string.l10n_duplicate_space)) else commit(updated)
                            }) { Text(stringResource(R.string.android_shared_ui_011)) }
                            TextButton(onClick = { if(commit(project.copy(audio = project.audio.filterNot { it.id == a.id }))) { audioId = null; tool = null } }) { Text(stringResource(R.string.android_shared_ui_015)) }
                        }
                    }
                    }

                }
            }, confirmButton = { TextButton(onClick = {
                if (recorder != null) stopRecording(true)
                else if (draft?.let { a -> if(a.end>project.duration+.001) {onError(context.getString(R.string.frame_audio_range_error));false} else commit(project.copy(audio = project.audio.map { if (it.id == a.id) a else it })) } == false) return@TextButton
                tool = null
            }) { Text(stringResource(R.string.android_shared_ui_049)) } }, dismissButton = { TextButton(onClick = { stopRecording(false); tool = null }) { Text(stringResource(R.string.android_shared_ui_006)) } })
        }
        "원본 오디오" -> {
            val clip = project.clips.firstOrNull { "original:"+it.id==audioId && !it.originalAudioDetached }
            if(clip!=null) {
                var draft by remember(clip) { mutableStateOf(clip.appearance) }
                var originalTab by remember(clip.id,initialAudioTab) { mutableIntStateOf(initialAudioTab.coerceIn(0,2)) }
                AndroidEditorWorkspace(onDismissRequest={tool=null},title={Text(stringResource(R.string.frame_original_audio))},text={
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                        Text(stringResource(R.string.frame_linked_audio),style=MaterialTheme.typography.labelMedium)
                        AudioWaveform(repository.mediaFile(project,clip),clip.start,clip.end)
                        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                            FilterChip(selected=originalTab==0,onClick={originalTab=0},label={Text(stringResource(R.string.tool_order_volume))})
                            FilterChip(selected=originalTab==1,onClick={originalTab=1},label={Text(stringResource(R.string.frame_audio_fade))})
                            FilterChip(selected=originalTab==2,onClick={originalTab=2},label={Text(stringResource(R.string.tool_order_keyframes))})
                        }
                        if(originalTab==0) RangeControl(stringResource(R.string.tool_order_volume),draft.volume,0f..2f,percent=true){draft=draft.copy(volume=it)}
                        else if(originalTab==1) {
                            RangeControl(stringResource(R.string.frame_fade_in),draft.fadeIn.toFloat(),0f..minOf(5f,clip.duration.toFloat()).coerceAtLeast(.001f)){draft=draft.copy(fadeIn=it.toDouble())}
                            RangeControl(stringResource(R.string.frame_fade_out),draft.fadeOut.toFloat(),0f..minOf(5f,clip.duration.toFloat()).coerceAtLeast(.001f)){draft=draft.copy(fadeOut=it.toDouble())}
                        }
                        Text(stringResource(R.string.frame_noise_gate_hint),fontSize=11.sp)
                        RangeControl(stringResource(R.string.frame_noise_gate),draft.noiseThreshold,0f.. .15f,percent=true){draft=draft.copy(noiseThreshold=it)}
                        RangeControl(stringResource(R.string.frame_audio_pitch),draft.pitchSemitones,-12f..12f){draft=draft.copy(pitchSemitones=it)}
                        if(originalTab==2) {
                            val start=MainClipIndex(project.clips).start(clip.id)?:0.0
                            var local by remember(clip.id){mutableFloatStateOf((playhead-start).toFloat().coerceIn(0f,clip.duration.toFloat()))}
                            val source=clip.timeMap.sourceAt(local.toDouble())
                            val key=draft.originalGainKeys.minByOrNull{kotlin.math.abs(it.sourceTime-source)}?.takeIf{kotlin.math.abs(clip.timeMap.localAt(it.sourceTime)-local)<=1.0/60}
                            Slider(local,{local=it},valueRange=0f..clip.duration.toFloat().coerceAtLeast(.001f))
                            Text(String.format(Locale.US,"%.2f s",start+local))
                            TextButton(onClick={
                                draft=if(key!=null)draft.copy(originalGainKeys=draft.originalGainKeys.filterNot{it==key})
                                    else draft.withOriginalGainKey(source,AudioGainEvaluator(draft.volume,draft.originalGainKeys).gainAt(source))
                            }){FrameKeyframeIcon(key!=null,null,MaterialTheme.colorScheme.primary,Modifier.size(18.dp));Text(stringResource(if(key==null)R.string.parity_key_add else R.string.parity_key_remove))}
                            RangeControl(stringResource(R.string.tool_order_volume),AudioGainEvaluator(draft.volume,draft.originalGainKeys).gainAt(source),0f..2f,percent=true){v->
                                draft=draft.withOriginalGainKey(key?.sourceTime?:source,v)
                            }
                            Row(Modifier.horizontalScroll(rememberScrollState())){
                                draft.originalGainKeys.filter{it.sourceTime in clip.start..clip.end}.forEach{k->TextButton(onClick={local=clip.timeMap.localAt(k.sourceTime).toFloat()}){Text(String.format(Locale.US,"%.2f",start+clip.timeMap.localAt(k.sourceTime)))}}
                            }
                        }
                        TextButton(enabled=clip.speedCurve==null&&clip.speed in .25..4.0&&!clip.isImage,onClick={
                            val start=MainClipIndex(project.clips).start(clip.id) ?: return@TextButton
                            val detached=AudioLayer(fileName=clip.fileName,name=context.getString(R.string.frame_original_audio),sourceDuration=clip.sourceDuration,
                                sourceStart=clip.start,sourceEnd=clip.end,start=start,speed=clip.speed,volume=draft.volume,fadeIn=draft.fadeIn,fadeOut=draft.fadeOut,
                                gainKeys=draft.originalGainKeys,originalClipId=clip.id,noiseThreshold=draft.noiseThreshold,pitchSemitones=draft.pitchSemitones)
                            if(commit(project.copy(clips=project.clips.map { if(it.id==clip.id) it.copy(originalAudioDetached=true,appearance=draft) else it },
                                audio=project.audio+detached))) { audioId=detached.id;tool="오디오 편집" }
                        }) {Icon(Icons.Rounded.LinkOff,null);Text(stringResource(R.string.frame_detach_audio))}
                    }
                },confirmButton={TextButton(onClick={if(commit(project.copy(clips=project.clips.map{if(it.id==clip.id)it.copy(appearance=draft)else it})))tool=null}){Text(stringResource(R.string.android_shared_ui_049))}},
                dismissButton={TextButton(onClick={tool=null}){Text(stringResource(R.string.android_shared_ui_035))}})
            }
        }
        "내장 음원", "효과음 목록", "즐겨찾기 목록" -> SharedAudioLibraryDialog(project,repository,playhead.toDouble(),
            initialKind=if(active=="효과음 목록")"effects" else "music",initialFavorites=active=="즐겨찾기 목록",
            dismiss={tool="오디오"},onAdded={ layer ->
            if(latest.value==project) {
                if(commit(project.copy(audio=project.audio+layer))){audioId=layer.id;if(practiceProgress!=null)tool="오디오 편집" else {tool=null;onLayerSelected(layer.id)}}
                else repository.assetFile(project,layer.fileName).delete()
            } else { repository.assetFile(project,layer.fileName).delete();onError(context.getString(R.string.l10n_project_changed));tool="오디오" }
        })
        "음성 생성" -> VoiceGenerationDialog(project,repository,playhead.toDouble(),dismiss={tool="오디오"},onAdded={layer ->
            if(latest.value==project) {
                if(commit(project.copy(audio=project.audio+layer))){audioId=layer.id;if(practiceProgress!=null)tool="오디오 편집" else {tool=null;onLayerSelected(layer.id)}}
                else repository.assetFile(project,layer.fileName).delete()
            } else { repository.assetFile(project,layer.fileName).delete();onError(context.getString(R.string.l10n_project_changed));tool="오디오" }
        })
        "PIP 추가" -> Row(Modifier.fillMaxWidth().height(48.dp).horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically){
            IconButton(onClick={tool=null},modifier=Modifier.size(40.dp)){Icon(Icons.Rounded.ChevronLeft,stringResource(R.string.editor_back))}
            TextButton(onClick={pipPicker.launch(arrayOf("video/*","image/*"))}){AndroidEditorToolTile(AndroidToolbarTool.ADD)}
            TextButton(onClick={tool=null;onManageLayers()}){Column(horizontalAlignment=Alignment.CenterHorizontally){Icon(Icons.Rounded.Layers,null,modifier=Modifier.size(18.dp));Text(stringResource(R.string.frame_manage_tracks),fontSize=10.sp)}}
            if(project.videoLayers.isNotEmpty())TextButton(onClick={videoId=project.videoLayers.last().id;tool="PIP 레이아웃"}){Column(horizontalAlignment=Alignment.CenterHorizontally){Icon(Icons.Rounded.GridOn,null,modifier=Modifier.size(18.dp));Text(stringResource(R.string.android_shared_ui_007),fontSize=10.sp)}}
        }
        "PIP" -> project.videoLayers.firstOrNull{it.id==videoId}?.let{layer->
            PipDetailWorkspace(project,layer,pipDetailTool,repository,playhead.toDouble(),{tool=null},onError){updated->
                if(commit(updated)){tool=null;true}else false
            }
        }
        "PIP 레이아웃" -> {
            val layer = project.videoLayers.firstOrNull { it.id == videoId }
            var draft by remember(layer) { mutableStateOf(layer) }
            var layoutDrafts by remember(project.id){mutableStateOf<Map<String,LayoutCell?>>(emptyMap())}
            AndroidEditorWorkspace(onDismissRequest = { tool = null }, title = { Text(stringResource(R.string.android_shared_ui_007)) }, text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    Row(Modifier.horizontalScroll(rememberScrollState())) { project.videoLayers.forEachIndexed { i, item ->
                        FilterChip(selected = item.id == layer?.id, onClick = { videoId = item.id }, label = { Text("PIP ${i+1}") })
                    } }
                    draft?.let { v ->
                        if(v.clip.isImage){
                            var photoDurationOpen by remember(v.id){mutableStateOf(false)}
                            TextButton(enabled=!project.trackState(v.id).locked&&!project.trackState(v.id).hidden,onClick={photoDurationOpen=true}){Text(stringResource(R.string.l10n_duration)+" · "+String.format(java.util.Locale.getDefault(),"%.2f",v.clip.duration))}
                            if(photoDurationOpen)PhotoDurationDialog(v.clip.duration,minOf(3600.0,project.duration-v.start),{photoDurationOpen=false}){seconds->
                                val changed=v.clip.resizedPhoto(seconds)
                                if(changed==null)false else {draft=v.copy(clip=changed);photoDurationOpen=false;true}
                            }
                        }
                        Text(stringResource(R.string.android_shared_ui_007))
                        ChoiceRow(listOf("free" to stringResource(R.string.l10n_free), "topLeft" to stringResource(R.string.l10n_top_left), "topRight" to stringResource(R.string.l10n_top_right),
                            "bottomLeft" to stringResource(R.string.l10n_bottom_left), "bottomRight" to stringResource(R.string.l10n_bottom_right), "sideBySide" to stringResource(R.string.l10n_side_by_side), "stacked" to stringResource(R.string.l10n_stacked), "grid" to stringResource(R.string.l10n_grid)),
                            if (v.layout == null) "free" else "") { id ->
                            val preset = VideoLayoutPreset.entries.firstOrNull { it.stableId == id } ?: return@ChoiceRow
                            if (preset == VideoLayoutPreset.FREE) draft = v.copy(layout = null)
                            else if (preset.cells.size == 1) draft = v.copy(layout = preset.cells.single())
                            else {
                                val group = project.videoLayers.filter { it.start <= playhead && it.end > playhead }
                                if (group.size != preset.cells.size) onError(context.getString(R.string.l10n_pip_count,preset.cells.size))
                                else {
                                    val cells = group.zip(preset.cells).associate { (layer, cell) -> layer.id to cell }
                                    if(group.any{project.trackState(it.id).locked||project.trackState(it.id).hidden})onError(context.getString(R.string.l10n_project_changed))
                                    else {layoutDrafts=layoutDrafts+cells;draft=v.copy(layout=cells[v.id]?:v.layout)}
                                }
                            }
                        }
                        RangeControl(stringResource(R.string.l10n_start_time), v.start.toFloat(), 0f..maxOf(.001f, (project.duration - v.clip.duration).toFloat())) { draft = v.copy(start = it.toDouble()) }
                        if (v.layout == null) {
                            AppliedToolText(stringResource(R.string.android_shared_ui_028), layer?.let { it.x != .65f || it.y != .65f } == true)
                            Text(stringResource(R.string.l10n_center_position))
                            RangeControl("X", v.x-.5f, -1.5f..1.5f, percent = true, resetValue = 0f) { draft = v.copy(x = it+.5f) }
                            RangeControl("Y", v.y-.5f, -1.5f..1.5f, percent = true, resetValue = 0f) { draft = v.copy(y = it+.5f) }
                            TextButton(onClick = { draft = v.copy(x=.5f,y=.5f) }) { Text(stringResource(R.string.android_shared_ui_048)) }
                            AppliedToolText(stringResource(R.string.android_shared_ui_036), layer?.scale?.let { it != .35f } == true)
                            RangeControl(stringResource(R.string.l10n_size), v.scale, .1f..2f) { draft = v.copy(scale = it) }
                        }
                        AppliedToolText(stringResource(R.string.android_shared_ui_013), layer?.opacity?.let { it != 1f } == true)
                        RangeControl(stringResource(R.string.l10n_opacity), v.opacity, 0f..1f) { draft = v.copy(opacity = it) }
                        ChromaControls(v.clip.appearance.chroma,repository.mediaFile(project,v.clip),v.clip.timeMap.sourceAt((playhead-v.start).coerceIn(0.0,v.clip.duration)),v.clip.isImage){draft=v.copy(clip=v.clip.copy(appearance=v.clip.appearance.copy(chroma=it)))}
                        PersonCutoutControls(v.clip.appearance.personCutout){draft=v.copy(clip=v.clip.copy(appearance=v.clip.appearance.copy(personCutout=it)))}
                        TextButton(onClick = { if(commit(project.copy(videoLayers = project.videoLayers.filterNot { it.id == v.id }))) videoId = null }) { Text(stringResource(R.string.android_shared_ui_015)) }
                    }
                }
            }, confirmButton = { TextButton(onClick = { if(draft?.let { v -> commit(project.copy(videoLayers = project.videoLayers.map { item->if(item.id==v.id)v else if(item.id in layoutDrafts)item.copy(layout=layoutDrafts[item.id])else item })) } != false) tool = null }) { Text(stringResource(R.string.android_shared_ui_049)) } },
                dismissButton = { TextButton(onClick = { tool = null }) { Text(stringResource(R.string.android_shared_ui_035)) } })
        }
        "자동 자막" -> SubtitleDialog(project, selected, repository, { tool = "텍스트 추가" }, { updated -> if(commit(updated))tool = null })
        "SRT 가져오기","SRT 내보내기" -> SubtitleDialog(project,selected,repository,{tool="텍스트 추가"},{updated->if(commit(updated))tool=null},srtAction=if(active=="SRT 가져오기")"import" else "export")
        "번역" -> TranslationDialog(project, { tool = "텍스트 추가" }, { updated -> if(commit(updated))tool = null })
        "프레임 캡처" -> FrameCaptureWorkspace(project,repository,playhead.toDouble(),{tool=null},onError)
        "그리기" -> {
            val existing=project.overlays.firstOrNull { it.id==drawingId && it.drawing!=null }
            DrawingEditorWorkspace(project,repository,playhead.toDouble(),existing,{tool=null},onError) { doc ->
                val start=playhead.toDouble().coerceIn(0.0,(project.duration-.05).coerceAtLeast(0.0))
                val updated=if(existing!=null)project.copy(overlays=project.overlays.map { if(it.id==existing.id)it.copy(drawing=doc)else it })
                    else project.copy(overlays=project.overlays+TextOverlay(text=context.getString(R.string.parity_completion_drawing),style="clean",start=start,end=minOf(project.duration,start+3.0),sticker=true,drawing=doc))
                if(latest.value!=project){onError(context.getString(R.string.l10n_project_changed));false}else commit(updated).also { if(it)tool=null }
            }
        }
        "프로젝트 프록시" -> ProjectProxyWorkspace(project,repository,{tool=null},{updated->if(commit(updated))tool=null})
        "프록시" -> selected?.let { clip -> ProxyDialog(project, clip, repository, { tool = null }, { updated -> if(commit(updated))tool = null }) }
        SmartMode.SECTION_TITLE -> selected?.let { SmartEditorDialog(project, it, repository, { tool = null }, { updated ->
            if (latest.value == project) { if(commit(updated))tool = null }
            else onError(context.getString(R.string.l10n_analysis_changed))
        }) }
    }
    }
    val placement=editorModePlacement(tool)
    val ownsPreview=editorContent!=null&&placement==EditorModePlacement.OWN_PREVIEW
    val ownershipCallback=rememberUpdatedState(onPreviewOwnershipChanged)
    DisposableEffect(ownsPreview){
        if(ownsPreview)ownershipCallback.value(true)
        onDispose{if(ownsPreview)ownershipCallback.value(false)}
    }
    if(editorContent==null){toolbar();modeContent()}
    else if(tool!=null&&placement==EditorModePlacement.SHARED_PREVIEW){
        CompositionLocalProvider(LocalInlineEditorMode provides InlineEditorMode(placement,tool.orEmpty(),modePreview)){modeContent()}
    }else if(tool!=null&&placement==EditorModePlacement.OWN_PREVIEW){
        CompositionLocalProvider(LocalInlineEditorMode provides InlineEditorMode(placement,tool.orEmpty())){modeContent()}
    }else if(tool!=null&&placement==EditorModePlacement.TOOLBAR){
        editorContent{CompositionLocalProvider(LocalInlineEditorMode provides InlineEditorMode(placement,tool.orEmpty())){modeContent()}}
    }else{editorContent(toolbar);modeContent()}
}

@Composable
private fun AndroidAudioSourceTile(modifier: Modifier, title: String, icon: ImageVector, enabled: Boolean, action: () -> Unit) {
    OutlinedCard(onClick = action, enabled = enabled, modifier = modifier.heightIn(min = 64.dp),
        shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp)) {
        Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(icon, null, tint = if (enabled) MaterialTheme.colorScheme.primary else LocalContentColor.current, modifier = Modifier.size(22.dp))
            Text(title, fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
    }
}

// Dedicated editing surface shared by tools and catalogs. Keep the existing
// confirm/dismiss callbacks (including cancellation and busy guards) intact.
@Composable
internal fun AndroidEditorWorkspace(
    onDismissRequest: () -> Unit,
    title: @Composable () -> Unit,
    text: @Composable () -> Unit,
    confirmButton: @Composable () -> Unit,
    dismissButton: (@Composable () -> Unit)? = null,
) {
    val inline=LocalInlineEditorMode.current
    val panel:@Composable (Modifier)->Unit={modifier->
        Surface(modifier,color=MaterialTheme.colorScheme.surface){
            Column(Modifier.fillMaxSize().imePadding()){
                BoxWithConstraints(Modifier.fillMaxWidth()) {
                    val sideWidth = minOf(100.dp, maxWidth * .27f)
                    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).padding(horizontal=4.dp),verticalAlignment=Alignment.CenterVertically){
                        Box(Modifier.width(sideWidth),contentAlignment=Alignment.CenterStart){
                            if(dismissButton!=null)dismissButton()else IconButton(onClick=onDismissRequest,modifier=Modifier.size(40.dp)){Icon(Icons.Rounded.Close,stringResource(R.string.android_shared_ui_035))}
                        }
                        Box(Modifier.weight(1f),contentAlignment=Alignment.Center){
                            ProvideTextStyle(MaterialTheme.typography.titleSmall.copy(textAlign=TextAlign.Center)){title()}
                        }
                        Box(Modifier.width(sideWidth),contentAlignment=Alignment.CenterEnd){confirmButton()}
                    }
                }
                HorizontalDivider()
                Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal=8.dp,vertical=4.dp)){text()}
            }
        }
    }
    if(inline!=null){
        androidx.activity.compose.BackHandler(onBack=onDismissRequest)
        val preview=inline.preview
        when{
            inline.placement==EditorModePlacement.SHARED_PREVIEW&&preview!=null->FrameEditorSplit(
                modeKey=if(inline.route in listOf("오디오","내장 음원","효과음 목록","즐겨찾기 목록","음성 생성"))"audio" else if(inline.route in listOf("스티커","내장 스티커"))"sticker" else inline.route,
                preview=preview,panel=panel)
            inline.placement==EditorModePlacement.TOOLBAR->panel(Modifier.fillMaxWidth().height(180.dp))
            else->panel(Modifier.fillMaxSize())
        }
    }else androidx.compose.ui.window.Dialog(onDismissRequest=onDismissRequest,
        properties=androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth=false)){
        panel(Modifier.fillMaxSize().safeDrawingPadding())
    }
}

// The tool tile is purely presentational: the existing command, tutorial and
// enablement routes above remain the source of truth.
private fun androidEditorToolIcon(entry: AndroidToolbarTool): ImageVector = when (entry) {
    AndroidToolbarTool.PHOTO_DURATION -> Icons.Rounded.Schedule
    AndroidToolbarTool.SPLIT -> Icons.Rounded.ContentCut
    AndroidToolbarTool.TRIM_START -> Icons.Rounded.FirstPage
    AndroidToolbarTool.TRIM_END -> Icons.Rounded.LastPage
    AndroidToolbarTool.DUPLICATE -> Icons.Rounded.ContentCopy
    AndroidToolbarTool.DELETE -> Icons.Rounded.Delete
    AndroidToolbarTool.EDIT -> Icons.Rounded.ContentCut
    AndroidToolbarTool.VIDEO_ROTATE -> Icons.Rounded.RotateRight
    AndroidToolbarTool.VIDEO_CROP -> Icons.Rounded.Crop
    AndroidToolbarTool.VIDEO_OPACITY -> Icons.Rounded.Opacity
    AndroidToolbarTool.VIDEO_POSITION -> Icons.Rounded.OpenWith
    AndroidToolbarTool.VIDEO_SCALE -> Icons.Rounded.ZoomOutMap
    AndroidToolbarTool.MORE -> Icons.Rounded.MoreHoriz
    AndroidToolbarTool.SPEED -> Icons.Rounded.Speed
    AndroidToolbarTool.ADD -> Icons.Rounded.Add
    AndroidToolbarTool.EFFECTS -> Icons.Rounded.AutoAwesome
    AndroidToolbarTool.FILTER -> Icons.Rounded.FilterAlt
    AndroidToolbarTool.MOSAIC -> Icons.Rounded.GridOn
    AndroidToolbarTool.TEXT -> Icons.Rounded.TextFields
    AndroidToolbarTool.VOLUME -> Icons.Rounded.VolumeUp
    AndroidToolbarTool.ANIMATION -> Icons.Rounded.Animation
    AndroidToolbarTool.TRANSITION -> Icons.Rounded.SwapHoriz
    AndroidToolbarTool.MASK -> Icons.Rounded.CropSquare
    AndroidToolbarTool.PAN_ZOOM -> Icons.Rounded.ZoomIn
    AndroidToolbarTool.KEYFRAMES -> Icons.Rounded.Diamond
    AndroidToolbarTool.REVERSE -> Icons.Rounded.Replay
    AndroidToolbarTool.AUDIO -> Icons.Rounded.MusicNote
    AndroidToolbarTool.STICKER -> Icons.Rounded.EmojiEmotions
    AndroidToolbarTool.PIP -> Icons.Rounded.PictureInPictureAlt
    AndroidToolbarTool.SMART -> Icons.Rounded.AutoFixHigh
    AndroidToolbarTool.PROXY -> Icons.Rounded.HighQuality
    AndroidToolbarTool.CAPTIONS -> Icons.Rounded.Subtitles
    AndroidToolbarTool.TRANSLATION -> Icons.Rounded.Translate
    AndroidToolbarTool.CANVAS -> Icons.Rounded.AspectRatio
    AndroidToolbarTool.FIT_SIZE -> Icons.Rounded.FitScreen
    AndroidToolbarTool.DRAWING -> Icons.Rounded.Edit
    AndroidToolbarTool.CAPTURE -> Icons.Rounded.CameraAlt
    AndroidToolbarTool.MULTICAM -> Icons.Rounded.VideoLibrary
    AndroidToolbarTool.FREEZE -> Icons.Rounded.PauseCircle
    else -> Icons.Rounded.Tune
}

@Composable
private fun AndroidEditorToolTile(entry: AndroidToolbarTool, applied: Boolean = false) {
    val color = if (applied) MaterialTheme.colorScheme.primary else LocalContentColor.current
    Column(Modifier.fillMaxWidth().then(if (applied) Modifier.semantics { stateDescription = "✓" } else Modifier),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Box(Modifier.size(20.dp), contentAlignment = Alignment.Center) {
            if(entry==AndroidToolbarTool.KEYFRAMES) FrameKeyframeIcon(applied,null,color,Modifier.size(18.dp))
            else Icon(androidEditorToolIcon(entry), null, tint = color, modifier = Modifier.size(18.dp))
            if (applied) Icon(Icons.Rounded.Check, null, tint = color, modifier = Modifier.align(Alignment.TopEnd).size(10.dp))
        }
        Text(stringResource(entry.titleRes), fontSize = 10.sp, lineHeight = 11.sp,
            color = color, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun AppliedToolText(name: String, applied: Boolean) {
    val appliedDescription=stringResource(R.string.l10n_applied)
    val color = if (applied) MaterialTheme.colorScheme.primary else LocalContentColor.current
    Row(verticalAlignment = Alignment.CenterVertically,
        modifier = if (applied) Modifier.semantics { stateDescription = appliedDescription } else Modifier) {
        Text(name, fontSize = 12.sp, color = color)
        Box(Modifier.width(12.dp), contentAlignment = Alignment.Center) {
            if (applied) Text("✓", fontSize = 10.sp, color = color)
        }
    }
}

@Composable
internal fun RangeControl(label: String, value: Float, range: ClosedFloatingPointRange<Float>, percent: Boolean = false, resetValue: Float? = null, change: (Float) -> Unit) {
    val multiplier = if (percent) 100f else 1f
    var numeric by remember { mutableStateOf(false) }
    var typed by remember { mutableStateOf("") }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, modifier = Modifier.width(64.dp), fontSize = 12.sp)
        Slider(value = value.coerceIn(range.start, range.endInclusive), onValueChange = change, valueRange = range, modifier = Modifier.weight(1f))
        val display = if (percent) String.format(Locale.US, "%.0f%%", value*100) else String.format(Locale.US, "%.2f", value)
        if (resetValue == null) Text(display,fontSize = 11.sp,modifier = Modifier.width(45.dp))
        else TextButton(onClick = { typed = (value*multiplier).toString(); numeric = true }) { Text(display,fontSize=11.sp) }
    }
    if (numeric) {
        val parsed = typed.trim().toFloatOrNull()?.div(multiplier)?.takeIf { it.isFinite() && it in range }
        AlertDialog(onDismissRequest = { numeric = false }, title = { Text(label) },
            text = { Column {
                OutlinedTextField(value=typed,onValueChange={typed=it},singleLine=true,
                    label={ Text(if(percent) "%" else stringResource(R.string.l10n_value)) },isError=parsed==null)
                Text(String.format(Locale.US,"%.0f ~ %.0f%s",range.start*multiplier,range.endInclusive*multiplier,if (percent) "%" else ""),fontSize=12.sp)
            } },
            confirmButton = { TextButton(enabled=parsed!=null,onClick={parsed?.let(change);numeric=false}) { Text(stringResource(R.string.android_shared_ui_049)) } },
            dismissButton = { Row {
                TextButton(onClick={resetValue?.let { typed=(it*multiplier).toString() }}) { Text(stringResource(R.string.android_shared_ui_034)) }
                TextButton(onClick={numeric=false}) { Text(stringResource(R.string.android_shared_ui_035)) }
            } })
    }
}

@Composable
internal fun AndroidFilterGrid(selected: String, source:android.graphics.Bitmap?=null, choose: (String) -> Unit) {
    // The selected filter is rendered by the existing composition preview.
    val choices = listOf("none" to R.string.parity_ui_filter_none, "mono" to R.string.parity_ui_filter_mono,
        "warm" to R.string.parity_ui_filter_warm, "cool" to R.string.parity_ui_filter_cool, "negative" to R.string.parity_ui_filter_negative,
        "sepia" to R.string.parity_completion_filter_sepia,
        "faded" to R.string.parity_completion_filter_faded,
        "vivid" to R.string.parity_completion_filter_vivid,
        "noir" to R.string.parity_completion_filter_noir,
        "vintage" to R.string.parity_completion_filter_vintage,
        "cinema" to R.string.parity_completion_filter_cinema,
        "soft" to R.string.parity_completion_filter_soft,
        "blue" to R.string.parity_completion_filter_blue,
        "green" to R.string.parity_completion_filter_green,
        "rose" to R.string.parity_completion_filter_rose,
        "gold" to R.string.parity_completion_filter_gold,
        "silver" to R.string.parity_completion_filter_silver)
    val context=LocalContext.current
    var category by remember { mutableStateOf(SharedColorGrades.get(selected)?.category ?: "basic") }
    val categories=remember { SharedColorGrades.entries.map { it.category }.distinct() }
    Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
        FilterChip(selected=category=="basic",onClick={category="basic"},label={Text(stringResource(R.string.parity_completion_filter_basic))})
        categories.forEach { item ->
            val label=context.resources.getIdentifier("parity_grade_category_"+item,"string",context.packageName)
            FilterChip(selected=category==item,onClick={category=item},label={Text(if(label!=0)stringResource(label)else item)})
        }
    }
    val visible=if(category=="basic") choices else SharedColorGrades.entries.filter { it.category==category }.mapNotNull { entry ->
        val label=context.resources.getIdentifier("parity_"+entry.id,"string",context.packageName)
        if(label!=0)entry.id to label else null
    }
    visible.chunked(2).forEach { row ->
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            row.forEach { (id, label) ->
                OutlinedCard(onClick = { choose(id) }, modifier = Modifier.weight(1f).heightIn(min = 56.dp),
                    border = androidx.compose.foundation.BorderStroke(1.dp, if (id == selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)) {
                    Column(Modifier.fillMaxWidth().padding(5.dp)){
                        FilterModeThumbnail(source,id,Modifier.fillMaxWidth().aspectRatio(16f/9f))
                        Row(Modifier.fillMaxWidth().padding(4.dp),verticalAlignment=Alignment.CenterVertically){
                            Text(stringResource(label),Modifier.weight(1f),fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                            if(id==selected)Icon(Icons.Rounded.Check,null,tint=MaterialTheme.colorScheme.primary,modifier=Modifier.size(16.dp))
                        }
                    }
                }
            }
            if (row.size == 1) Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
internal fun ChoiceRow(items: List<Pair<String,String>>, selected: String, change: (String) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        items.forEach { (id, label) -> FilterChip(selected = id == selected, onClick = { change(id) }, label = { Text(editorPresetLabel(label)) }) }
    }
}

@OptIn(UnstableApi::class)
@Composable
private fun ClipAppearanceDialog(project: EditProject, clip: EditClip, mode: String, cursor: Double,
                                 repository: ProjectRepository, dismiss: () -> Unit, save: (ClipAppearance, Boolean) -> Unit) {
    val context = LocalContext.current
    val trackingScope=rememberCoroutineScope()
    var trackingJob by remember(clip.id){mutableStateOf<Job?>(null)}
    var trackingProgress by remember(clip.id){mutableFloatStateOf(0f)}
    var trackingError by remember(clip.id){mutableStateOf<String?>(null)}
    var trackingFaces by remember(clip.id){mutableStateOf<List<MosaicBox>>(emptyList())}
    var pendingTracking by remember(clip.id){mutableStateOf<Pair<String,SubjectTrackResult>?>(null)}
    DisposableEffect(clip.id){onDispose{trackingJob?.cancel()}}
    var draft by remember(clip, mode) { mutableStateOf(clip.appearance) }
    var lutError by remember{mutableStateOf<String?>(null)}
    var lutBusy by remember{mutableStateOf(false)}
    val lutPicker=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null&&!lutBusy){
            lutBusy=true;lutError=null
            trackingScope.launch{
                val output=repository.assetFile(project,"lut_"+UUID.randomUUID()+".cube")
                try{
                    withContext(Dispatchers.IO){
                        context.contentResolver.openInputStream(uri)?.use{input->
                            output.parentFile?.mkdirs()
                            output.outputStream().use{out->
                                val buffer=ByteArray(8192);var total=0L
                                while(true){
                                    kotlinx.coroutines.currentCoroutineContext().ensureActive()
                                    val count=input.read(buffer);if(count<0)break
                                    total+=count;require(total<=16L*1024*1024){"LUT file is too large"}
                                    out.write(buffer,0,count)
                                }
                            }
                        }?:error("Cannot read LUT")
                        output.bufferedReader().useLines{CubeLut.parse(it)}
                    }
                    draft=draft.copy(filter="none",lutFile=output.name,lutIntensity=1f)
                }catch(e:CancellationException){output.delete();throw e}
                catch(e:Exception){output.delete();lutError=editorFailure(context,e,R.string.frame_lut_invalid)}
                finally{lutBusy=false}
            }
        }
    }
    var allEffects by remember(clip.id,mode) { mutableStateOf(false) }
    var allTransitions by remember(clip.id,mode){mutableStateOf(false)}
    val nextClip=project.clips.getOrNull(project.clips.indexOf(clip)+1)
    val transitionCap=minOf(clip.duration,nextClip?.duration?:0.0).coerceAtLeast(0.0)
    val existingTransition=remember(project.clips,clip.id){resolvedTransitions(project.clips).getOrNull(project.clips.indexOf(clip))}
    var effectPage by remember(clip.id,mode) { mutableIntStateOf(0) }
    var regionId by remember(clip.id) { mutableStateOf<String?>(null) }
    var mosaicTime by remember(clip.id) { mutableDoubleStateOf(clip.timeMap.sourceAt(cursor-(MainClipIndex(project.clips).start(clip.id)?:0.0))) }
    val start = MainClipIndex(project.clips).start(clip.id) ?: 0.0
    var aTime by remember { mutableFloatStateOf((clip.appearance.panZoomStart ?: clip.start).toFloat().coerceIn(clip.start.toFloat(), clip.end.toFloat())) }
    var bTime by remember { mutableFloatStateOf((clip.appearance.panZoomEnd ?: clip.end).toFloat().coerceIn(clip.start.toFloat(), clip.end.toFloat())) }
    var aPose by remember { mutableStateOf(clip.appearance.poseAt(aTime.toDouble())) }
    var bPose by remember { mutableStateOf(clip.appearance.poseAt(bTime.toDouble())) }
    var keyTime by remember { mutableFloatStateOf(clip.timeMap.sourceAt(cursor-start).toFloat()) }
    var copiedPose by remember { mutableStateOf<ClipPose?>(null) }
    var keyframeTab by remember(clip.id) { mutableIntStateOf(0) }
    var autoKey by remember(clip.id) { mutableStateOf(true) }
    var motionChannel by remember(clip.id){mutableStateOf(ClipMotionChannel.X)}
    var changedOnly by remember(clip.id){mutableStateOf(false)}
    val motionUndo=remember(clip.id){mutableStateListOf<ClipAppearance>()}
    val motionRedo=remember(clip.id){mutableStateListOf<ClipAppearance>()}
    fun updateMotion(next:ClipAppearance){if(next!=draft){motionUndo.add(draft);if(motionUndo.size>60)motionUndo.removeAt(0);motionRedo.clear();draft=next}}
    var anchorVisible by remember(clip.id) { mutableStateOf(false) }
    var animationPreviewPart by remember { mutableStateOf(if (draft.animationIn != "none") "시작" else if (draft.animationOut != "none") "종료" else "반복") }
    var animationPreviewRevision by remember { mutableIntStateOf(0) }
    var playing by remember { mutableStateOf(mode == "화면전환" || (mode == "애니메이션" &&
        listOf(draft.animationIn,draft.animationOut,draft.animationLoop).any { it != "none" })) }
    var previewError by remember { mutableStateOf<String?>(null) }
    var previewPreparing by remember { mutableStateOf(false) }
    var builtAppearance by remember(clip.id, mode) { mutableStateOf<ClipAppearance?>(null) }
    var retryPreview by remember { mutableIntStateOf(0) }
    var playbackClock by remember(clip.id,mode) { mutableDoubleStateOf(cursor.coerceIn(start,start+clip.duration)) }
    var requestedDetailTime by remember(clip.id,mode) { mutableStateOf<Double?>(null) }
    fun chooseTransition(id:String){
        val before=(draft.transitionBefore?:existingTransition?.before?:.3).coerceIn(0.0,transitionCap)
        val after=(draft.transitionAfter?:existingTransition?.after?:.3).coerceIn(0.0,transitionCap)
        val b=if(before+after<.001)minOf(.3,transitionCap)else before
        val a=if(before+after<.001)minOf(.3,transitionCap)else after
        draft=draft.copy(transition=id,transitionTarget=nextClip?.id,transitionBefore=b,transitionAfter=a,transitionSeconds=b+a)
        playing=true;requestedDetailTime=null
    }
    val detailWatch=remember(clip.id,mode){PreviewProgressWatch()}
    var anchorAspects by remember(clip.id) { mutableStateOf<Pair<Float,Float>?>(null) }
    LaunchedEffect(clip.id, mode) {
        if (mode == "키프레임" || mode == "Pan & Zoom") anchorAspects = withContext(Dispatchers.IO) {
            runCatching {
                val canvas = repository.canvasSize(project,720)
                val source = repository.canvasSize(project.copy(clips=listOf(clip),canvasRatio="source"),720)
                (canvas.width.toFloat()/canvas.height) to (source.width.toFloat()/source.height)
            }.getOrNull()
        }
    }
    val effective = if (mode == "Pan & Zoom" && bTime > aTime) draft.panZoom(aTime.toDouble(), bTime.toDouble(), aPose, bPose)
        else pendingTracking?.let { (id,result)->draft.copy(mosaicRegions=draft.mosaicRegions.map{ if(it.id==id)result.applyTo(it)else it }) } ?: draft
    val previewProject=remember(project,clip.id,effective,allTransitions) {
        if(mode=="화면전환"&&(effective!=clip.appearance||allTransitions))project.applyTransition(clip.id,effective,allTransitions)
        else project.copy(clips=project.clips.map { if(it.id==clip.id)it.copy(appearance=effective)else it })
    }
    val multipleInputs=remember(previewProject.clips,previewProject.videoLayers){needsMultiplePreviewInputs(previewProject)}
    val player=remember(clip.id,multipleInputs,retryPreview){createPreviewPlayer(context,multipleInputs)}
    DisposableEffect(player) {
        builtAppearance=null
        val listener=object:Player.Listener{override fun onPlayerError(error:PlaybackException){
            builtAppearance=null;previewError=error.errorCodeName+": "+editorFailure(context,error,R.string.l10n_preview_failed);playing=false;player.pause()
        }}
        player.addListener(listener)
        onDispose{player.removeListener(listener);player.release()}
    }
    val previewStart = when (mode) {
        "화면전환" -> (start + clip.duration - (draft.transitionBefore?:existingTransition?.before?:.3) - .35).coerceAtLeast(start)
        "키프레임" -> start + clip.timeMap.localAt(keyTime.toDouble())
        "모자이크" -> (start + clip.timeMap.localAt(mosaicTime)).coerceIn(start,(start+clip.duration-.001).coerceAtLeast(start))
        "애니메이션" -> when (animationPreviewPart) {
            "시작" -> (start - minOf(2.0,project.clips.getOrNull(project.clips.indexOf(clip)-1)?.duration ?: 0.0)).coerceAtLeast(0.0)
            "종료" -> start+clip.duration-minOf(draft.animationSeconds,clip.duration/2)
            else -> start
        }
        else -> start
    }
    val previewEnd = when(mode) {
        "애니메이션" -> project.duration
        "화면전환" -> minOf(project.duration,start+clip.duration+(draft.transitionAfter?:existingTransition?.after?:.3)+.35)
        else -> minOf(project.duration,start+clip.duration)
    }
    val detailRangeStart=if(mode in listOf("화면전환","애니메이션"))previewStart else start
    val requestedStart=(requestedDetailTime?:if(mode in listOf("화면전환","애니메이션","키프레임","모자이크"))previewStart else cursor).coerceIn(detailRangeStart,previewEnd)
    val latestPreviewStart = rememberUpdatedState(requestedStart)
    val latestPlaying = rememberUpdatedState(playing)
    LaunchedEffect(animationPreviewRevision,mosaicTime){
        if(mode=="애니메이션"||mode=="모자이크")requestedDetailTime=null
    }
    // Only changes to actual render inputs rebuild the graph, not changes to the cursor.
    LaunchedEffect(player, previewProject, animationPreviewRevision, retryPreview) {
        previewPreparing = true
        builtAppearance = null
        player.pause()
        try {
            delay(180)
            player.setComposition(ProjectComposition.build(previewProject, repository, preview = true),
                PreviewSeekPolicy.framePosition(latestPreviewStart.value, project.duration))
            player.prepare()
            builtAppearance = effective
            previewError = null
        } catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (e: Exception) { builtAppearance = null; previewError = editorFailure(context,e,R.string.l10n_preview_prepare); playing = false }
        finally { previewPreparing = false }
    }
    // Rapid keyframe scrubs are conflated; an unchanged draft reuses the graph.
    LaunchedEffect(player, playing, requestedStart, previewEnd, previewPreparing, builtAppearance, effective) {
        if (previewPreparing || builtAppearance != effective) return@LaunchedEffect
        if (!playing) {
            player.pause()
            delay(32)
            val position = PreviewSeekPolicy.framePosition(requestedStart, project.duration)
            if (PreviewSeekPolicy.needsSeek(player.currentPosition,position) || player.playbackState == Player.STATE_ENDED) player.seekTo(position)
            playbackClock = requestedStart
            return@LaunchedEffect
        }
        val rangeStart = detailRangeStart
        val target = PreviewSeekPolicy.playStart(requestedStart,rangeStart,previewEnd)
        val position = PreviewSeekPolicy.framePosition(target,project.duration)
        if (PreviewSeekPolicy.needsSeek(player.currentPosition,position) || player.playbackState == Player.STATE_ENDED) player.seekTo(position)
        player.play()
        while (latestPlaying.value) {
            if (player.playbackState == Player.STATE_ENDED || player.currentPosition >= previewEnd * 1000) {
                playbackClock = previewEnd
                if(mode=="키프레임") keyTime=clip.end.toFloat() else requestedDetailTime=previewEnd
                playing = false; player.pause(); break
            } else {
                if (player.isPlaying) playbackClock=(player.currentPosition/1000.0).coerceIn(rangeStart,previewEnd)
                when(detailWatch.observe(android.os.SystemClock.elapsedRealtime(),player.currentPosition)){
                    PreviewProgressWatch.Action.NONE -> Unit
                    PreviewProgressWatch.Action.RETRY -> {
                        player.pause()
                        if(mode=="키프레임")keyTime=clip.timeMap.sourceAt((playbackClock-start).coerceIn(0.0,clip.duration)).toFloat()
                        else requestedDetailTime=playbackClock
                        retryPreview++;break
                    }
                    PreviewProgressWatch.Action.FAIL -> {
                        player.pause();playing=false;builtAppearance=null
                        previewError=context.getString(R.string.l10n_preview_stalled);break
                    }
                }
            }
            delay(30)
        }
    }
    fun toggleDetailPlayback() {
        detailWatch.reset()
        if (playing) {
            player.pause()
            if(builtAppearance==effective && !previewPreparing){
                val stopped=(player.currentPosition/1000.0).coerceIn(detailRangeStart,previewEnd)
                playbackClock=stopped
                if(mode=="키프레임") keyTime=clip.timeMap.sourceAt((stopped-start).coerceIn(0.0,clip.duration)).toFloat()
                else requestedDetailTime=stopped
            }
            playing=false
        } else {
            if(PreviewSeekPolicy.shouldRestart(requestedStart-detailRangeStart,previewEnd-detailRangeStart,player.playbackState==Player.STATE_ENDED) || builtAppearance != effective && !previewPreparing) retryPreview++
            if(mode!="키프레임")requestedDetailTime=PreviewSeekPolicy.playStart(requestedStart,detailRangeStart,previewEnd)
            playing=true
        }
    }
    val previewContent: @Composable (Modifier) -> Unit = { modifier ->
        Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.fillMaxWidth().weight(1f).heightIn(min = 1.dp)) {
                AndroidView(factory = { PlayerView(it).apply { this.player = player; useController = false } },
                    modifier = Modifier.fillMaxSize(), onRelease = { it.player = null },update={if(it.player!==player)it.player=player})
                val aspects = anchorAspects
                if (mode == "키프레임" && anchorVisible && !playing && aspects != null) {
                    val pose = draft.poseAt(keyTime.toDouble())
                    val markColor = MaterialTheme.colorScheme.primary
                    androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
                        val canvasWidth = minOf(size.width,size.height*aspects.first)
                        val canvasHeight = canvasWidth/aspects.first
                        val sourceWidth = minOf(canvasWidth,canvasHeight*aspects.second)
                        val sourceHeight = sourceWidth/aspects.second
                        val x = size.width/2 + (pose.anchorX-.5f+pose.x/2)*sourceWidth
                        val y = size.height/2 + (pose.anchorY-.5f-pose.y/2)*sourceHeight
                        val radius = 8.dp.toPx()
                        val at = androidx.compose.ui.geometry.Offset(
                            x.coerceIn(radius,maxOf(radius,size.width-radius)),
                            y.coerceIn(radius,maxOf(radius,size.height-radius)))
                        drawCircle(androidx.compose.ui.graphics.Color.Black.copy(alpha=.7f),radius,at)
                        drawCircle(androidx.compose.ui.graphics.Color.White,radius*.8f,at,style=androidx.compose.ui.graphics.drawscope.Stroke(1.5.dp.toPx()))
                        val d = radius*.5f
                        drawLine(markColor,at.copy(x=at.x-d),at.copy(x=at.x+d),2.dp.toPx())
                        drawLine(markColor,at.copy(y=at.y-d),at.copy(y=at.y+d),2.dp.toPx())
                    }
                }
            }
            if(mode=="키프레임") {
                val markColor=MaterialTheme.colorScheme.primary
                val trackColor=MaterialTheme.colorScheme.onSurfaceVariant
                val latestSeek=rememberUpdatedState<(Float)->Unit>({ fraction ->
                    playing=false
                    keyTime=clip.timeMap.sourceAt(clip.duration*fraction.coerceIn(0f,1f)).toFloat()
                })
                androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(30.dp)
                    .pointerInput(clip.id) {
                        detectTapGestures { latestSeek.value(it.x/size.width.coerceAtLeast(1)) }
                    }.pointerInput(clip.id) {
                        detectDragGestures { change,_ -> change.consume();latestSeek.value(change.position.x/size.width.coerceAtLeast(1)) }
                    }) {
                    drawLine(trackColor,androidx.compose.ui.geometry.Offset(0f,size.height/2),androidx.compose.ui.geometry.Offset(size.width,size.height/2),1.dp.toPx())
                    draft.keys.filter{it.sourceTime in clip.start..clip.end}.forEach { key ->
                        val x=(clip.timeMap.localAt(key.sourceTime)/clip.duration.coerceAtLeast(.001)*size.width).toFloat()
                        val y=size.height/2;val r=7.dp.toPx()
                        drawPath(androidx.compose.ui.graphics.Path().apply{moveTo(x,y-r);lineTo(x+r,y);lineTo(x,y+r);lineTo(x-r,y);close()},markColor)
                    }
                    val local = if(playing) (playbackClock-start).coerceIn(0.0,clip.duration) else clip.timeMap.localAt(keyTime.toDouble())
                    val x=(local/clip.duration.coerceAtLeast(.001)*size.width).toFloat()
                    drawLine(androidx.compose.ui.graphics.Color.White,androidx.compose.ui.geometry.Offset(x,0f),androidx.compose.ui.geometry.Offset(x,size.height),2.dp.toPx())
                }
            }
            if(mode=="키프레임"){
                Row(Modifier.fillMaxWidth().height(40.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(String.format(Locale.US,"%.2f",if(playing)playbackClock else start+clip.timeMap.localAt(keyTime.toDouble())),fontSize=11.sp)
                    Spacer(Modifier.weight(1f))
                    IconButton(enabled=!playing,onClick={keyTime=clip.timeMap.sourceAt((clip.timeMap.localAt(keyTime.toDouble())-1.0/30).coerceAtLeast(0.0)).toFloat()}){Icon(Icons.Rounded.SkipPrevious,null)}
                    IconButton(onClick={toggleDetailPlayback()},modifier=Modifier.testTag("frame-detail-key-play").semantics{stateDescription=playbackClock.timeLabel()}){Icon(if(playing)Icons.Rounded.Pause else Icons.Rounded.PlayArrow,stringResource(if(playing)R.string.l10n_stop else R.string.l10n_play),tint=MaterialTheme.colorScheme.primary)}
                    IconButton(enabled=!playing,onClick={keyTime=clip.timeMap.sourceAt((clip.timeMap.localAt(keyTime.toDouble())+1.0/30).coerceAtMost(clip.duration)).toFloat()}){Icon(Icons.Rounded.SkipNext,null)}
                    IconButton(enabled=!playing,onClick={val t=keyTime.toDouble();updateMotion(if(draft.keys.any{kotlin.math.abs(it.sourceTime-t)<=.001})draft.copy(keys=draft.keys.filterNot{kotlin.math.abs(it.sourceTime-t)<=.001})else draft.withKey(t,draft.poseAt(t)))}){FrameKeyframeIcon(draft.keys.any{kotlin.math.abs(it.sourceTime-keyTime)<=.001},stringResource(R.string.tool_order_keyframes),MaterialTheme.colorScheme.primary,Modifier.size(22.dp))}
                }
            }
            if(mode!="키프레임"){
                EditorModeTransport(playbackClock.toFloat(),project.duration,playing,{fraction->
                    detailWatch.reset();playing=false;val target=(fraction*project.duration).coerceIn(detailRangeStart,previewEnd)
                    player.pause();requestedDetailTime=target;playbackClock=target
                },{toggleDetailPlayback()})
            }
            previewError?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 11.sp) }
        }
    }
    val filterSample by produceState<android.graphics.Bitmap?>(null,clip.id,mode){
        if(mode=="필터")value=withContext(Dispatchers.IO){loadModeSample(repository.mediaFile(project,clip),clip,cursor-start)}
    }
    val controlsContent: @Composable (Modifier) -> Unit = { modifier ->
        Column(modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if(mode!="키프레임") Row(Modifier.horizontalScroll(rememberScrollState())) { TextButton(onClick = {
                toggleDetailPlayback()
            }) { Text(stringResource(if(playing) R.string.l10n_stop else R.string.l10n_play)) }
                TextButton(enabled=trackingJob==null&&pendingTracking==null,onClick = { draft = when (mode) {
                    "크기" -> draft.copy(fillCanvas=false)
                    "회전" -> draft.copy(pose=draft.pose.copy(rotation=0f),mirror=false)
                    "자르기" -> draft.copy(crop=ClipCrop())
                    "크로마키" -> draft.copy(chroma=null)
                    "배경 제거" -> draft.copy(personCutout=null)
                    "불투명도" -> draft.copy(pose=draft.pose.copy(opacity=1f),keys=draft.keys.map{it.copy(pose=it.pose.copy(opacity=1f))})
                    "위치" -> draft.copy(pose=draft.pose.copy(x=0f,y=0f))
                    "배율" -> draft.copy(pose=draft.pose.copy(scale=1f,scaleX=1f,scaleY=1f))
                    "필터" -> if(effectPage==1)draft.copy(brightness=0f,contrast=0f,blur=0f)else draft.copy(filter="none",lutFile=null,lutIntensity=1f)
                    "모자이크" -> draft.copy(mosaic = 0f, mosaicRegions = emptyList())
                    "효과" -> draft.copy(videoEffects=emptyList())
                    "음량" -> draft.copy(volume = 1f, fadeIn = 0.0, fadeOut = 0.0)
                    "애니메이션" -> draft.copy(animationIn = "none", animationOut = "none", animationLoop = "none", animationSeconds = .5).also { playing = false }
                    "화면전환" -> draft.copy(transition = "none", transitionSeconds = .5,transitionBefore=null,transitionAfter=null,transitionTarget=nextClip?.id)
                    "마스크" -> draft.copy(mask = "none")
                    "키프레임" -> draft.copy(keys = emptyList(), panZoomStart = null, panZoomEnd = null)
                    else -> draft
                }; aPose = ClipPose(); bPose = ClipPose(); aTime = clip.start.toFloat(); bTime = clip.end.toFloat() }) { Text(stringResource(R.string.android_shared_ui_034)) } }
            when (mode) {
                "크로마키" -> ChromaControls(draft.chroma,repository.mediaFile(project,clip),clip.timeMap.sourceAt((cursor-start).coerceIn(0.0,clip.duration)),clip.isImage){draft=draft.copy(chroma=it)}
                "배경 제거" -> PersonCutoutControls(draft.personCutout){draft=draft.copy(personCutout=it)}
                "자르기" -> {
                    val c=draft.crop.normalized()
                    RangeControl(stringResource(R.string.frame_crop_left),c.left,0f..(c.right-.05f).coerceAtLeast(.001f),percent=true){draft=draft.copy(crop=c.copy(left=it).normalized())}
                    RangeControl(stringResource(R.string.frame_crop_top),c.top,0f..(c.bottom-.05f).coerceAtLeast(.001f),percent=true){draft=draft.copy(crop=c.copy(top=it).normalized())}
                    RangeControl(stringResource(R.string.frame_crop_right),c.right,(c.left+.05f).coerceAtMost(.999f)..1f,percent=true){draft=draft.copy(crop=c.copy(right=it).normalized())}
                    RangeControl(stringResource(R.string.frame_crop_bottom),c.bottom,(c.top+.05f).coerceAtMost(.999f)..1f,percent=true){draft=draft.copy(crop=c.copy(bottom=it).normalized())}
                }
                "불투명도" -> {
                    RangeControl(stringResource(R.string.frame_video_opacity),draft.poseAt(clip.timeMap.sourceAt((cursor-start).coerceIn(0.0,clip.duration))).opacity,0f..1f,percent=true){value->
                        val time=clip.timeMap.sourceAt((cursor-start).coerceIn(0.0,clip.duration))
                        draft=if(draft.channelKeys(ClipMotionChannel.OPACITY).isNotEmpty())draft.withChannel(time,ClipMotionChannel.OPACITY,value)else draft.copy(pose=draft.pose.copy(opacity=value))
                    }
                }
                "회전" -> {
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                        OutlinedButton(onClick={draft=draft.copy(pose=draft.pose.copy(rotation=(draft.pose.rotation-90f)%360f))},modifier=Modifier.weight(1f)){Icon(Icons.Rounded.RotateLeft,null)}
                        OutlinedButton(onClick={draft=draft.copy(pose=draft.pose.copy(rotation=(draft.pose.rotation+90f)%360f))},modifier=Modifier.weight(1f)){Icon(Icons.Rounded.RotateRight,null)}
                        OutlinedButton(onClick={draft=draft.copy(mirror=!draft.mirror)},modifier=Modifier.weight(1f)){Icon(Icons.Rounded.SwapHoriz,null)}
                    }
                    RangeControl(stringResource(R.string.frame_video_rotate),draft.pose.rotation,-360f..360f){draft=draft.copy(pose=draft.pose.copy(rotation=it))}
                }
                "위치" -> {
                    RangeControl("X",draft.pose.x,-1.5f..1.5f,percent=true){draft=draft.copy(pose=draft.pose.copy(x=it))}
                    RangeControl("Y",draft.pose.y,-1.5f..1.5f,percent=true){draft=draft.copy(pose=draft.pose.copy(y=it))}
                }
                "배율" -> {
                    RangeControl(stringResource(R.string.frame_video_scale),draft.pose.scale,.25f..5f,percent=true){draft=draft.copy(pose=draft.pose.copy(scale=it))}
                    RangeControl("X",draft.pose.scaleX,.25f..4f,percent=true){draft=draft.copy(pose=draft.pose.copy(scaleX=it))}
                    RangeControl("Y",draft.pose.scaleY,.25f..4f,percent=true){draft=draft.copy(pose=draft.pose.copy(scaleY=it))}
                }
                "크기" -> {
                    ChoiceRow(listOf("fit" to stringResource(R.string.parity_fit),"fill" to stringResource(R.string.parity_fill)),if(draft.fillCanvas)"fill" else "fit") {
                        draft=draft.copy(fillCanvas=it=="fill")
                    }
                }
                "효과" -> {
                    AndroidEffectStackEditor(clip,draft.videoEffects){draft=draft.copy(videoEffects=it)}
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        Text(stringResource(R.string.parity_apply_all),Modifier.weight(1f))
                        Switch(checked=allEffects,onCheckedChange={allEffects=it})
                    }
                }
                "필터" -> {
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                        listOf(R.string.parity_ui_filter,R.string.tool_order_adjust,R.string.l10n_my_filters).forEachIndexed{index,label->
                            FilterChip(selected=effectPage==index,onClick={effectPage=index},label={Text(stringResource(label),fontSize=11.sp)},modifier=Modifier.weight(1f))
                        }
                    }
                    when(effectPage){
                        0 -> AndroidFilterGrid(draft.filter,source=filterSample){draft=draft.copy(filter=it,lutFile=null)}
                        1 -> {
                            RangeControl(stringResource(R.string.l10n_brightness),draft.brightness,-1f..1f,resetValue=0f){draft=draft.copy(brightness=it)}
                            RangeControl(stringResource(R.string.l10n_contrast),draft.contrast,-1f..1f,resetValue=0f){draft=draft.copy(contrast=it)}
                            RangeControl(stringResource(R.string.l10n_blur),draft.blur,0f..15f,resetValue=0f){draft=draft.copy(blur=it)}
                        }
                        2 -> {
                            TextButton(enabled=!lutBusy,onClick={lutPicker.launch(arrayOf("*/*"))}){Text(stringResource(R.string.frame_lut_import))}
                            if(lutBusy)LinearProgressIndicator(Modifier.fillMaxWidth())
                            lutError?.let{Text(it,color=MaterialTheme.colorScheme.error)}
                            if(draft.lutFile!=null){
                                RangeControl(stringResource(R.string.frame_lut_intensity),draft.lutIntensity,0f..1f,percent=true){draft=draft.copy(lutIntensity=it)}
                                TextButton(onClick={draft=draft.copy(lutFile=null)}){Text(stringResource(R.string.parity_remove))}
                            }
                        }
                    }
                }
                "모자이크" -> {

                    Text(stringResource(R.string.parity_completion_mosaic_full), style = MaterialTheme.typography.titleSmall)
                    RangeControl(stringResource(R.string.parity_ui_mosaic), draft.mosaic, 0f..1f, percent = true) { draft = draft.copy(mosaic = it) }
                    HorizontalDivider()
                    Text(stringResource(R.string.parity_completion_regions),style=MaterialTheme.typography.titleSmall)
                    Text(stringResource(R.string.advanced_tracking_notice),style=MaterialTheme.typography.bodySmall)
                    val working=trackingJob!=null
                    if(working) {
                        LinearProgressIndicator(progress={trackingProgress},modifier=Modifier.fillMaxWidth())
                        TextButton(onClick={trackingJob?.cancel()}){Text(stringResource(R.string.parity_close))}
                    }
                    trackingError?.let { Text(it,color=MaterialTheme.colorScheme.error) }
                    TextButton(enabled=!clip.isImage&&!working&&pendingTracking==null&&draft.mosaicRegions.size<8,onClick={
                        val time=mosaicTime;playing=false;trackingError=null;trackingFaces=emptyList();trackingProgress=0f
                        trackingJob=trackingScope.launch {
                            try{trackingFaces=withContext(Dispatchers.IO){SubjectTracker.faces(repository.mediaFile(project,clip),time)}
                                if(trackingFaces.isEmpty())trackingError=context.getString(R.string.advanced_tracking_no_face)
                            }catch(e:CancellationException){throw e}catch(e:Exception){trackingError=editorFailure(context,e,R.string.advanced_tracking_failed)}
                            finally{trackingJob=null}
                        }
                    }){Text(stringResource(R.string.advanced_detect_faces))}
                    if(trackingFaces.isNotEmpty()) {
                        Row(Modifier.horizontalScroll(rememberScrollState())) {
                            trackingFaces.forEachIndexed { i,face ->
                                TextButton(enabled=!working&&pendingTracking==null&&draft.mosaicRegions.size<8,onClick={
                                    val region=MosaicRegion(start=clip.start,end=clip.end,box=face)
                                    regionId=region.id;draft=draft.copy(mosaicRegions=draft.mosaicRegions+region);trackingFaces=emptyList();playing=false
                                }){Text(stringResource(R.string.advanced_face_number,i+1))}
                            }
                        }
                    }
                    Row(Modifier.horizontalScroll(rememberScrollState()),verticalAlignment=Alignment.CenterVertically) {
                        draft.mosaicRegions.forEachIndexed { i, region ->
                            FilterChip(selected=(regionId?:draft.mosaicRegions.lastOrNull()?.id)==region.id,enabled=!working&&pendingTracking==null,onClick={regionId=region.id},label={Text((i+1).toString())})
                        }
                        TextButton(enabled=draft.mosaicRegions.size<8&&!working&&pendingTracking==null,onClick={
                            val region=MosaicRegion(start=clip.start,end=clip.end)
                            regionId=region.id; draft=draft.copy(mosaicRegions=draft.mosaicRegions+region);playing=false
                        }) { Text(stringResource(R.string.parity_add)) }
                    }
                    val region=draft.mosaicRegions.firstOrNull { it.id==regionId }?:draft.mosaicRegions.lastOrNull()
                    if(region!=null) {
                        fun update(value:MosaicRegion) { if(!working&&pendingTracking==null){draft=draft.copy(mosaicRegions=draft.mosaicRegions.map { if(it.id==value.id)value else it });playing=false} }
                        TextButton(enabled=!clip.isImage&&!working&&pendingTracking==null&&clip.end-clip.start<=120.0,onClick={
                            val seedTime=mosaicTime;val seed=region.evaluator().boxAt(seedTime)
                            trackingError=null;trackingFaces=emptyList();trackingProgress=0f;playing=false
                            trackingJob=trackingScope.launch{
                                try {
                                    val result=withContext(Dispatchers.IO){SubjectTracker.track(repository.mediaFile(project,clip),clip.start,clip.end,seedTime,seed){ value ->
                                        withContext(Dispatchers.Main){trackingProgress=value}
                                    }}
                                    if(result.keys.size<2)trackingError=context.getString(R.string.advanced_tracking_failed)
                                    else{pendingTracking=region.id to result;mosaicTime=result.keys.first().time}
                                }catch(e:CancellationException){throw e}catch(e:Exception){trackingError=editorFailure(context,e,R.string.advanced_tracking_failed)}
                                finally{trackingJob=null}
                            }
                        }){Text(stringResource(R.string.advanced_track_subject))}
                        pendingTracking?.takeIf{it.first==region.id}?.second?.let{result->
                            Text(stringResource(R.string.advanced_tracking_range,result.keys.first().time,result.keys.last().time,result.keys.size),style=MaterialTheme.typography.bodySmall)
                            if(!result.complete)Text(stringResource(R.string.advanced_tracking_incomplete),color=MaterialTheme.colorScheme.error)
                            Row(Modifier.horizontalScroll(rememberScrollState())){
                                TextButton(onClick={mosaicTime=result.keys.first().time}){Text("⏮")}
                                TextButton(onClick={mosaicTime=result.keys[result.keys.size/2].time}){Text("▶")}
                                TextButton(onClick={mosaicTime=result.keys.last().time}){Text("⏭")}
                                TextButton(onClick={draft=draft.copy(mosaicRegions=draft.mosaicRegions.map{if(it.id==region.id)result.applyTo(it)else it});pendingTracking=null;playing=false}){Text(stringResource(R.string.advanced_approve_tracking))}
                                TextButton(onClick={pendingTracking=null;playing=false}){Text(stringResource(R.string.parity_close))}
                            }
                        }
                        val box=(pendingTracking?.takeIf{it.first==region.id}?.second?.applyTo(region)?:region).evaluator().boxAt(mosaicTime)
                        fun changeBox(value:MosaicBox) { update(if(region.keys.isEmpty())region.copy(box=value.normalized())else region.withKey(mosaicTime,value)) }
                        RangeControl(stringResource(R.string.parity_completion_frame),mosaicTime.toFloat(),clip.start.toFloat()..maxOf(clip.start.toFloat()+.0001f,clip.end.toFloat())) {
                            mosaicTime=it.toDouble().coerceIn(clip.start,clip.end);playing=false
                        }
                        ChoiceRow(listOf("ellipse" to stringResource(R.string.parity_completion_ellipse),"rectangle" to stringResource(R.string.parity_completion_rectangle)),if(region.ellipse)"ellipse" else "rectangle") { update(region.copy(ellipse=it=="ellipse")) }
                        RangeControl("X",box.x,0f..1f,percent=true) { changeBox(box.copy(x=it)) }
                        RangeControl("Y",box.y,0f..1f,percent=true) { changeBox(box.copy(y=it)) }
                        RangeControl(stringResource(R.string.parity_completion_width),box.width,.05f..1f,percent=true) { changeBox(box.copy(width=it)) }
                        RangeControl(stringResource(R.string.parity_completion_height),box.height,.05f..1f,percent=true) { changeBox(box.copy(height=it)) }
                        RangeControl(stringResource(R.string.parity_intensity, (region.strength*100).toInt()),region.strength,.05f..1f,percent=true) { update(region.copy(strength=it)) }
                        Row(Modifier.horizontalScroll(rememberScrollState())) {
                            TextButton(enabled=region.keys.size<4096,onClick={update(region.withKey(mosaicTime,box))}) { Text(stringResource(R.string.android_shared_ui_038)) }
                            TextButton(enabled=region.keys.any { kotlin.math.abs(it.time-mosaicTime)<.001 },onClick={update(region.copy(box=box,keys=region.keys.filterNot { kotlin.math.abs(it.time-mosaicTime)<.001 }))}) { Text(stringResource(R.string.android_shared_ui_037)) }
                            TextButton(enabled=!working&&pendingTracking==null,onClick={draft=draft.copy(mosaicRegions=draft.mosaicRegions.filterNot { it.id==region.id });regionId=null;playing=false}) { Text(stringResource(R.string.parity_remove)) }
                        }
                        Row(Modifier.horizontalScroll(rememberScrollState())) { region.keys.forEach { key -> TextButton(onClick={mosaicTime=key.time.coerceIn(clip.start,clip.end);playing=false}) { Text("◆ %.2f".format(key.time)) } } }
                    }
                }
                "음량" -> {
                    Text(stringResource(R.string.l10n_original_audio_hint), fontSize = 11.sp)
                    RangeControl(stringResource(R.string.l10n_volume), draft.volume, 0f..2f, percent = true) { draft = draft.copy(volume = it) }
                }
                "애니메이션" -> {
                    Text(stringResource(R.string.l10n_count_start,ClipAnimationCatalog.starts.size-1)); ChoiceRow(ClipAnimationCatalog.starts, draft.animationIn) {
                        draft = draft.copy(animationIn = it); animationPreviewPart = "시작"; playing = it != "none"; animationPreviewRevision++
                    }
                    Text(stringResource(R.string.l10n_count_end,ClipAnimationCatalog.ends.size-1)); ChoiceRow(ClipAnimationCatalog.ends, if (draft.animationOut == "zoom") "shrinkOut" else draft.animationOut) {
                        draft = draft.copy(animationOut = it); animationPreviewPart = "종료"; playing = it != "none"; animationPreviewRevision++
                    }
                    Text(stringResource(R.string.l10n_count_loop,ClipAnimationCatalog.loops.size-1)); ChoiceRow(ClipAnimationCatalog.loops, draft.animationLoop) {
                        draft = draft.copy(animationLoop = it); animationPreviewPart = "반복"; playing = it != "none"; animationPreviewRevision++
                    }
                    RangeControl(stringResource(R.string.l10n_duration), draft.animationSeconds.toFloat(), .1f..3f) {
                        draft = draft.copy(animationSeconds = it.toDouble())
                    }
                }
                "화면전환" -> {
                    if(nextClip==null)Text(stringResource(R.string.l10n_no_transition))
                    else{
                        Row(verticalAlignment=Alignment.CenterVertically){
                            Text(stringResource(R.string.transition16_all_cuts),Modifier.weight(1f))
                            Switch(allTransitions,{allTransitions=it})
                        }
                        if(draft.transition!="none"){
                            val before=(draft.transitionBefore?:existingTransition?.before?:.3).coerceIn(0.0,transitionCap)
                            val after=(draft.transitionAfter?:existingTransition?.after?:.3).coerceIn(0.0,transitionCap)
                            RangeControl(stringResource(R.string.transition16_before),before.toFloat(),0f..transitionCap.toFloat().coerceAtLeast(.001f),resetValue=minOf(.3,transitionCap).toFloat()){v->
                                draft=draft.copy(transition=AndroidTransitionCatalog.normalized(draft.transition),transitionTarget=nextClip.id,transitionBefore=v.toDouble(),transitionAfter=after,transitionSeconds=v+after)
                                requestedDetailTime=null
                            }
                            RangeControl(stringResource(R.string.transition16_after),after.toFloat(),0f..transitionCap.toFloat().coerceAtLeast(.001f),resetValue=minOf(.3,transitionCap).toFloat()){v->
                                draft=draft.copy(transition=AndroidTransitionCatalog.normalized(draft.transition),transitionTarget=nextClip.id,transitionBefore=before,transitionAfter=v.toDouble(),transitionSeconds=before+v)
                                requestedDetailTime=null
                            }
                        }
                        TransitionCatalogPanel(AndroidTransitionCatalog.normalized(draft.transition),::chooseTransition)
                    }
                }
                "마스크" -> ChoiceRow(listOf("none" to stringResource(R.string.l10n_none),"circle" to stringResource(R.string.l10n_circle),"rectangle" to stringResource(R.string.l10n_rectangle)), draft.mask) { draft = draft.copy(mask = it) }
                "Pan & Zoom" -> {
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf(R.string.parity_ui_zoom_in to (ClipPose() to ClipPose(scale=1.8f)),
                            R.string.parity_ui_zoom_out to (ClipPose(scale=1.8f) to ClipPose()),
                            R.string.parity_ui_pan_left to (ClipPose(x=.5f,scale=1.5f) to ClipPose(x=-.5f,scale=1.5f)),
                            R.string.parity_ui_pan_right to (ClipPose(x=-.5f,scale=1.5f) to ClipPose(x=.5f,scale=1.5f))).forEach { (label,poses) ->
                            FilterChip(selected=aPose==poses.first && bPose==poses.second,onClick={ aPose=poses.first; bPose=poses.second },label={Text(stringResource(label))})
                        }
                    }
                    TextButton(onClick={ val previous=aPose; aPose=bPose; bPose=previous }) { Text("A ↔ B") }
                    Text(stringResource(R.string.l10n_pan_hint))
                    RangeControl(stringResource(R.string.l10n_start_a), aTime, clip.start.toFloat()..maxOf(clip.start.toFloat()+.001f,bTime-.01f)) { aTime = it }
                    PoseControls(aPose, aspects = anchorAspects) { aPose = it }
                    RangeControl(stringResource(R.string.l10n_end_b), bTime, minOf(clip.end.toFloat()-.001f,aTime+.01f)..clip.end.toFloat()) { bTime = it }
                    PoseControls(bPose, aspects = anchorAspects) { bPose = it }
                }
                "키프레임" -> {
                    val keys=draft.keys.filter{it.sourceTime in clip.start..clip.end}
                    val previous=keys.lastOrNull{it.sourceTime<keyTime-.001}
                    val next=keys.firstOrNull{it.sourceTime>keyTime+.001}
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        IconButton(enabled=previous!=null&&!playing,onClick={previous?.let{keyTime=it.sourceTime.toFloat()}}){Icon(Icons.Rounded.SkipPrevious,stringResource(R.string.frame_key_previous))}
                        IconButton(enabled=next!=null&&!playing,onClick={next?.let{keyTime=it.sourceTime.toFloat()}}){Icon(Icons.Rounded.SkipNext,stringResource(R.string.frame_key_next))}
                        Spacer(Modifier.weight(1f))
                        IconButton(enabled=motionUndo.isNotEmpty()&&!playing,onClick={motionRedo.add(draft);draft=motionUndo.removeAt(motionUndo.lastIndex)}){Icon(Icons.Rounded.Undo,null)}
                        IconButton(enabled=motionRedo.isNotEmpty()&&!playing,onClick={motionUndo.add(draft);draft=motionRedo.removeAt(motionRedo.lastIndex)}){Icon(Icons.Rounded.Redo,null)}
                    }
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                        listOf(R.string.tool_order_adjust,R.string.tool_order_keyframes,R.string.android_shared_ui_001).forEachIndexed{i,label->
                            FilterChip(selected=keyframeTab==i,onClick={keyframeTab=i},label={Text(stringResource(label),maxLines=1)},modifier=Modifier.weight(1f))
                        }
                    }
                    val channels=ClipMotionChannel.entries
                    fun has(channel:ClipMotionChannel)=draft.channelKeys(channel).any{kotlin.math.abs(it.sourceTime-keyTime)<=.001}
                    fun toggle(channel:ClipMotionChannel){
                        motionChannel=channel
                        updateMotion(if(has(channel))draft.removeChannel(keyTime.toDouble(),channel)
                            else draft.withChannel(keyTime.toDouble(),channel,channel.get(draft.poseAt(keyTime.toDouble()))))
                    }
                    if(keyframeTab==0){
                        Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.frame_auto_key),Modifier.weight(1f));Switch(autoKey,{autoKey=it},enabled=!playing)}
                        Row{
                            TextButton(enabled=!playing,onClick={copiedPose=draft.poseAt(keyTime.toDouble())}){Text(stringResource(R.string.frame_copy_pose))}
                            TextButton(enabled=!playing&&copiedPose!=null,onClick={copiedPose?.let{updateMotion(draft.withKey(keyTime.toDouble(),it))}}){Text(stringResource(R.string.android_shared_ui_047))}
                        }
                        channels.forEach{channel->
                            if(channel==ClipMotionChannel.SCALE_X)HorizontalDivider()
                            if(channel==ClipMotionChannel.ANCHOR_X)Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.android_shared_ui_021),Modifier.weight(1f));Switch(anchorVisible,{anchorVisible=it})}
                            val pose=draft.poseAt(keyTime.toDouble())
                            val factors=anchorAspects?.let{ClipPositionCoordinates.fittedFactors(it.first,it.second)}?: (1f to 1f)
                            val raw=channel.get(pose)
                            val value=when(channel){ClipMotionChannel.X->ClipPositionCoordinates.displayX(raw,factors.first);ClipMotionChannel.Y->ClipPositionCoordinates.displayY(raw,factors.second);else->raw}
                            val range=when(channel){ClipMotionChannel.X,ClipMotionChannel.Y->-1.5f..1.5f;ClipMotionChannel.ROTATION->-360f..360f;ClipMotionChannel.ANCHOR_X,ClipMotionChannel.ANCHOR_Y,ClipMotionChannel.OPACITY->0f..1f;else->.25f..4f}
                            val mult=if(channel==ClipMotionChannel.ROTATION)1f else 100f
                            val enabled=!playing&&(autoKey||has(channel))
                            Row(verticalAlignment=Alignment.CenterVertically){
                                IconButton(enabled=!playing,onClick={toggle(channel)},modifier=Modifier.size(32.dp)){FrameKeyframeIcon(has(channel),null,if(has(channel))MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,Modifier.size(22.dp))}
                                Text(stringResource(motionLabel(channel)),Modifier.weight(1f),fontSize=14.sp)
                                Text(String.format(Locale.US,"%.0f%s",value*mult,if(mult==1f)"°"else"%"),fontSize=13.sp)
                            }
                            Slider(value=value.coerceIn(range),onValueChange={v->
                                val stored=when(channel){ClipMotionChannel.X->ClipPositionCoordinates.storedX(v,factors.first);ClipMotionChannel.Y->ClipPositionCoordinates.storedY(v,factors.second);else->v}
                                motionChannel=channel;updateMotion(draft.withChannel(keyTime.toDouble(),channel,stored))
                            },valueRange=range,enabled=enabled,modifier=Modifier.fillMaxWidth().height(36.dp))
                            if(channel==ClipMotionChannel.Y)TextButton(enabled=!playing&&(autoKey||(has(ClipMotionChannel.X)&&has(ClipMotionChannel.Y))),onClick={updateMotion(draft.withChannel(keyTime.toDouble(),ClipMotionChannel.X,0f).withChannel(keyTime.toDouble(),ClipMotionChannel.Y,0f))}){Text(stringResource(R.string.android_shared_ui_048))}
                        }
                    }else if(keyframeTab==1){
                        TextButton(enabled=!playing,onClick={updateMotion(draft.copy(keys=emptyList(),panZoomStart=null,panZoomEnd=null))}){Text(stringResource(R.string.parity_key_clear))}
                        Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.frame_changed_only),Modifier.weight(1f));Switch(changedOnly,{changedOnly=it})}
                        Text(stringResource(R.string.frame_property_keys),fontSize=13.sp)
                        channels.filter{!changedOnly||draft.channelKeys(it).isNotEmpty()}.forEach{channel->
                            val lane=draft.channelKeys(channel).filter{it.sourceTime in clip.start..clip.end}
                            Row(verticalAlignment=Alignment.CenterVertically){
                                IconButton(enabled=!playing,onClick={toggle(channel)},modifier=Modifier.size(30.dp)){FrameKeyframeIcon(has(channel),null,if(has(channel))MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,Modifier.size(22.dp))}
                                Text(stringResource(motionLabel(channel)),Modifier.width(72.dp).clickable{motionChannel=channel},fontSize=10.sp,color=if(channel==motionChannel)MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface)
                                val accent=MaterialTheme.colorScheme.primary;val muted=MaterialTheme.colorScheme.onSurfaceVariant
                                val latestPick=rememberUpdatedState<(Float)->Unit>({fraction->
                                    motionChannel=channel
                                    val target=clip.timeMap.sourceAt(clip.duration*fraction.coerceIn(0f,1f))
                                    keyTime=(lane.minByOrNull{kotlin.math.abs(clip.timeMap.localAt(it.sourceTime)-clip.timeMap.localAt(target))}?.sourceTime?:target).toFloat()
                                })
                                androidx.compose.foundation.Canvas(Modifier.weight(1f).height(44.dp).background(MaterialTheme.colorScheme.surfaceVariant,androidx.compose.foundation.shape.RoundedCornerShape(5.dp)).pointerInput(channel,clip.id){detectTapGestures{latestPick.value(it.x/size.width.coerceAtLeast(1))}}){
                                    drawLine(muted,androidx.compose.ui.geometry.Offset(0f,size.height/2),androidx.compose.ui.geometry.Offset(size.width,size.height/2))
                                    val cursor=(clip.timeMap.localAt(keyTime.toDouble())/clip.duration.coerceAtLeast(.001)*size.width).toFloat()
                                    drawLine(accent,androidx.compose.ui.geometry.Offset(cursor,0f),androidx.compose.ui.geometry.Offset(cursor,size.height),1.dp.toPx())
                                    lane.forEach{k->
                                        val x=(clip.timeMap.localAt(k.sourceTime)/clip.duration.coerceAtLeast(.001)*size.width).toFloat();val y=size.height/2;val r=7.dp.toPx()
                                        drawPath(androidx.compose.ui.graphics.Path().apply{moveTo(x,y-r);lineTo(x+r,y);lineTo(x,y+r);lineTo(x-r,y);close()},if(kotlin.math.abs(k.sourceTime-keyTime)<=.001)accent else muted)
                                    }
                                }
                            }
                        }
                    }else if(!playing){
                        Row(Modifier.horizontalScroll(rememberScrollState())){channels.forEach{channel->FilterChip(selected=motionChannel==channel,onClick={motionChannel=channel},label={Text(stringResource(motionLabel(channel)))})}}
                        KeyframeCurveControls(draft.channelCurve(keyTime.toDouble(),motionChannel),keyTime){easing->updateMotion(draft.withChannelCurve(keyTime.toDouble(),motionChannel,easing))}
                    }
                }
            }
        }
    }
    val detailTitle=stringResource(when(mode) {
        "크기" -> R.string.android_shared_ui_036
        "회전" -> R.string.frame_video_rotate
        "자르기" -> R.string.frame_video_crop
        "크로마키" -> R.string.frame_chroma_key
        "배경 제거" -> R.string.frame_person_cutout
        "불투명도" -> R.string.frame_video_opacity
        "위치" -> R.string.frame_video_position
        "배율" -> R.string.frame_video_scale
        "효과" -> R.string.tool_order_effects
        "필터" -> R.string.parity_ui_filter
        "모자이크" -> R.string.parity_ui_mosaic
        "음량" -> R.string.tool_order_volume
        "애니메이션" -> R.string.tool_order_animation
        "화면전환" -> R.string.tool_order_transition
        "마스크" -> R.string.tool_order_mask
        "Pan & Zoom" -> R.string.tool_order_pan_zoom
        "키프레임" -> R.string.tool_order_keyframes
        else -> R.string.tool_order_edit
    })
    val panel:@Composable (Modifier)->Unit={modifier->
        Column(modifier.background(MaterialTheme.colorScheme.surface)){
            Row(Modifier.fillMaxWidth().height(48.dp).padding(horizontal=6.dp),verticalAlignment=Alignment.CenterVertically){
                IconButton(onClick=dismiss,modifier=Modifier.size(44.dp)){Icon(Icons.Rounded.Close,stringResource(R.string.android_shared_ui_035))}
                Column(Modifier.weight(1f),horizontalAlignment=Alignment.CenterHorizontally){
                    Text(detailTitle,fontSize=15.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    if(mode=="키프레임")Text(stringResource(R.string.frame_auto_key)+" "+(if(autoKey)"ON"else"OFF"),fontSize=10.sp)
                }
                IconButton(enabled=!lutBusy&&trackingJob==null&&pendingTracking==null&&(mode!="Pan & Zoom"||bTime>aTime),onClick={save(effective,mode=="효과"&&allEffects||mode=="화면전환"&&allTransitions)},modifier=Modifier.size(44.dp)){
                    Icon(Icons.Rounded.Check,stringResource(R.string.android_shared_ui_049),tint=MaterialTheme.colorScheme.primary)
                }
            }
            HorizontalDivider()
            controlsContent(Modifier.weight(1f).fillMaxWidth().padding(horizontal=8.dp,vertical=4.dp))
        }
    }
    val body:@Composable ()->Unit={FrameEditorSplit("visual-"+mode,previewContent,panel)}
    if(LocalInlineEditorMode.current!=null){
        androidx.activity.compose.BackHandler(onBack=dismiss)
        body()
    }else androidx.compose.ui.window.Dialog(onDismissRequest=dismiss,properties=androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth=false)){
        Surface(Modifier.fillMaxSize().safeDrawingPadding()){body()}
    }
}

@Composable
private fun PoseControls(pose: ClipPose, keyframe: Boolean = false, aspects: Pair<Float,Float>? = null,
                         anchorVisible: Boolean = false, onAnchorToggle: () -> Unit = {}, onAnchorChange: () -> Unit = {},
                         change: (ClipPose) -> Unit) {
    if (aspects != null) {
        val (fx,fy) = ClipPositionCoordinates.fittedFactors(aspects.first,aspects.second)
        RangeControl("X", ClipPositionCoordinates.displayX(pose.x,fx), -1.5f..1.5f, percent = true, resetValue = 0f) {
            change(pose.copy(x = ClipPositionCoordinates.storedX(it,fx)))
        }
        RangeControl("Y", ClipPositionCoordinates.displayY(pose.y,fy), -1.5f..1.5f, percent = true, resetValue = 0f) {
            change(pose.copy(y = ClipPositionCoordinates.storedY(it,fy)))
        }
    } else {
        Text(stringResource(R.string.l10n_position_loading), fontSize = 11.sp)
        RangeControl("X", pose.x/2, -1.5f..1.5f, percent = true, resetValue = 0f) { change(pose.copy(x = it*2)) }
        RangeControl("Y", -pose.y/2, -1.5f..1.5f, percent = true, resetValue = 0f) { change(pose.copy(y = -it*2)) }
    }
    if (keyframe) {
        TextButton(onClick = { change(pose.copy(x=0f,y=0f)) }) { Text(stringResource(R.string.android_shared_ui_048)) }
        Spacer(Modifier.height(10.dp))
    }
    RangeControl(stringResource(R.string.l10n_size), pose.scale, .25f..5f) { change(pose.copy(scale = it)) }
    RangeControl(stringResource(R.string.l10n_rotation), pose.rotation, -180f..180f) { change(pose.copy(rotation = it)) }
    if (keyframe) {
        Row(verticalAlignment=Alignment.CenterVertically) {
            Text(stringResource(R.string.android_shared_ui_021),modifier=Modifier.weight(1f))
            Switch(checked=anchorVisible,onCheckedChange={ onAnchorToggle() })
        }
        RangeControl(stringResource(R.string.l10n_anchor_x), pose.anchorX, 0f..1f, percent = true, resetValue=.5f) { onAnchorChange(); change(pose.copy(anchorX = it)) }
        RangeControl(stringResource(R.string.l10n_anchor_y), pose.anchorY, 0f..1f, percent = true, resetValue=.5f) { onAnchorChange(); change(pose.copy(anchorY = it)) }
    }
}

@Composable
private fun KeyframeCurveControls(easing: String?, keyTime: Float, apply: (String)->Unit) {
    Text(stringResource(R.string.android_shared_ui_001))
    if (easing == null) {
        Text(stringResource(R.string.android_shared_ui_005), fontSize = 11.sp)
        return
    }
    val color = MaterialTheme.colorScheme.primary
    val secondary=MaterialTheme.colorScheme.onSurfaceVariant
    ClipMotionCurves.choices.chunked(3).forEach{row->
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
            row.forEach{(id,label)->
                Column(Modifier.weight(1f).background(MaterialTheme.colorScheme.surfaceVariant,androidx.compose.foundation.shape.RoundedCornerShape(8.dp)).clickable{apply(id)}.padding(8.dp),horizontalAlignment=Alignment.CenterHorizontally){
                    androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(35.dp)){
                        val path=androidx.compose.ui.graphics.Path()
                        for(i in 0..24){val x=i/24f*size.width;val y=(1-ClipMotionCurves.progress(id,i/24.0)).toFloat()*size.height;if(i==0)path.moveTo(x,y)else path.lineTo(x,y)}
                        drawPath(path,if(id==easing)color else secondary,style=androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
                    }
                    Text(editorPresetLabel(label),fontSize=11.sp,color=if(id==easing)color else secondary)
                }
            }
            repeat(3-row.size){Spacer(Modifier.weight(1f))}
        }
    }
    androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(100.dp)) {
        val points = (0..100).map { ClipMotionCurves.progress(easing,it/100.0) }
        val lo = minOf(-1.0,points.minOrNull() ?: 0.0)
        val hi = maxOf(2.0,points.maxOrNull() ?: 1.0)
        fun point(x: Double,y: Double) = androidx.compose.ui.geometry.Offset((size.width*x).toFloat(),(size.height*(hi-y)/(hi-lo)).toFloat())
        val dashed = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(),3.dp.toPx()))
        ClipMotionCurves.cubicControls(easing)?.let { p ->
            drawLine(color.copy(alpha=.55f),point(0.0,0.0),point(p[0],p[1]),1.dp.toPx(),pathEffect=dashed)
            drawLine(color.copy(alpha=.55f),point(1.0,1.0),point(p[2],p[3]),1.dp.toPx(),pathEffect=dashed)
        }
        val path = androidx.compose.ui.graphics.Path().apply {
            points.forEachIndexed { index,y ->
                val px = size.width*index/100
                val py = (size.height*(hi-y)/(hi-lo)).toFloat()
                if (index == 0) moveTo(px,py) else lineTo(px,py)
            }
        }
        drawPath(path,color=color,style=androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
        drawLine(androidx.compose.ui.graphics.Color.Gray,point(0.0,0.0),point(1.0,1.0),1.dp.toPx(),pathEffect=dashed)
    }
    var edit by remember(keyTime,easing) { mutableStateOf(false) }
    var handles by remember(keyTime,easing) { mutableStateOf(ClipMotionCurves.cubicControls(easing) ?: listOf(1.0/3,1.0/3,2.0/3,2.0/3)) }
    if (edit) {
        val draftCurve = "bezier:" + handles.joinToString(",")
        androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(84.dp)) {
            val samples = (0..100).map { ClipMotionCurves.progress(draftCurve,it/100.0) }
            fun point(x: Double,y: Double) = androidx.compose.ui.geometry.Offset((size.width*x).toFloat(),(size.height*(2-y)/3).toFloat())
            val dashed = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(),3.dp.toPx()))
            drawLine(color.copy(alpha=.55f),point(0.0,0.0),point(1.0,1.0),1.dp.toPx(),pathEffect=dashed)
            drawLine(color.copy(alpha=.55f),point(0.0,0.0),point(handles[0],handles[1]),1.dp.toPx(),pathEffect=dashed)
            drawLine(color.copy(alpha=.55f),point(1.0,1.0),point(handles[2],handles[3]),1.dp.toPx(),pathEffect=dashed)
            val path = androidx.compose.ui.graphics.Path().apply {
                samples.forEachIndexed { i,v ->
                    val x = size.width*i/100; val y = (size.height*(2-v)/3).toFloat()
                    if (i==0) moveTo(x,y) else lineTo(x,y)
                }
            }
            drawPath(path,color,style=androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
        }
        handles.forEachIndexed { i,value ->
            RangeControl(listOf("X1","Y1","X2","Y2")[i],value.toFloat(),if (i%2==0) 0f..1f else -1f..2f) {
                handles = handles.toMutableList().apply { this[i] = it.toDouble() }
            }
        }
        Row {
            TextButton(onClick = { edit = false }) { Text(stringResource(R.string.android_shared_ui_035)) }
            TextButton(onClick = { edit = false; apply(draftCurve) }) { Text(stringResource(R.string.android_shared_ui_010)) }
        }
    } else {
        // 선택한 cubic 프리셋의 핸들을 편집 진입 전에도 표시합니다.
        ClipMotionCurves.cubicControls(easing)?.let { p ->
            Text(stringResource(R.string.l10n_bezier), fontSize = 11.sp)
            Text(String.format(Locale.US, "X1 %.2f · Y1 %.2f · X2 %.2f · Y2 %.2f", p[0],p[1],p[2],p[3]), fontSize = 11.sp)
        }
        TextButton(onClick = { edit = true }) { Text(stringResource(R.string.android_shared_ui_014)) }
        if (ClipMotionCurves.cubicControls(easing) == null) Text(stringResource(R.string.l10n_bezier_hint),fontSize=11.sp)
    }
}

@Composable
private fun ExportSettings(project: EditProject, repository: ProjectRepository, dismiss: () -> Unit, export: (ExportOptions) -> Unit) {
    var options by remember(project.id) { mutableStateOf(project.exportOptions) }
    // Review is 720p and uses the original-media composition, including overlays.
    // It is not an encoded output sample or a promise of identical codec/FPS quality.
    androidx.compose.ui.window.Dialog(onDismissRequest = dismiss,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 16.dp, vertical = 8.dp)) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = dismiss, modifier = Modifier.size(44.dp)) {
                        Icon(Icons.Rounded.Close, stringResource(R.string.android_shared_ui_035))
                    }
                    Text(stringResource(R.string.editor_export), modifier = Modifier.weight(1f),
                        textAlign = TextAlign.Center, fontSize = 17.sp)
                    Spacer(Modifier.size(44.dp))
                }
                HorizontalDivider()
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    ExportCompositionReview(project.copy(exportOptions=project.exportOptions.copy(colorMode="sdr")), repository)
                    ExportOptionRow(stringResource(R.string.l10n_resolution), listOf("720" to "720p", "1080" to "1080p", "2160" to "4K"), options.height.toString()) {
                        options = options.copy(height = it.toInt(), bitrateMbps = if (it == "2160") 45 else if (it == "720") 8 else 12)
                    }
                    ExportOptionRow(stringResource(R.string.l10n_fps_cap), listOf("0" to stringResource(R.string.l10n_original), "24" to "24", "30" to "30", "60" to "60"), options.fpsLimit.toString()) {
                        options = options.copy(fpsLimit = it.toInt())
                    }
                    ExportOptionRow(stringResource(R.string.parity_codec), listOf("h264" to "H.264", "hevc" to "H.265 / HEVC"), options.codec) {
                        options = options.copy(codec = it,colorMode=if(it=="hevc")options.colorMode else "sdr")
                    }
                    ExportOptionRow(stringResource(R.string.frame_export_color),listOf("sdr" to "SDR","hlg" to "HDR HLG","pq" to "HDR PQ"),options.colorMode){mode->
                        options=options.copy(colorMode=mode,codec=if(mode!="sdr")"hevc" else options.codec)
                    }
                    if(options.colorMode!="sdr")Text(stringResource(R.string.frame_hdr_source_notice),fontSize=11.sp)
                    HorizontalDivider()
                    Text(stringResource(R.string.parity_quality), fontSize = 16.sp)
                    listOf(Triple("small", R.string.parity_small, Icons.Rounded.Compress),
                        Triple("balanced", R.string.parity_balanced, Icons.Rounded.Tune),
                        Triple("high", R.string.parity_high, Icons.Rounded.HighQuality)).forEach { (tier, label, icon) ->
                        val target = options.qualityPreset(tier)
                        val selected = options == target
                        OutlinedCard(onClick = { options = target }, modifier = Modifier.fillMaxWidth(),
                            border = androidx.compose.foundation.BorderStroke(1.dp,
                                if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)) {
                            Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(icon, null, tint = MaterialTheme.colorScheme.primary)
                                Text(stringResource(label), Modifier.weight(1f), fontSize = 14.sp)
                                if (selected) Icon(Icons.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary)
                            }
                        }
                    }
                    RangeControl("Mbps", options.bitrateMbps.toFloat(), 4f..80f) { options = options.copy(bitrateMbps = it.toInt()) }
                    Text(stringResource(R.string.l10n_encoder_hint), fontSize = 11.sp)
                }
                HorizontalDivider()
                Button(onClick = { export(options) }, modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp).heightIn(min = 48.dp),
                    shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp)) {
                    Text(stringResource(R.string.android_shared_ui_002))
                }
            }
        }
    }
}

@OptIn(UnstableApi::class)
@Composable
private fun ExportCompositionReview(project: EditProject, repository: ProjectRepository) {
    var opened by remember(project.id) { mutableStateOf(false) }
    OutlinedCard(modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.editor_preview), Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                IconButton(onClick = { opened = !opened }) {
                    Icon(if (opened) Icons.Rounded.Close else Icons.Rounded.PlayArrow,
                        stringResource(if (opened) R.string.parity_close else R.string.parity_preview))
                }
            }
            if (opened) {
                val context = LocalContext.current
                val multipleInputs=remember(project.clips,project.videoLayers){needsMultiplePreviewInputs(project)}
                val player=remember(project.id,multipleInputs){createPreviewPlayer(context,multipleInputs)}
                var failed by remember(player) { mutableStateOf(false) }
                var ready by remember(player) { mutableStateOf(false) }
                var playing by remember(player) { mutableStateOf(false) }
                DisposableEffect(player) {
                    val listener = object : Player.Listener {
                        override fun onPlayerError(error: PlaybackException) { failed = true; playing = false }
                        override fun onPlaybackStateChanged(state: Int) { ready = state == Player.STATE_READY }
                        override fun onIsPlayingChanged(isPlaying: Boolean) { playing = isPlaying }
                    }
                    player.addListener(listener)
                    onDispose { player.removeListener(listener); player.release() }
                }
                LaunchedEffect(player, project) {
                    try {
                        val review = project.copy(exportOptions = project.exportOptions.copy(height = 720, fpsLimit = 0))
                        player.setComposition(ProjectComposition.build(review, repository, preview = false), 0L)
                        player.prepare()
                    } catch (e: CancellationException) { throw e }
                    catch (_: Exception) { failed = true }
                }
                if (failed) Text(stringResource(R.string.parity_ui_preview_error), color = MaterialTheme.colorScheme.error)
                else {
                    AndroidView(factory = { PlayerView(it).apply { this.player = player; useController = false } },
                        modifier = Modifier.fillMaxWidth().height(180.dp),onRelease={it.player=null},update={if(it.player!==player)it.player=player})
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        IconButton(enabled = ready || player.playbackState == Player.STATE_ENDED, onClick = {
                            if (player.playWhenReady && player.playbackState!=Player.STATE_ENDED) player.pause()
                            else { if (player.playbackState == Player.STATE_ENDED) player.seekTo(0L); player.play() }
                        }) { Icon(if (playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, stringResource(if (playing) R.string.parity_stop else R.string.parity_preview)) }
                        if (!ready && player.playbackState != Player.STATE_ENDED) CircularProgressIndicator(Modifier.size(20.dp))
                    }
                }
                Text(stringResource(R.string.parity_ui_preview_review), style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable
private fun ExportOptionRow(label: String, choices: List<Pair<String, String>>, value: String, choose: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, Modifier.weight(1f), fontSize = 13.sp)
        Box {
            TextButton(onClick = { expanded = true }) {
                Text(choices.firstOrNull { it.first == value }?.second ?: value, fontSize = 13.sp)
                Icon(Icons.Rounded.ArrowDropDown, null)
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                choices.forEach { (id, title) ->
                    DropdownMenuItem(text = { Text(title) }, onClick = { expanded = false; choose(id) },
                        trailingIcon = if (id == value) { { Icon(Icons.Rounded.Check, null) } } else null)
                }
            }
        }
    }
}

@Composable
private fun AudioWaveform(file: File, from: Double, to: Double) {
    var envelope by remember(file, from, to) { mutableStateOf<List<AnalysisBin>>(emptyList()) }
    var unavailable by remember(file, from, to) { mutableStateOf(false) }
    LaunchedEffect(file, from, to) {
        try { envelope = withContext(Dispatchers.IO) { SmartEditor.envelope(file, from, to, maxOf(.05, (to-from)/160)) }; unavailable = envelope.isEmpty() }
        catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (_: Exception) { unavailable = true }
    }
    if (unavailable) Text(stringResource(R.string.l10n_waveform_error), fontSize = 11.sp)
    else if (envelope.isEmpty()) Text(stringResource(R.string.l10n_waveform_busy), fontSize = 11.sp)
    else androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(36.dp)) {
        val dx = size.width / envelope.size
        val max = envelope.maxOf { it.rms }.coerceAtLeast(.001)
        envelope.forEachIndexed { i, bin ->
            val h = (bin.rms / max * size.height / 2).toFloat().coerceAtLeast(.5f)
            drawLine(androidx.compose.ui.graphics.Color(0xFFBAA8FF), androidx.compose.ui.geometry.Offset(i*dx, size.height/2-h),
                androidx.compose.ui.geometry.Offset(i*dx, size.height/2+h), strokeWidth = dx.coerceAtLeast(1f))
        }
    }
}

@Composable
private fun SmartEditorDialog(project: EditProject, clip: EditClip, repository: ProjectRepository, dismiss: () -> Unit, save: (EditProject) -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var job by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    var result by remember { mutableStateOf<List<EditSpan>>(emptyList()) }
    var error by remember { mutableStateOf<String?>(null) }
    var mode by remember { mutableStateOf(SmartMode.SILENCE) }
    val busy = job?.isActive == true
    DisposableEffect(Unit) { onDispose { job?.cancel() } }
    AndroidEditorWorkspace(onDismissRequest = { job?.cancel(); dismiss() }, title = { Text(stringResource(R.string.tool_order_smart)) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            SmartMode.entries.forEach { item -> Row(verticalAlignment = Alignment.CenterVertically) {
                RadioButton(selected = mode == item, enabled = !busy, onClick = { mode = item; result = emptyList(); error = null }); Text(editorPresetLabel(item.title))
            } }
            Text(stringResource(R.string.l10n_smart_hint), fontSize = 11.sp)
            if (busy) CircularProgressIndicator()
            error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            if (result.isNotEmpty()) {
                Text(stringResource(R.string.l10n_segments,result.size,result.sumOf { clip.timeMap.localAt(it.end)-clip.timeMap.localAt(it.start) }))
                result.take(12).forEach { Text(stringResource(R.string.l10n_seconds_range,it.start,it.end), fontSize = 11.sp) }
            }
            TextButton(enabled = !busy, onClick = {
                val selectedMode = mode; result = emptyList(); error = null
                job = scope.launch {
                    try {
                        val (spans, reason) = withContext(Dispatchers.IO) {
                            val file = repository.mediaFile(project, clip)
                            val bins = if (selectedMode == SmartMode.BEAT) {
                                val mixed = AnalysisAudioMix.render(context, repository, project)
                                try {
                                    val offset = MainClipIndex(project.clips).start(clip.id) ?: 0.0
                                    SmartEditor.envelope(mixed, offset, offset + clip.duration).map { bin ->
                                        bin.copy(start = clip.timeMap.sourceAt(bin.start-offset), end = clip.timeMap.sourceAt(bin.end-offset))
                                    }
                                } finally { mixed.delete() }
                            } else SmartEditor.envelope(file, clip.start, clip.end)
                            val analysis = if (selectedMode == SmartMode.HIGHLIGHT) SmartEditor.activity(file, clip.start, clip.end, bins) else bins
                            val candidates = SmartEditor.propose(analysis, selectedMode, clip.start, clip.end)
                            candidates to SmartEditor.noChangeReason(analysis, selectedMode, candidates, clip.start, clip.end)
                        }
                        error = reason?.let{editorPresetLabel(context,it)}
                        result = if (reason == null) spans else emptyList()
                    } catch (e: kotlinx.coroutines.CancellationException) { throw e }
                    catch (e: Exception) {
                        error = when (selectedMode) {
                            SmartMode.BEAT -> context.getString(R.string.l10n_smart_mix_error)
                            SmartMode.HIGHLIGHT -> context.getString(R.string.l10n_smart_visual_error)
                            else -> context.getString(R.string.l10n_smart_audio_error)
                        }
                    }
                    finally { job = null }
                }
            }) { Text(stringResource(R.string.l10n_analyze)) }
        }
    }, confirmButton = { TextButton(enabled = !busy && result.isNotEmpty(), onClick = { runCatching { SmartEditor.apply(project, clip, result) }.onSuccess(save).onFailure { error = context.getString(R.string.l10n_analysis_apply_failed) } }) { Text(stringResource(R.string.android_shared_ui_032)) } },
        dismissButton = { TextButton(onClick = { job?.cancel(); dismiss() }) { Text(stringResource(R.string.android_shared_ui_035)) } })
}

@Composable
private fun ProxyDialog(project: EditProject, clip: EditClip, repository: ProjectRepository, dismiss: () -> Unit, save: (EditProject) -> Unit) {
    val context = LocalContext.current
    val renderer = remember { MediaRenderer(context, repository) }
    val target = remember(project.id, clip.fileName) { repository.proxyFile(project, clip) }
    val temporary = remember(target) { File(target.parentFile, target.name + ".tmp.mp4") }
    var busy by remember { mutableStateOf(false) }
    var progress by remember { mutableStateOf(ExportProgress()) }
    var error by remember { mutableStateOf<String?>(null) }
    DisposableEffect(Unit) { onDispose { renderer.cancel(); temporary.delete() } }
    val enabled = clip.fileName in project.proxySources && target.isFile
    AndroidEditorWorkspace(onDismissRequest = { renderer.cancel(); dismiss() }, title = { Text(stringResource(R.string.android_shared_ui_045)) }, text = {
        Column {
            Text(stringResource(R.string.l10n_proxy_hint))
            if (busy) {
                if (progress.fraction != null) LinearProgressIndicator(progress = { progress.fraction ?: 0f })
                else LinearProgressIndicator()
                Text(stringResource(R.string.l10n_proxy_progress,progress.elapsedSeconds.toLong()))
            } else Text(stringResource(if(enabled) R.string.l10n_proxy_active else if(target.isFile) R.string.l10n_proxy_exists else R.string.l10n_proxy_none))
            error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }, confirmButton = {
        TextButton(enabled = !busy, onClick = {
            if (enabled) { save(project.copy(proxySources = project.proxySources - clip.fileName)); return@TextButton }
            if (target.isFile) { save(project.copy(proxySources = project.proxySources + clip.fileName)); return@TextButton }
            busy = true
            val full = clip.copy(start = 0.0, end = clip.sourceDuration, speed = 1.0, appearance = ClipAppearance())
            val model = project.copy(clips = listOf(full), overlays = emptyList(), audio = emptyList(), videoLayers = emptyList(),
                exportOptions = ExportOptions(540, 0, 3), proxySources = emptySet(), canvasRatio = "source")
            runCatching {
                renderer.export(model, temporary, { progress = it }) { result ->
                    busy = false
                    result.onSuccess { file ->
                        val retriever = android.media.MediaMetadataRetriever()
                        val ms = runCatching { retriever.setDataSource(file.absolutePath); retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L }.getOrDefault(0L)
                        retriever.release()
                        if (ms + 50 < clip.sourceDuration * 1000 || !file.renameTo(target)) {
                            file.delete(); error = context.getString(R.string.l10n_proxy_invalid)
                        } else {
                            repository.cleanProxyCache(target); save(project.copy(proxySources = project.proxySources + clip.fileName))
                        }
                    }.onFailure { error = editorFailure(context,it,R.string.l10n_proxy_failed) }
                }
            }.onFailure { busy = false; error = editorFailure(context,it,R.string.l10n_proxy_failed) }
        }) { Text(stringResource(if(enabled) R.string.l10n_proxy_off else if(target.isFile) R.string.l10n_use else R.string.l10n_generate)) }
    }, dismissButton = { TextButton(onClick = { renderer.cancel(); dismiss() }) { Text(stringResource(if(busy) R.string.l10n_cancel else R.string.l10n_close)) } })
}

private fun motionLabel(channel:ClipMotionChannel):Int=when(channel){
    ClipMotionChannel.X->R.string.frame_motion_x
    ClipMotionChannel.Y->R.string.frame_motion_y
    ClipMotionChannel.SCALE->R.string.frame_motion_scale
    ClipMotionChannel.ROTATION->R.string.frame_motion_rotation
    ClipMotionChannel.ANCHOR_X->R.string.frame_motion_anchor_x
    ClipMotionChannel.ANCHOR_Y->R.string.frame_motion_anchor_y
    ClipMotionChannel.SCALE_X->R.string.frame_motion_scale_x
    ClipMotionChannel.SCALE_Y->R.string.frame_motion_scale_y
    ClipMotionChannel.OPACITY->R.string.frame_video_opacity
}
