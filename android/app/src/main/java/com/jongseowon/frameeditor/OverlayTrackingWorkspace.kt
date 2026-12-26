package com.jongseowon.frameeditor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.SubjectTracker
import com.jongseowon.frameeditor.media.SubjectTrackResult
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.*
import java.util.Locale

/** Overlay tracking maps source UVs into fitted/cropped canvas coordinates. Animated source
 * transforms are excluded rather than producing incorrect positions. */
@Composable
internal fun OverlayTrackingWorkspace(project:EditProject,overlay:TextOverlay,repository:ProjectRepository,
                                      cursor:Double,dismiss:()->Unit,onError:(String)->Unit,approve:(TextOverlay)->Unit){
    val ctx=LocalContext.current
    val scope=rememberCoroutineScope()
    val index=remember(project.clips){MainClipIndex(project.clips)}
    val loc=index.locate(cursor.coerceIn(overlay.start,overlay.end))
    val clip=loc?.clip
    val offset=clip?.let{index.start(it.id)}?:0.0
    val from=clip?.timeMap?.sourceAt(maxOf(0.0,overlay.start-offset))?:0.0
    val to=clip?.timeMap?.sourceAt(minOf(clip.duration,overlay.end-offset))?:0.0
    val appearance=clip?.appearance
    val supported=clip!=null&&!clip.isImage&&to-from>=.10&&to-from<=120&&appearance!=null&&
        appearance.pose==ClipPose()&&appearance.keys.isEmpty()&&!appearance.mirror&&
        listOf(appearance.animationIn,appearance.animationOut,appearance.animationLoop,appearance.transition).all{it=="none"}
    var seed by remember{mutableStateOf(MosaicBox())}
    var time by remember{mutableDoubleStateOf((loc?.source?:from).coerceIn(from,maxOf(from,to)))}
    var previewTime by remember{mutableDoubleStateOf(time)}
    var progress by remember{mutableFloatStateOf(0f)}
    var job by remember{mutableStateOf<Job?>(null)}
    var result by remember{mutableStateOf<SubjectTrackResult?>(null)}
    var error by remember{mutableStateOf<String?>(null)}
    var aspects by remember{mutableStateOf<Pair<Float,Float>?>(null)}
    DisposableEffect(Unit){onDispose{job?.cancel()}}
    LaunchedEffect(clip){
        if(supported&&clip!=null)try{
            aspects=withContext(Dispatchers.IO){
                val source=repository.canvasSize(project.copy(clips=listOf(clip),canvasRatio="source"),720)
                val canvas=repository.canvasSize(project,720)
                source.width.toFloat()/source.height to canvas.width.toFloat()/canvas.height
            }
        }catch(e:CancellationException){throw e}catch(e:Exception){error=editorFailure(ctx,e,R.string.advanced_tracking_failed)}
    }
    LaunchedEffect(time){delay(150);previewTime=time}
    val raw=remember(clip){clip?.let{project.copy(clips=listOf(it.copy(appearance=ClipAppearance())),overlays=emptyList(),audio=emptyList(),videoLayers=emptyList(),canvasRatio="source")}}
    fun mapped():TextOverlay? {
        val c=clip?:return null;val r=result?:return null;val (sourceAspect,canvasAspect)=aspects?:return null
        val fill=c.appearance.fillCanvas
        val factors=if(fill)maxOf(1f,sourceAspect/canvasAspect) to maxOf(1f,canvasAspect/sourceAspect)
            else minOf(1f,sourceAspect/canvasAspect) to minOf(1f,canvasAspect/sourceAspect)
        val keys=r.keys.map{k->
            val t=(offset+c.timeMap.localAt(k.time)).coerceIn(overlay.start,overlay.end)
            val pose=overlay.poseAt(t)
            TextKeyframe(t,pose.copy(x=(.5f+(k.box.x-.5f)*factors.first).coerceIn(0f,1f),
                y=(.5f+(k.box.y-.5f)*factors.second).coerceIn(0f,1f)))
        }.distinctBy{it.time}
        if(keys.size<2)return null
        val lo=keys.first().time;val hi=keys.last().time
        return overlay.copy(keyframes=(overlay.keyframes.filter{it.time<lo-.001||it.time>hi+.001}+keys).sortedBy{it.time})
    }
    AndroidEditorWorkspace(onDismissRequest={job?.cancel();dismiss()},title={Text(stringResource(R.string.advanced_track_subject))},text={
        Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            if(!supported||clip==null||raw==null)Text(stringResource(R.string.advanced_overlay_tracking_limit),color=MaterialTheme.colorScheme.error)
            else{
                val box=result?.let{MosaicRegionEvaluator(seed,it.keys).boxAt(time)}?:seed
                ArtworkFrame(raw,repository,clip.timeMap.localAt(previewTime),Modifier.fillMaxWidth().weight(1f),{_,_->},onError){_ ->
                    Canvas(Modifier.fillMaxSize()){
                        drawRect(Color.Yellow,Offset((box.x-box.width/2)*size.width,(box.y-box.height/2)*size.height),Size(box.width*size.width,box.height*size.height),style=Stroke(2.dp.toPx()))
                    }
                }
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState())){
                    Text(stringResource(R.string.advanced_tracking_notice),style=MaterialTheme.typography.bodySmall)
                    Text(String.format(Locale.US,"%.2f s",time))
                    Slider(time.toFloat(),{time=it.toDouble().coerceIn(from,to)},enabled=job==null,valueRange=from.toFloat()..to.toFloat())
                    if(result==null){
                        listOf("X" to seed.x,"Y" to seed.y,stringResource(R.string.parity_completion_width) to seed.width,stringResource(R.string.parity_completion_height) to seed.height).forEachIndexed{i,(label,value)->
                            Row{Text(label,Modifier.width(64.dp));Slider(value,{v->seed=(when(i){0->seed.copy(x=v);1->seed.copy(y=v);2->seed.copy(width=v);else->seed.copy(height=v)}).normalized()},modifier=Modifier.weight(1f),enabled=job==null,valueRange=if(i<2)0f..1f else .05f..1f)}
                        }
                        Button(enabled=job==null&&aspects!=null,onClick={
                            progress=0f;error=null
                            job=scope.launch{
                                try{
                                    val r=withContext(Dispatchers.IO){SubjectTracker.track(repository.mediaFile(project,clip),from,to,time,seed){v->withContext(Dispatchers.Main){progress=v}}}
                                    // Overlay positions outside a partial track would otherwise extrapolate; require full coverage.
                                    if(r.keys.size<2||!r.complete)error=ctx.getString(R.string.advanced_overlay_tracking_partial)
                                    else {result=r;time=r.keys.first().time}
                                }catch(e:CancellationException){throw e}catch(e:Exception){error=editorFailure(ctx,e,R.string.advanced_tracking_failed)}
                                finally{job=null}
                            }
                        }){Text(stringResource(R.string.advanced_track_subject))}
                    }else{
                        Text(stringResource(R.string.advanced_tracking_range,result!!.keys.first().time,result!!.keys.last().time,result!!.keys.size))
                        Text(stringResource(R.string.advanced_overlay_tracking_review),style=MaterialTheme.typography.bodySmall)
                        TextButton(onClick={result=null}){Text(stringResource(R.string.advanced_speed_reset))}
                    }
                    if(job!=null){LinearProgressIndicator(progress={progress},modifier=Modifier.fillMaxWidth());TextButton(onClick={job?.cancel()}){Text(stringResource(R.string.parity_close))}}
                    error?.let{Text(it,color=MaterialTheme.colorScheme.error)}
                }
            }
        }
    },confirmButton={TextButton(enabled=result!=null&&aspects!=null&&job==null,onClick={mapped()?.let(approve)}){Text(stringResource(R.string.advanced_approve_tracking))}},
    dismissButton={TextButton(onClick={job?.cancel();dismiss()}){Text(stringResource(R.string.parity_close))}})
}
