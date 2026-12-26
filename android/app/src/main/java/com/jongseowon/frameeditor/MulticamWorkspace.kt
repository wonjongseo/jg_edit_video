package com.jongseowon.frameeditor

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.media.SmartEditor
import kotlinx.coroutines.*
import java.util.Locale

@Composable
internal fun MulticamWorkspace(project:EditProject,selected:EditClip?,repository:ProjectRepository,
                               dismiss:()->Unit,onError:(String)->Unit,save:(EditProject)->Boolean){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val existing=remember(project,selected){project.multicamGroups.firstOrNull{g->g.cuts.any{it.id==selected?.id}}}
    var count by remember{mutableIntStateOf(2)}
    val baseIndex=project.clips.indexOfFirst{it.id==selected?.id}.coerceAtLeast(0)
    val available=project.clips.drop(baseIndex).take(4).takeWhile{c->!c.isImage&&project.multicamGroups.none{g->g.cuts.any{it.id==c.id}}}
    var group by remember{mutableStateOf(existing)}
    var cursor by remember{mutableDoubleStateOf(0.0)}
    var review by remember{mutableStateOf(false)}
    var liveMonitor by remember{mutableStateOf(false)}
    var job by remember{mutableStateOf<Job?>(null)}
    var error by remember{mutableStateOf<String?>(null)}
    DisposableEffect(Unit){onDispose{job?.cancel()}}
    val plan=group
    val sourceIds=existing?.cuts?.map{it.id}?:plan?.angles?.map{it.clip.id}.orEmpty()
    val result=remember(project,plan){plan?.replace(project,sourceIds,existing)}
    AndroidEditorWorkspace(onDismissRequest={job?.cancel();dismiss()},title={Text(stringResource(R.string.advanced_multicam))},text={
        Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            if(plan==null){
                Text(stringResource(R.string.advanced_multicam_select))
                if(available.size<2)Text(stringResource(R.string.advanced_multicam_need),color=MaterialTheme.colorScheme.error)
                Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                    (2..minOf(4,available.size)).forEach{n->FilterChip(count==n,{count=n},{Text(n.toString())})}
                }
                available.take(count).forEachIndexed{i,clip->Text("${baseIndex+i+1}. ${String.format(Locale.US,"%.2f s",clip.duration)} · ${clip.fileName}",maxLines=1)}
                Button(enabled=available.size>=count,onClick={
                    val a=available.take(count).map{MulticamAngle(it)}
                    group=MulticamGroup(angles=a,cuts=listOf(MulticamCut(time=0.0,angleId=a.first().clip.id)));cursor=0.0
                }){Text(stringResource(R.string.advanced_multicam_create))}
            }else if(liveMonitor&&plan.valid){
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState())){
                    MulticamLiveMonitor(project,plan,repository,cursor,{cursor=it},{time,id->group=plan.switch(time,id)},{liveMonitor=false})
                }
            }else if(review&&result!=null){
                ArtworkFrame(result,repository,MainClipIndex(result.clips).start(plan.cuts.first().id)?:0.0,Modifier.weight(1f).fillMaxWidth(),{_,_->},onError,showControls=true)
                TextButton(onClick={review=false}){Text(stringResource(R.string.advanced_back_to_edit))}
            }else{
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
                    Text(stringResource(R.string.advanced_multicam_sync))
                    if(existing==null){
                        plan.angles.forEachIndexed{i,a->
                            if(i>0){
                                Text(stringResource(R.string.advanced_camera_number,i+1)+" · "+String.format(Locale.US,"%+.2f s",a.offset))
                                Slider(a.offset.toFloat(),{value->
                                    val next=plan.copy(angles=plan.angles.mapIndexed{j,x->if(i==j)x.copy(offset=value.toDouble())else x},cuts=listOf(plan.cuts.first()))
                                    group=next;cursor=0.0
                                },enabled=job==null,valueRange=-10f..10f)
                            }
                        }
                        TextButton(enabled=job==null&&plan.angles.all{it.clip.speedCurve==null&&it.clip.speed==1.0},onClick={
                            error=null
                            job=scope.launch{
                                try{
                                    val aligned=withContext(Dispatchers.IO){
                                        val reference=plan.angles.first().clip
                                        val a=SmartEditor.envelope(repository.mediaFile(project,reference),reference.start,minOf(reference.end,reference.start+60),.05).map{it.rms}
                                        plan.angles.mapIndexed{i,angle->
                                            if(i==0)angle.copy(offset=0.0)else{
                                                val c=angle.clip
                                                val b=SmartEditor.envelope(repository.mediaFile(project,c),c.start,minOf(c.end,c.start+60),.05).map{it.rms}
                                                val offset=MulticamAudioAlignment.estimate(a,b)?:error(context.getString(R.string.advanced_multicam_sync_failed))
                                                angle.copy(offset=offset)
                                            }
                                        }
                                    }
                                    val next=plan.copy(angles=aligned,cuts=listOf(plan.cuts.first()))
                                    if(next.valid){group=next;cursor=0.0}else error=context.getString(R.string.advanced_multicam_sync_failed)
                                }catch(e:CancellationException){throw e}catch(e:Exception){error=e.message?:context.getString(R.string.advanced_multicam_sync_failed)}
                                finally{job=null}
                            }
                        }){Text(stringResource(R.string.advanced_multicam_auto))}
                    }
                    if(job!=null){LinearProgressIndicator(Modifier.fillMaxWidth());TextButton(onClick={job?.cancel()}){Text(stringResource(R.string.parity_close))}}
                    error?.let{Text(it,color=MaterialTheme.colorScheme.error)}
                    if(!plan.valid)Text(stringResource(R.string.advanced_multicam_no_overlap),color=MaterialTheme.colorScheme.error)
                    else {
                        Text(stringResource(R.string.advanced_duration,plan.angles.sumOf{it.clip.duration},plan.duration))
                        Text(String.format(Locale.US,"%.2f s / %.2f s",cursor,plan.duration))
                        Slider(cursor.toFloat().coerceIn(0f,(plan.duration-.05).toFloat()),{cursor=it.toDouble()},enabled=job==null,valueRange=0f..(plan.duration-.05).toFloat())
                        val cut=plan.cuts.lastOrNull{it.time<=cursor}?:plan.cuts.first()
                        // All angles use the same synchronized cursor; bounded still frame decoding avoids four live decoders.
                        plan.angles.chunked(2).forEach{row->Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                            row.forEach{angle->Column(Modifier.weight(1f)){
                                val local=(plan.start+cursor-angle.offset).coerceIn(0.0,angle.clip.duration)
                                TrimPreviewSurface(TrimPreviewFrame(repository.mediaFile(project,angle.clip),angle.clip.timeMap.sourceAt(local).coerceAtMost(angle.clip.end-.001),angle.clip.isImage,local),Modifier.fillMaxWidth().height(100.dp))
                                TextButton(onClick={group=plan.switch(cursor,angle.clip.id)}){Text(stringResource(R.string.advanced_camera_number,plan.angles.indexOf(angle)+1))}
                            }}
                            if(row.size==1)Spacer(Modifier.weight(1f))
                        }}
                        Text(stringResource(R.string.frame_multicam_master))
                        Row(Modifier.horizontalScroll(rememberScrollState())){
                            FilterChip(plan.masterAngleId==null,{group=plan.copy(masterAngleId=null)},{Text(stringResource(R.string.frame_multicam_follow))})
                            plan.angles.forEachIndexed{i,a->FilterChip(plan.masterAngleId==a.clip.id,{group=plan.copy(masterAngleId=a.clip.id)},label={Text(stringResource(R.string.advanced_camera_number,i+1))},enabled=a.clip.speedCurve==null&&a.clip.speed in .25..4.0&&!a.clip.originalAudioDetached)}
                        }
                        Row(Modifier.horizontalScroll(rememberScrollState())){
                            plan.angles.forEachIndexed{i,a->FilterChip(cut.angleId==a.clip.id,{group=plan.switch(cursor,a.clip.id)},label={Text(stringResource(R.string.advanced_camera_number,i+1))},enabled=job==null)}
                        }
                        plan.cuts.forEachIndexed{i,c->
                            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                                TextButton(onClick={cursor=c.time},modifier=Modifier.weight(1f)){Text(String.format(Locale.US,"%.2f s · ",c.time)+stringResource(R.string.advanced_camera_number,plan.angles.indexOfFirst{it.clip.id==c.angleId}+1))}
                                TextButton(enabled=i>0&&job==null,onClick={group=plan.copy(cuts=plan.cuts.filterNot{it.id==c.id})}){Text(stringResource(R.string.parity_remove))}
                            }
                        }
                        Button(enabled=job==null&&plan.monitorProject(project)!=null,onClick={liveMonitor=true}){Text(stringResource(R.string.frame_multicam_live))}
                        Button(enabled=result!=null&&job==null,onClick={review=true}){Text(stringResource(R.string.android_shared_ui_050))}
                    }
                    Text(stringResource(R.string.advanced_multicam_notice),style=MaterialTheme.typography.bodySmall)
                    if(existing!=null&&result==null)Text(stringResource(R.string.advanced_multicam_changed),color=MaterialTheme.colorScheme.error)
                }
            }
        }
    },confirmButton={TextButton(enabled=result!=null&&job==null,onClick={result?.let(save)}){Text(stringResource(R.string.parity_apply))}},
    dismissButton={TextButton(onClick={job?.cancel();dismiss()}){Text(stringResource(R.string.parity_close))}})
}
