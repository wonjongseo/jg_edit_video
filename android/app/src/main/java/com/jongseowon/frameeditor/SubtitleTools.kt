package com.jongseowon.frameeditor

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.SubtitleEngine
import kotlinx.coroutines.*
import kotlinx.coroutines.tasks.await
import java.util.Locale
import java.util.UUID

@Composable
internal fun SubtitleDialog(project: EditProject, selected: EditClip?, repository: ProjectRepository, dismiss: () -> Unit, save: (EditProject) -> Unit, srtAction:String?=null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var model by remember { mutableStateOf(SubtitleEngine.modelDirectory(context)) }
    var job by remember { mutableStateOf<Job?>(null) }
    var progress by remember { mutableFloatStateOf(0f) }
    var status by remember { mutableStateOf<String?>(null) }
    var result by remember { mutableStateOf<List<TextOverlay>>(emptyList()) }
    var selectedOnly by remember { mutableStateOf(false) }
    var mix by remember { mutableStateOf(false) }
    val busy = job != null
    var srtStatus by remember { mutableStateOf<Boolean?>(null) }
    val srtPicker=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/x-subrip")) { uri ->
        if(uri!=null)scope.launch {
            srtStatus=try{
                withContext(Dispatchers.IO){
                    val body=SubtitleSrt.encode(project.overlays,project.duration)
                    require(body.isNotBlank())
                    context.contentResolver.openOutputStream(uri,"wt")?.bufferedWriter(Charsets.UTF_8)?.use { it.write(body) }
                        ?: error("Cannot open SRT destination")
                };true
            }catch(e:CancellationException){throw e}catch(_:Exception){false}
        }
    }
    val srtImport=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if(uri!=null&&!busy) {
            result=emptyList();status=null
            job=scope.launch {
                try {
                    result=withContext(Dispatchers.IO) {
                        val text=context.contentResolver.openInputStream(uri)?.bufferedReader(Charsets.UTF_8)?.use { reader ->
                            val buffer=CharArray(8192);val content=StringBuilder()
                            while(true) { val n=reader.read(buffer);if(n<0)break;require(content.length+n<=4_000_000);content.append(buffer,0,n) }
                            content.toString()
                        } ?: error("Cannot open SRT")
                        SubtitleSrt.decode(text,project.duration).also { require(it.isNotEmpty()) }
                    }
                    status=context.getString(R.string.parity_srt_import_count,result.size)
                } catch(e:CancellationException){throw e}
                catch(_:Exception){status=context.getString(R.string.parity_srt_import_error)}
                finally{job=null}
            }
        }
    }
    DisposableEffect(Unit) { onDispose { job?.cancel() } }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null && !busy) {
            job = scope.launch {
                status = "모델 설치 중…"
                try { withContext(Dispatchers.IO) { SubtitleEngine.installModel(context, uri) }; model = SubtitleEngine.modelDirectory(context); status = "모델 설치 완료" }
                catch (e: CancellationException) { throw e }
                catch (e: Exception) { status = e.message ?: "모델 설치 실패" }
                finally { job = null }
            }
        }
    }
    LaunchedEffect(srtAction) {
        when(srtAction){
            "import" -> srtImport.launch(arrayOf("*/*"))
            "export" -> srtPicker.launch("FRAME.srt")
        }
    }
    AndroidEditorWorkspace(onDismissRequest = { job?.cancel(); dismiss() }, title = { Text(stringResource(when(srtAction) {
        "import" -> R.string.parity_srt_import
        "export" -> R.string.parity_srt_export
        else -> R.string.android_shared_ui_030
    })) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if(srtAction==null) Text("영상의 원본 음성 또는 전체 오디오 믹스를 기기 내에서 인식합니다. 최초 한 번 음성 언어에 맞는 무료 Vosk 모바일 모델 ZIP을 설치해 주세요.", fontSize = 12.sp)
            if(srtAction!="export") TextButton(enabled=!busy,onClick={srtImport.launch(arrayOf("*/*"))}) { Text(stringResource(R.string.parity_srt_import)) }
            if(srtAction!="import") TextButton(enabled=!busy&&project.overlays.any { !it.sticker && it.text.isNotBlank() },onClick={srtPicker.launch("FRAME.srt")}) {
                Text(stringResource(R.string.parity_srt_export))
            }
            srtStatus?.let { Text(stringResource(if(it)R.string.parity_srt_saved else R.string.parity_srt_error)) }
            if(srtAction==null) {
            TextButton(enabled = !busy, onClick = {
                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://alphacephei.com/vosk/models"))) }
            }) { Text("무료 모델 목록 열기") }
            TextButton(enabled = !busy, onClick = { picker.launch(arrayOf("application/zip", "application/octet-stream")) }) { Text(if (model == null) "모델 ZIP 가져오기" else "언어 모델 변경") }
            Row { Checkbox(checked = selectedOnly, onCheckedChange = { selectedOnly = it; result = emptyList() }, enabled = !busy && selected != null); Text("선택 영상만") }
            Row { Checkbox(checked = mix, onCheckedChange = { mix = it; result = emptyList() }, enabled = !busy); Text("전체 오디오 믹스 사용") }
            TextButton(enabled = !busy && model != null, onClick = {
                val installed = model ?: return@TextButton
                result = emptyList(); progress = 0f; status = null
                val clips = if (selectedOnly) listOfNotNull(selected) else project.clips
                job = scope.launch {
                    try {
                        result = if (mix) {
                            val mixed = com.jongseowon.frameeditor.media.AnalysisAudioMix.render(context, repository, project)
                            try {
                                val rangeStart = if (selectedOnly) MainClipIndex(project.clips).start(selected?.id.orEmpty()) ?: 0.0 else 0.0
                                val rangeEnd = if (selectedOnly) rangeStart + (selected?.duration ?: 0.0) else project.duration
                                val synthetic = EditClip(fileName = "mix.m4a", start = rangeStart, end = rangeEnd, sourceDuration = project.duration)
                                val model = project.copy(clips = listOf(synthetic))
                                withContext(Dispatchers.IO) { SubtitleEngine.generate(model, listOf(synthetic), repository, installed, { progress = it }, { mixed }).map { it.copy(start = it.start + rangeStart, end = it.end + rangeStart) } }
                            } finally { mixed.delete() }
                        } else withContext(Dispatchers.IO) { SubtitleEngine.generate(project, clips, repository, installed, { progress = it }) }
                        status = if (result.isEmpty()) "인식된 음성이 없습니다." else "${result.size}개 자막 생성"
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { status = e.message ?: "음성 인식 실패" }
                    finally { job = null }
                }
            }) { Text("자동 자막 생성") }
            }
            if (busy) LinearProgressIndicator(progress = { progress })
            status?.let { Text(it) }
            result.take(30).forEach { item ->
                OutlinedTextField(value = item.text, onValueChange = { value -> result = result.map { if (it.id == item.id) it.copy(text = value) else it } },
                    label = { Text("%.2f – %.2f초".format(item.start, item.end)) }, modifier = Modifier.fillMaxWidth())
            }
            if (result.size > 30) Text("외 ${result.size - 30}개 · 추가 후 개별 편집 가능", fontSize = 11.sp)
        }
    }, confirmButton = { if(srtAction=="export") TextButton(onClick=dismiss){Text(stringResource(R.string.parity_close))} else TextButton(enabled = !busy && result.any{it.text.isNotBlank()}, onClick = {
        save(project.copy(overlays = project.overlays + result.filter { it.text.isNotBlank() }))
    }) { Text(stringResource(R.string.parity_apply)) } }, dismissButton = { TextButton(onClick = { job?.cancel(); dismiss() }) { Text(if (busy) "중단" else "취소") } })
}

@Composable
internal fun TranslationDialog(project: EditProject, dismiss: () -> Unit, save: (EditProject) -> Unit) {
    val scope = rememberCoroutineScope()
    var source by remember { mutableStateOf("ko") }
    var target by remember { mutableStateOf("en") }
    val languages = remember { TranslateLanguage.getAllLanguages().sortedBy { Locale.forLanguageTag(it).displayLanguage } }
    var job by remember { mutableStateOf<Job?>(null) }
    var result by remember { mutableStateOf<List<TextOverlay>>(emptyList()) }
    var message by remember { mutableStateOf<String?>(null) }
    val busy = job != null
    DisposableEffect(Unit) { onDispose { job?.cancel() } }
    val canApply = !busy && result.isNotEmpty() && result.all { it.text.isNotBlank() }
    AndroidEditorWorkspace(onDismissRequest = { job?.cancel(); dismiss() }, title = { Text(stringResource(R.string.android_shared_ui_009)) }, text = {
        Column(Modifier.fillMaxSize()) {
        Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("언어 모델의 최초 다운로드 후 번역은 기기 내에서 처리됩니다. 원문 레이어를 그대로 유지합니다.", fontSize = 12.sp)
            LanguageMenu("원본 언어", source, languages, !busy) { source = it; result = emptyList() }
            LanguageMenu("번역 언어", target, languages, !busy) { target = it; result = emptyList() }
            TextButton(enabled = !busy && source != target && project.overlays.any { !it.sticker && it.text.isNotBlank() }, onClick = {
                val items = project.overlays.filter { !it.sticker && it.text.isNotBlank() }
                result = emptyList()
                job = scope.launch {
                    try {
                        val translator = Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(source).setTargetLanguage(target).build())
                        try {
                            message = "언어 모델 준비 중…"
                            withTimeout(180_000) { translator.downloadModelIfNeeded().await() }
                            val translated = mutableListOf<TextOverlay>()
                            for ((i, item) in items.withIndex()) {
                                ensureActive(); message = "번역 ${i+1}/${items.size}"
                                val value = com.jongseowon.frameeditor.model.SubtitleLineLayout.translate(item.text) { line ->
                                    ensureActive()
                                    withTimeout(30_000) { translator.translate(line).await() }
                                }
                                translated.add(item.copy(id = UUID.randomUUID().toString().uppercase(), text = value, fitExplicitLines = true,
                                    y = (item.y + .09f).coerceAtMost(.95f), keyframes = item.keyframes.map { it.copy(pose = it.pose.copy(y = (it.pose.y + .09f).coerceAtMost(.95f))) }))
                            }
                            result = translated; message = "번역 완료"
                        } finally { translator.close() }
                    } catch (e: TimeoutCancellationException) { message = "언어 모델 또는 번역 응답 시간이 초과되었습니다." }
                    catch (e: CancellationException) { throw e }
                    catch (e: Exception) { message = e.message ?: "번역 실패" }
                    finally { job = null }
                }
            }) { Text(stringResource(R.string.android_shared_ui_009)) }
            if (busy) LinearProgressIndicator()
            message?.let { Text(it, fontSize = 12.sp) }
            result.take(30).forEach { item -> OutlinedTextField(item.text, { value -> result = result.map { if (it.id == item.id) it.copy(text = value) else it } }, modifier = Modifier.fillMaxWidth()) }
            if (result.size > 30) Text("외 ${result.size-30}개")
        }
        TranslationApplyFooter(enabled = canApply) {
            if (canApply) save(project.copy(overlays = project.overlays + result))
        }
        }
    }, confirmButton = {},
        dismissButton = { TextButton(onClick = { job?.cancel(); dismiss() }) { Text(stringResource(R.string.android_shared_ui_035)) } })
}

@Composable
internal fun TranslationApplyFooter(enabled: Boolean, apply: () -> Unit) {
    HorizontalDivider()
    Button(onClick = apply, enabled = enabled,
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 48.dp).testTag("subtitleTranslationApply")) {
        Text(stringResource(R.string.android_shared_ui_032))
    }
}

@Composable
private fun LanguageMenu(label: String, value: String, languages: List<String>, enabled: Boolean, select: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        TextButton(enabled = enabled, onClick = { expanded = true }) { Text("$label: ${Locale.forLanguageTag(value).displayLanguage}") }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            languages.forEach { language -> DropdownMenuItem(text = { Text(Locale.forLanguageTag(language).displayLanguage) },
                onClick = { select(language); expanded = false }) }
        }
    }
}
