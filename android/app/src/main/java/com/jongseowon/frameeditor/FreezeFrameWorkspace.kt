package com.jongseowon.frameeditor

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.*
import java.io.File
import java.util.UUID
import java.util.Locale

@Composable
internal fun FreezeFrameWorkspace(project:EditProject,clip:EditClip,repository:ProjectRepository,cursor:Double,
                                  dismiss:()->Unit,onError:(String)->Unit,save:(EditProject)->Boolean){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val start=MainClipIndex(project.clips).start(clip.id)?:0.0
    var seconds by remember{mutableFloatStateOf(3f)}
    var source by remember{mutableDoubleStateOf(clip.timeMap.sourceAt(cursor-start))}
    var job by remember{mutableStateOf<Job?>(null)}
    DisposableEffect(Unit){onDispose{job?.cancel()}}
    val view=remember(clip){project.copy(clips=listOf(clip),audio=emptyList(),overlays=emptyList(),videoLayers=emptyList())}
    AndroidEditorWorkspace(onDismissRequest={if(job==null)dismiss()},title={Text(stringResource(R.string.parity_completion_freeze))},text={
        Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            ArtworkFrame(view,repository,clip.timeMap.localAt(source),Modifier.weight(1f).fillMaxWidth(),{_,_->},onError)
            Text(String.format(Locale.US,"%.2f s",source))
            Slider(source.toFloat(),{source=it.toDouble().coerceIn(clip.start,clip.end)},enabled=job==null,valueRange=clip.start.toFloat()..clip.end.toFloat())
            var durationInput by remember { mutableStateOf<String?>(null) }
            OutlinedTextField(value=durationInput?:String.format(Locale.US,"%.1f",seconds),onValueChange={v->
                durationInput=v
                v.toFloatOrNull()?.takeIf{it in .5f..60f}?.let{seconds=it}
            },enabled=job==null,singleLine=true,keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(keyboardType=androidx.compose.ui.text.input.KeyboardType.Decimal),
                suffix={Text(stringResource(R.string.l10n_duration))},isError=durationInput?.let{it.toFloatOrNull()?.let{n->n !in .5f..60f}?:true}?:false)
            Slider(seconds,{seconds=it;durationInput=null},enabled=job==null,valueRange=.5f..60f)
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceEvenly){ listOf(1f,3f,5f,10f,30f,60f).forEach { v -> TextButton(enabled=job==null,onClick={seconds=v;durationInput=null},contentPadding=PaddingValues(0.dp)){Text(v.toInt().toString())} } }
            Text(stringResource(R.string.parity_completion_freeze_notice),style=MaterialTheme.typography.bodySmall)
            Text(stringResource(R.string.advanced_speed_notice),style=MaterialTheme.typography.bodySmall)
            if(job!=null)LinearProgressIndicator(Modifier.fillMaxWidth())
        }
    },confirmButton={TextButton(enabled=job==null&&!clip.isImage,onClick={
        job=scope.launch{
            var file:File?=null
            try{
                val name="freeze_"+UUID.randomUUID()+".png"
                val dest=repository.assetFile(project,name);file=dest
                val at=source.coerceIn(clip.start,(clip.end-.001).coerceAtLeast(clip.start))
                withContext(Dispatchers.IO){
                    val r=MediaMetadataRetriever()
                    try{
                        r.setDataSource(repository.mediaFile(project,clip).absolutePath)
                        val time=(at*1_000_000).toLong()
                        val w=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()?:1920
                        val h=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()?:1080
                        val rotation=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()?:0
                        val f=minOf(1.0,3840.0/maxOf(w,h).coerceAtLeast(1))
                        val frame=requireNotNull(if(Build.VERSION.SDK_INT>=27&&f<1.0)r.getScaledFrameAtTime(time,MediaMetadataRetriever.OPTION_CLOSEST,
                            maxOf(2,((if(rotation%180==0)w else h)*f).toInt()),maxOf(2,((if(rotation%180==0)h else w)*f).toInt()))
                            else r.getFrameAtTime(time,MediaMetadataRetriever.OPTION_CLOSEST))
                        try{dest.parentFile?.mkdirs();dest.outputStream().use{check(frame.compress(Bitmap.CompressFormat.PNG,100,it))}}
                        finally{frame.recycle()}
                    }finally{r.release()}
                }
                val updated=requireNotNull(project.insertFreeze(clip.id,source,name,seconds.toDouble()))
                if(save(updated))file=null
            }catch(e:CancellationException){throw e}catch(e:Exception){onError(editorFailure(context,e,R.string.l10n_freeze_failed))}
            finally{file?.delete();job=null}
        }
    }){Text(stringResource(R.string.parity_apply))}},dismissButton={TextButton(onClick={if(job!=null)job?.cancel()else dismiss()}){Text(stringResource(R.string.parity_close))}})
}
