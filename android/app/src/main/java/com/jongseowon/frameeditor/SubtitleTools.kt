package com.jongseowon.frameeditor

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
                    val body=SubtitleSrt.encode(project.visibleOverlays(),project.duration)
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
                status = context.getString(R.string.l10n_model_installing)
                try { withContext(Dispatchers.IO) { SubtitleEngine.installModel(context, uri) }; model = SubtitleEngine.modelDirectory(context); status = context.getString(R.string.l10n_model_installed) }
                catch (e: CancellationException) { throw e }
                catch (e: Exception) { status = editorFailure(context,e,R.string.l10n_model_failed) }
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
            if(srtAction==null) Text(stringResource(R.string.l10n_subtitle_hint), fontSize = 12.sp)
            if(srtAction!="export") TextButton(enabled=!busy,onClick={srtImport.launch(arrayOf("*/*"))}) { Text(stringResource(R.string.parity_srt_import)) }
            if(srtAction!="import") TextButton(enabled=!busy&&project.overlays.any { !it.sticker && it.text.isNotBlank() },onClick={srtPicker.launch("FRAME.srt")}) {
                Text(stringResource(R.string.parity_srt_export))
            }
            srtStatus?.let { Text(stringResource(if(it)R.string.parity_srt_saved else R.string.parity_srt_error)) }
            if(srtAction==null) {
            TextButton(enabled = !busy, onClick = {
                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://alphacephei.com/vosk/models"))) }
            }) { Text(stringResource(R.string.l10n_models_open)) }
            TextButton(enabled = !busy, onClick = { picker.launch(arrayOf("application/zip", "application/octet-stream")) }) { Text(stringResource(if(model==null) R.string.l10n_model_import else R.string.l10n_model_change)) }
            Row { Checkbox(checked = selectedOnly, onCheckedChange = { selectedOnly = it; result = emptyList() }, enabled = !busy && selected != null); Text(stringResource(R.string.l10n_selected_only)) }
            Row { Checkbox(checked = mix, onCheckedChange = { mix = it; result = emptyList() }, enabled = !busy); Text(stringResource(R.string.l10n_full_mix)) }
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
                        status = if (result.isEmpty()) context.getString(R.string.l10n_no_speech) else context.getString(R.string.l10n_caption_count,result.size)
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { status = editorFailure(context,e,R.string.l10n_recognition_failed) }
                    finally { job = null }
                }
            }) { Text(stringResource(R.string.l10n_captions)) }
            }
            if (busy) LinearProgressIndicator(progress = { progress })
            status?.let { Text(it) }
            result.take(30).forEach { item ->
                OutlinedTextField(value = item.text, onValueChange = { value -> result = result.map { if (it.id == item.id) it.copy(text = value) else it } },
                    label = { Text(stringResource(R.string.l10n_seconds_range,item.start,item.end)) }, modifier = Modifier.fillMaxWidth())
            }
            if (result.size > 30) Text(stringResource(R.string.l10n_more_edit,result.size-30), fontSize = 11.sp)
        }
    }, confirmButton = { if(srtAction=="export") TextButton(onClick=dismiss){Text(stringResource(R.string.parity_close))} else TextButton(enabled = !busy && result.any{it.text.isNotBlank()}, onClick = {
        save(project.copy(overlays = project.overlays + result.filter { it.text.isNotBlank() }))
    }) { Text(stringResource(R.string.parity_apply)) } }, dismissButton = { TextButton(onClick = { job?.cancel(); dismiss() }) { Text(stringResource(if(busy) R.string.l10n_interrupt else R.string.l10n_cancel)) } })
}

@Composable
internal fun TranslationDialog(project: EditProject, dismiss: () -> Unit, save: (EditProject) -> Boolean, initialId:String?=null, group:SubtitleGroup?=null) {
    val context=LocalContext.current
    val scope = rememberCoroutineScope()
    val preferences=remember(context){context.getSharedPreferences("editor_preferences",android.content.Context.MODE_PRIVATE)}
    val languages = remember { TranslateLanguage.getAllLanguages().sortedBy { Locale.forLanguageTag(it).displayLanguage } }
    val sourceLanguages=remember(languages){listOf("auto")+languages}
    var contextTranslation by remember(project.id){mutableStateOf(preferences.getBoolean("translationContext."+project.id,true))}
    var source by remember(project.id) { mutableStateOf(preferences.getString("translationSource."+project.id,preferences.getString("translationSource","auto"))?.takeIf{it in sourceLanguages}?:"auto") }
    var target by remember(project.id,group?.id) { mutableStateOf(group?.members?.mapNotNull{it.subtitleLanguage}?.distinct()?.singleOrNull()?.takeIf{it in languages}?:preferences.getString("translationTarget."+project.id,preferences.getString("translationTarget","en"))?.takeIf{it in languages}?:"en") }
    val eligible=remember(project,group){if(group==null)project.translationCandidates()else project.retranslationSources(group).orEmpty()}
    var selectedIds by remember(project,group,initialId){mutableStateOf(if(initialId!=null&&group==null)eligible.filter{it.id==initialId}.map{it.id}.toSet()else eligible.map{it.id}.toSet())}
    var keepOriginal by remember{mutableStateOf(true)}
    var originals by remember{mutableStateOf<List<TextOverlay>>(emptyList())}
    var choosing by remember{mutableStateOf(false)}
    var job by remember { mutableStateOf<Job?>(null) }
    var result by remember { mutableStateOf<List<TextOverlay>>(emptyList()) }
    var message by remember { mutableStateOf<String?>(null) }
    val busy = job != null
    DisposableEffect(Unit) { onDispose { job?.cancel() } }
    val canApply = !busy && result.isNotEmpty() && result.all { it.text.isNotBlank() } && result.map{it.id}==originals.map{it.id}
    AndroidEditorWorkspace(onDismissRequest = { job?.cancel(); dismiss() }, title = { Text(stringResource(if(group==null)R.string.android_shared_ui_009 else R.string.parity17_retranslate_group)) }, text = {
        Column(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            item {
            Text(stringResource(R.string.l10n_translation_hint), fontSize = 12.sp)
            LanguageMenu(stringResource(R.string.l10n_source_lang), source, sourceLanguages, !busy) { source = it; result = emptyList();preferences.edit().putString("translationSource."+project.id,it).apply() }
            LanguageMenu(stringResource(R.string.l10n_target_lang), target, languages, !busy) { target = it; result = emptyList();preferences.edit().putString("translationTarget."+project.id,it).apply() }
            Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Text(stringResource(R.string.parity17_context_translation),Modifier.weight(1f));Switch(contextTranslation,{contextTranslation=it;result=emptyList();preferences.edit().putBoolean("translationContext."+project.id,it).apply()},enabled=!busy)}
            if(group==null)Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Text(stringResource(R.string.parity17_keep_original),Modifier.weight(1f));Switch(keepOriginal,{keepOriginal=it},enabled=!busy)}
            if(group==null)TextButton(enabled=!busy,onClick={choosing=!choosing}){Text(stringResource(R.string.parity15_translation_selection)+" ("+selectedIds.size+"/"+eligible.size+")")}
            if(choosing&&!busy)Row{
                TextButton(onClick={selectedIds=eligible.map{it.id}.toSet();result=emptyList()}){Text(stringResource(R.string.parity15_select_all))}
                TextButton(onClick={selectedIds=emptySet();result=emptyList()}){Text(stringResource(R.string.parity15_clear_selection))}
            }
            }
            if(choosing&&!busy)items(eligible,key={it.id}){item->
                Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){
                    Checkbox(item.id in selectedIds,{checked->selectedIds=if(checked)selectedIds+item.id else selectedIds-item.id;result=emptyList()})
                    Text(item.text,Modifier.weight(1f),maxLines=3)
                }
            }
            item {
            TextButton(enabled = !busy && source != target && selectedIds.isNotEmpty(), onClick = {
                val items = eligible.filter { it.id in selectedIds }
                originals=items
                choosing=false
                result = emptyList()
                job = scope.launch {
                    try {
                        val values=com.jongseowon.frameeditor.media.SubtitleTranslationEngine.translate(project,items,source,target,contextTranslation,
                            onPreparing={message=context.getString(R.string.l10n_model_preparing)},
                            onProgress={done->message=context.getString(R.string.l10n_translating,done,items.size)})
                        result=items.map{it.copy(text=values.getValue(it.id))}
                        message=context.getString(R.string.l10n_translation_done)
                    } catch (e: TimeoutCancellationException) { message = context.getString(R.string.l10n_translation_timeout) }
                    catch (e: CancellationException) { throw e }
                    catch (e: com.jongseowon.frameeditor.media.UnknownSubtitleLanguage) { message = context.getString(R.string.parity17_unknown_language) }
                    catch (e: Exception) { message = editorFailure(context,e,R.string.l10n_translation_failed) }
                    finally { job = null }
                }
            }) { Text(stringResource(R.string.android_shared_ui_009)) }
            if (busy) LinearProgressIndicator()
            message?.let { Text(it, fontSize = 12.sp) }
            }
            items(result,key={it.id}) { item -> Column { Text(originals.firstOrNull{it.id==item.id}?.text.orEmpty(),fontSize=12.sp);OutlinedTextField(item.text, { value -> result = result.map { if (it.id == item.id) it.copy(text = value) else it } }, modifier = Modifier.fillMaxWidth()) } }
        }
        TranslationApplyFooter(enabled = canApply) {
            if(canApply){val updated=project.applyTranslation(originals,result.map{it.text},target,keepOriginal,group)
                if(updated==null||!save(updated))message=context.getString(R.string.parity17_group_changed)
            }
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
    val autoLabel=stringResource(R.string.parity17_auto_language)
    fun name(code:String)=if(code=="auto")autoLabel else Locale.forLanguageTag(code).displayLanguage
    Box {
        TextButton(enabled = enabled, onClick = { expanded = true }) { Text("$label: "+name(value)) }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            languages.forEach { language -> DropdownMenuItem(text = { Text(name(language)) },
                onClick = { select(language); expanded = false }) }
        }
    }
}
