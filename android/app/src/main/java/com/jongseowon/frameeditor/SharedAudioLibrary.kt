package com.jongseowon.frameeditor

import android.content.Context
import android.media.MediaPlayer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.os.Bundle
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.*
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.UUID

private data class SharedSound(val id:String,val path:String,val title:String,val category:String,val keywords:List<String>)
private fun loadSharedSounds(context:Context,kind:String):List<SharedSound> {
    val locale=context.resources.configuration.locales[0]
    val lang=if(locale.language=="zh")"zh-Hans" else locale.language
    val doc=context.assets.open("$kind/catalog.json").bufferedReader().use { JSONObject(it.readText()) }
    require(doc.getInt("schema_version")==1)
    val expected=if(kind=="music")"frame_original_bgm_v1" else "frame_recorded_sfx_v1"
    require(doc.getString("pack_id")==expected)
    val available=context.assets.list("$kind/full_m4a").orEmpty().toSet()
    val tracks=doc.getJSONArray("tracks")
    return (0 until tracks.length()).mapNotNull { index ->
        val item=tracks.getJSONObject(index)
        val id=item.getString("id")
        val file=item.getString("file")
        val name=file.substringAfterLast('/')
        if(!id.startsWith(expected+"_")||file!="full_m4a/$name"||!name.endsWith(".m4a")||name !in available||
            (kind=="effects"&&item.optJSONObject("source")?.optString("license")!="CC0-1.0")) null
        else {
            fun localized(key:String):String { val values=item.getJSONObject(key);return values.optString(lang,values.optString("en")) }
            val keywords=item.optJSONArray("keywords")
            SharedSound(id,"$kind/$file",localized("title"),localized("category"),
                if(keywords==null)emptyList() else (0 until keywords.length()).map { keywords.optString(it) })
        }
    }.distinctBy { it.id }
}

@Composable
internal fun SharedAudioLibraryDialog(project:EditProject,repository:ProjectRepository,cursor:Double,
                                     dismiss:()->Unit,onAdded:(AudioLayer)->Unit) {
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val prefs=remember { context.getSharedPreferences("frame_audio_library",Context.MODE_PRIVATE) }
    var favorites by remember { mutableStateOf(prefs.getStringSet("favorites",emptySet()).orEmpty().toSet()) }
    var kind by remember { mutableStateOf("music") }
    var onlyFavorites by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var sounds by remember { mutableStateOf<List<SharedSound>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var failure by remember { mutableStateOf(false) }
    var playing by remember { mutableStateOf<String?>(null) }
    val player=remember { MediaPlayer() }
    fun stop(){runCatching { player.reset() };playing=null}
    DisposableEffect(player){onDispose{player.release()}}
    LaunchedEffect(kind){
        stop();loading=true;failure=false
        try{sounds=withContext(Dispatchers.IO){loadSharedSounds(context,kind)}}catch(e:CancellationException){throw e}
        catch(_:Exception){failure=true;sounds=emptyList()}finally{loading=false}
    }
    val visible=remember(sounds,query,onlyFavorites,favorites){sounds.filter {
        (!onlyFavorites||it.id in favorites)&&query.trim().split(Regex("\\s+")).all { token ->
            token.isBlank()||(listOf(it.title,it.category,it.id)+it.keywords).any { text->text.contains(token,true) }
        }
    }}
    AlertDialog(onDismissRequest={if(!busy)dismiss()},title={Text(stringResource(R.string.parity_audio_library))},
        text={
            Column(verticalArrangement=Arrangement.spacedBy(6.dp)){
                Row {
                    FilterChip(selected=kind=="music",onClick={kind="music"},label={Text(stringResource(R.string.parity_music))})
                    Spacer(Modifier.width(6.dp))
                    FilterChip(selected=kind=="effects",onClick={kind="effects"},label={Text(stringResource(R.string.parity_sounds))})
                }
                FilterChip(selected=onlyFavorites,onClick={onlyFavorites=!onlyFavorites},label={Text(stringResource(R.string.parity_favorites))})
                OutlinedTextField(value=query,onValueChange={query=it},singleLine=true,label={Text(stringResource(R.string.parity_audio_search))})
                if(loading||busy)LinearProgressIndicator(Modifier.fillMaxWidth())
                if(failure)Text(stringResource(R.string.parity_audio_error),color=MaterialTheme.colorScheme.error)
                LazyColumn(Modifier.heightIn(max=320.dp)){
                    items(visible,key={it.id}){ sound ->
                        Column(Modifier.fillMaxWidth().padding(vertical=5.dp)){
                            Text(sound.title,style=MaterialTheme.typography.titleSmall)
                            Text(sound.category,style=MaterialTheme.typography.bodySmall)
                            Row(verticalAlignment=Alignment.CenterVertically){
                                TextButton(enabled=!busy,onClick={
                                    if(playing==sound.id)stop() else {
                                        stop()
                                        try{
                                            context.assets.openFd(sound.path).use { fd->player.setDataSource(fd.fileDescriptor,fd.startOffset,fd.length) }
                                            player.setOnPreparedListener { if(playing==sound.id)it.start() }
                                            player.setOnCompletionListener { playing=null }
                                            player.setOnErrorListener { _,_,_->playing=null;failure=true;true }
                                            playing=sound.id;player.prepareAsync()
                                        }catch(_:Exception){stop();failure=true}
                                    }
                                }){Text(stringResource(if(playing==sound.id)R.string.parity_stop else R.string.parity_preview))}
                                TextButton(onClick={
                                    favorites=if(sound.id in favorites)favorites-sound.id else favorites+sound.id
                                    prefs.edit().putStringSet("favorites",favorites).apply()
                                }){Text(if(sound.id in favorites)"★" else "☆")}
                                Spacer(Modifier.weight(1f))
                                TextButton(enabled=!busy,onClick={
                                    stop();busy=true;failure=false
                                    scope.launch {
                                        val file=repository.assetFile(project,"audio_${UUID.randomUUID()}.m4a")
                                        var committed=false
                                        try{
                                            val layer=withContext(Dispatchers.IO){
                                                context.assets.open(sound.path).use { input->file.outputStream().use { output->input.copyTo(output) } }
                                                repository.audioAsset(project,file,cursor.coerceIn(0.0,(project.duration-.01).coerceAtLeast(0.0))).copy(name=sound.title)
                                            }
                                            onAdded(layer);committed=true
                                        }catch(e:CancellationException){throw e}catch(_:Exception){failure=true}
                                        finally{if(!committed)file.delete();busy=false}
                                    }
                                }){Text(stringResource(R.string.parity_add))}
                            }
                            HorizontalDivider()
                        }
                    }
                }
            }
        },confirmButton={TextButton(enabled=!busy,onClick=dismiss){Text(stringResource(R.string.parity_close))}})
}

/** Offline voice only; never silently substitute a network voice. */
private suspend fun generateVoice(context:Context,text:String,language:String,file:File) {
    val ready=CompletableDeferred<Int>()
    val engine=TextToSpeech(context.applicationContext){ready.complete(it)}
    try{
        withTimeout(20_000){check(ready.await()==TextToSpeech.SUCCESS)}
        val locale=Locale.forLanguageTag(language)
        val voice=engine.voices.orEmpty().filter { !it.isNetworkConnectionRequired&&it.locale.language==locale.language }
            .sortedWith(compareByDescending<android.speech.tts.Voice>{it.locale.country==locale.country}.thenByDescending{it.quality}).firstOrNull()
            ?: error("Offline voice unavailable")
        check(engine.setVoice(voice)==TextToSpeech.SUCCESS)
        val done=CompletableDeferred<Boolean>();val id=UUID.randomUUID().toString()
        engine.setOnUtteranceProgressListener(object:UtteranceProgressListener(){
            override fun onStart(utteranceId:String?)=Unit
            override fun onDone(utteranceId:String?){if(utteranceId==id)done.complete(true)}
            @Deprecated("Deprecated in Java") override fun onError(utteranceId:String?){if(utteranceId==id)done.complete(false)}
            override fun onError(utteranceId:String?,errorCode:Int){if(utteranceId==id)done.complete(false)}
        })
        check(engine.synthesizeToFile(text,Bundle(),file,id)==TextToSpeech.SUCCESS)
        check(withTimeout(120_000){done.await()}&&file.length()>0)
    }finally{engine.stop();engine.shutdown()}
}

@Composable
internal fun VoiceGenerationDialog(project:EditProject,repository:ProjectRepository,cursor:Double,
                                   dismiss:()->Unit,onAdded:(AudioLayer)->Unit) {
    val context=LocalContext.current;val scope=rememberCoroutineScope()
    val languages=listOf("ko","ja","en","zh-CN","es","fr","de")
    var language by remember { mutableStateOf(languages.firstOrNull { Locale.forLanguageTag(it).language==context.resources.configuration.locales[0].language }?:"en") }
    var text by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf(false) }
    var job by remember { mutableStateOf<Job?>(null) }
    AlertDialog(onDismissRequest={if(!busy)dismiss()},title={Text(stringResource(R.string.parity_voice_generate))},
        text={Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
            var expanded by remember{mutableStateOf(false)}
            Box{TextButton(onClick={expanded=true},enabled=!busy){Text(Locale.forLanguageTag(language).getDisplayName(Locale.forLanguageTag(language)))}
                DropdownMenu(expanded=expanded,onDismissRequest={expanded=false}){
                    languages.forEach{tag->DropdownMenuItem(text={Text(Locale.forLanguageTag(tag).getDisplayName(Locale.forLanguageTag(tag)))},onClick={language=tag;expanded=false})}
                }}
            OutlinedTextField(value=text,onValueChange={text=it.take(2000)},enabled=!busy,label={Text(stringResource(R.string.parity_voice_text))},minLines=3,maxLines=6)
            Text(stringResource(R.string.parity_voice_offline),style=MaterialTheme.typography.bodySmall)
            if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
            if(failure)Text(stringResource(R.string.parity_voice_error),color=MaterialTheme.colorScheme.error)
        }},confirmButton={TextButton(enabled=!busy&&text.isNotBlank(),onClick={
            busy=true;failure=false
            job=scope.launch{
                val file=repository.assetFile(project,"voice_${UUID.randomUUID()}.wav")
                var committed=false
                try{
                    generateVoice(context,text,language,file)
                    val layer=withContext(Dispatchers.IO){repository.audioAsset(project,file,cursor.coerceIn(0.0,(project.duration-.01).coerceAtLeast(0.0))).copy(name=text.take(50))}
                    onAdded(layer);committed=true
                }catch(e:TimeoutCancellationException){failure=true}catch(e:CancellationException){throw e}catch(_:Exception){failure=true}
                finally{if(!committed)file.delete();busy=false;job=null}
            }
        }){Text(stringResource(R.string.parity_add))}},dismissButton={TextButton(onClick={if(busy)job?.cancel() else dismiss()}){Text(stringResource(R.string.parity_close))}})
}
