package com.jongseowon.frameeditor

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.CameraStabilizer
import kotlinx.coroutines.*

@Composable
internal fun ChromaControls(settings:ChromaSettings?,onChange:(ChromaSettings?)->Unit){
    val value=settings?:ChromaSettings()
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(6.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){
            Text(stringResource(R.string.frame_chroma_key),Modifier.weight(1f))
            Switch(settings!=null,{onChange(if(it)value else null)})
        }
        if(settings!=null){
            Row(horizontalArrangement=Arrangement.spacedBy(4.dp)){
                for(c in listOf(0xFF00FF00L,0xFF0000FFL,0xFFFF0000L,0xFF000000L,0xFFFFFFFFL)){
                    FilterChip(selected=value.color==c,onClick={onChange(value.copy(color=c))},label={
                        Box(Modifier.size(20.dp).background(Color(c)))
                    })
                }
            }
            Text(stringResource(R.string.frame_chroma_tolerance));Slider(value.tolerance,{onChange(value.copy(tolerance=it))},valueRange=.01f..1f)
            Text(stringResource(R.string.frame_chroma_softness));Slider(value.softness,{onChange(value.copy(softness=it))},valueRange=.001f.. .5f)
            Text(stringResource(R.string.frame_chroma_spill));Slider(value.spill,{onChange(value.copy(spill=it))})
        }
    }
}

@Composable
internal fun StabilizationWorkspace(project:EditProject,clip:EditClip,repository:ProjectRepository,onClose:()->Unit,onSave:(EditProject)->Unit){
    val scope=rememberCoroutineScope()
    var job by remember{mutableStateOf<Job?>(null)}
    var draft by remember(clip){mutableStateOf(clip.appearance.stabilization)}
    var progress by remember{mutableFloatStateOf(0f)}
    var error by remember{mutableStateOf<String?>(null)}
    val valid=!clip.isImage&&clip.end-clip.start in .1..120.0
    DisposableEffect(Unit){onDispose{job?.cancel()}}
    AndroidEditorWorkspace(onDismissRequest={job?.cancel();onClose()},title={Text(stringResource(R.string.frame_stabilization))},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(stringResource(R.string.frame_stabilization_hint))
            if(!valid)Text(stringResource(R.string.frame_stabilization_limit),color=MaterialTheme.colorScheme.error)
            if(job!=null)LinearProgressIndicator(progress={progress},modifier=Modifier.fillMaxWidth())
            Button(enabled=valid&&job==null,onClick={
                error=null;progress=0f
                job=scope.launch{
                    try{draft=withContext(Dispatchers.IO){CameraStabilizer.analyze(repository.mediaFile(project,clip),clip){p->withContext(Dispatchers.Main){progress=p}}}}
                    catch(e:CancellationException){throw e}catch(e:Exception){error=e.message}
                    finally{job=null}
                }
            }){Text(stringResource(R.string.frame_stabilization_analyze))}
            error?.let{Text(it,color=MaterialTheme.colorScheme.error)}
            draft?.let{st->
                Text(stringResource(R.string.frame_stabilization_strength))
                Slider(st.strength,{draft=st.copy(strength=it)})
                TextButton(onClick={draft=null}){Text(stringResource(R.string.parity_remove))}
                val preview=project.copy(clips=listOf(clip.copy(appearance=clip.appearance.copy(stabilization=st))),audio=emptyList(),videoLayers=emptyList(),overlays=emptyList(),tracks=TimelineTracks())
                ArtworkFrame(preview,repository,0.0,Modifier.fillMaxWidth().height(220.dp),{_,_->},{error=it},showControls=true)
            }
        }
    },confirmButton={TextButton(enabled=job==null,onClick={onSave(project.copy(clips=project.clips.map{if(it.id==clip.id)it.copy(appearance=it.appearance.copy(stabilization=draft))else it}))}){Text(stringResource(R.string.parity_apply))}},
    dismissButton={TextButton(onClick={job?.cancel();onClose()}){Text(stringResource(R.string.parity_close))}})
}

@Composable
internal fun PersonCutoutControls(settings:PersonCutout?,onChange:(PersonCutout?)->Unit){
    val value=settings?:PersonCutout()
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(6.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){
            Text(stringResource(R.string.frame_person_cutout),Modifier.weight(1f))
            Switch(settings!=null,{onChange(if(it)value else null)})
        }
        Text(stringResource(R.string.frame_person_cutout_hint),style=MaterialTheme.typography.bodySmall)
        if(settings!=null){
            Text(stringResource(R.string.frame_cutout_threshold));Slider(value.threshold,{onChange(value.copy(threshold=it))},valueRange=.05f.. .95f)
            Text(stringResource(R.string.frame_chroma_softness));Slider(value.feather,{onChange(value.copy(feather=it))},valueRange=.001f.. .45f)
        }
    }
}
