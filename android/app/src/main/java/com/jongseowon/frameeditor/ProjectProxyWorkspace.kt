package com.jongseowon.frameeditor

import android.media.MediaMetadataRetriever
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.MediaRenderer
import com.jongseowon.frameeditor.model.*
import java.io.File
import kotlinx.coroutines.*
import kotlin.coroutines.resume

@Composable
internal fun ProjectProxyWorkspace(project:EditProject,repository:ProjectRepository,onClose:()->Unit,onSave:(EditProject)->Unit){
    val context=LocalContext.current
    val renderer=remember{MediaRenderer(context,repository)}
    val scope=rememberCoroutineScope()
    val sources=remember(project){(project.clips+project.videoLayers.map{it.clip}+project.multicamGroups.flatMap{g->g.angles.map{it.clip}}).filterNot{it.isImage}.distinctBy{it.fileName}}
    var job by remember{mutableStateOf<Job?>(null)}
    var progress by remember{mutableFloatStateOf(0f)}
    var error by remember{mutableStateOf<String?>(null)}
    var current by remember{mutableIntStateOf(0)}
    var ready by remember{mutableIntStateOf(sources.count{repository.proxyFile(project,it).let{f->f.isFile&&f.length()>0}})}
    val busy=job!=null
    DisposableEffect(Unit){onDispose{job?.cancel();renderer.cancel()}}
    AndroidEditorWorkspace(onDismissRequest={job?.cancel();renderer.cancel();onClose()},title={Text(stringResource(R.string.frame_project_proxy))},text={
        Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(12.dp)){
            Text(stringResource(R.string.frame_project_proxy_hint))
            Text("$ready / ${sources.size}")
            if(busy){
                LinearProgressIndicator(progress={progress},modifier=Modifier.fillMaxWidth())
                Text("$current / ${sources.size}")
            }
            error?.let{Text(it,color=MaterialTheme.colorScheme.error)}
            TextButton(enabled=!busy&&project.proxySources.isNotEmpty(),onClick={onSave(project.copy(proxySources=emptySet()))}){Text(stringResource(R.string.frame_preview_originals))}
        }
    },confirmButton={TextButton(enabled=!busy&&sources.isNotEmpty(),onClick={
        error=null
        job=scope.launch{
            val protected=sources.map{repository.proxyFile(project,it)}.toSet()
            try{
                for((i,clip)in sources.withIndex()){
                    ensureActive();current=i+1
                    val target=repository.proxyFile(project,clip)
                    if(!target.isFile||target.length()==0L){
                        val tmp=File(target.parentFile,target.name+".batch.tmp.mp4")
                        tmp.delete()
                        try{
                            val full=clip.copy(start=0.0,end=clip.sourceDuration,speed=1.0,speedCurve=null,appearance=ClipAppearance(),originalAudioDetached=false)
                            val model=project.copy(clips=listOf(full),overlays=emptyList(),audio=emptyList(),videoLayers=emptyList(),multicamGroups=emptyList(),
                                tracks=TimelineTracks(),proxySources=emptySet(),canvasRatio="source",exportOptions=ExportOptions(540,0,3))
                            val file=suspendCancellableCoroutine<File>{continuation->
                                renderer.export(model,tmp,{p->progress=(i+(p.fraction?:0f))/sources.size}){result->
                                    if(continuation.isActive)result.fold({continuation.resume(it)},{continuation.resumeWith(Result.failure(it))})
                                }
                                continuation.invokeOnCancellation{ /* cancellation runs on the UI scope below */ }
                            }
                            val valid=withContext(Dispatchers.IO){
                                val retriever=MediaMetadataRetriever()
                                try{
                                    retriever.setDataSource(file.absolutePath)
                                    val ms=retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?:0
                                    kotlin.math.abs(ms-clip.sourceDuration*1000)<=maxOf(100.0,clip.sourceDuration*5)
                                }finally{retriever.release()}
                            }
                            check(valid&&file.renameTo(target)){context.getString(R.string.frame_proxy_invalid)}
                        }finally{renderer.cancel();tmp.delete()}
                    }
                    ready=i+1;progress=(i+1f)/sources.size
                }
                repository.cleanProxyCache(protected)
                check(sources.all{repository.proxyFile(project,it).let{f->f.isFile&&f.length()>0}})
                onSave(project.copy(proxySources=sources.map{it.fileName}.toSet()))
            }catch(e:CancellationException){throw e}catch(e:Exception){error=e.message?:context.getString(R.string.frame_proxy_invalid)}
            finally{job=null}
        }
    }){Text(stringResource(R.string.frame_proxy_all_generate))}},dismissButton={TextButton(onClick={if(busy){job?.cancel();renderer.cancel()}else onClose()}){Text(stringResource(R.string.parity_close))}})
}
