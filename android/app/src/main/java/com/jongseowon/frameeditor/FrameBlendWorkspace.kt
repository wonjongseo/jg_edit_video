package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.ReverseVideoRenderer
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.*
import java.util.UUID
import java.util.concurrent.Executors

@Composable
internal fun FrameBlendWorkspace(project:EditProject,clip:EditClip,repository:ProjectRepository,onClose:()->Unit,onSave:(EditProject)->Boolean){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    var fps by remember{mutableIntStateOf(60)}
    var job by remember{mutableStateOf<Job?>(null)}
    var progress by remember{mutableFloatStateOf(0f)}
    var error by remember{mutableStateOf<String?>(null)}
    val valid=!clip.isImage&&clip.sourceDuration in .1..30.0&&clip.interpolationOriginalFile==null&&
        project.multicamGroups.none{g->g.cuts.any{it.id==clip.id}}&&project.audio.none{it.originalClipId==clip.id}&&!clip.originalAudioDetached
    DisposableEffect(Unit){onDispose{job?.cancel()}}
    AndroidEditorWorkspace(onDismissRequest={job?.cancel();onClose()},title={Text(stringResource(R.string.frame_frame_blend))},text={
        Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(stringResource(R.string.frame_frame_blend_hint))
            if(!valid&&clip.interpolationOriginalFile==null)Text(stringResource(R.string.frame_frame_blend_limit),color=MaterialTheme.colorScheme.error)
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){for(value in listOf(30,50,60))FilterChip(fps==value,{fps=value},{Text("$value FPS")},enabled=job==null)}
            if(job!=null)LinearProgressIndicator(progress={progress},modifier=Modifier.fillMaxWidth())
            error?.let{Text(it,color=MaterialTheme.colorScheme.error)}
            if(clip.interpolationOriginalFile!=null)TextButton(enabled=job==null,onClick={
                if(repository.assetFile(project,clip.interpolationOriginalFile).isFile)onSave(project.copy(clips=project.clips.map{if(it.id==clip.id)it.copy(fileName=clip.interpolationOriginalFile,interpolationOriginalFile=null)else it}))
            }){Text(stringResource(R.string.frame_preview_originals))}
        }
    },confirmButton={TextButton(enabled=valid&&job==null,onClick={
        error=null;progress=0f
        job=scope.launch{
            val output=repository.assetFile(project,"interpolated_${UUID.randomUUID()}.mp4")
            var saved=false
            try{
                val full=clip.copy(start=0.0,end=clip.sourceDuration,speed=1.0,speedCurve=null,appearance=ClipAppearance())
                Executors.newSingleThreadExecutor().asCoroutineDispatcher().use{dispatcher->
                    withContext(dispatcher){ReverseVideoRenderer.render(repository.mediaFile(project,clip),full,ReverseVideoSettings(1920,fps),output,interpolate=true){p->withContext(Dispatchers.Main){progress=p}}}
                }
                saved=onSave(project.copy(clips=project.clips.map{if(it.id==clip.id)it.copy(fileName=output.name,interpolationOriginalFile=clip.fileName)else it}))
            }catch(e:CancellationException){throw e}catch(e:Exception){error=editorFailure(context,e,R.string.l10n_processing_failed)}
            finally{if(!saved)output.delete();job=null}
        }
    }){Text(stringResource(R.string.parity_apply))}},dismissButton={TextButton(onClick={if(job!=null)job?.cancel()else onClose()}){Text(stringResource(R.string.parity_close))}})
}
