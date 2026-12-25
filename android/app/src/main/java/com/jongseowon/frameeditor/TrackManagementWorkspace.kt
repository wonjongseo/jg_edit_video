package com.jongseowon.frameeditor

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.geometry.Rect
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

@Composable
internal fun TrackManagementWorkspace(project:EditProject,selectedItem:String?,onClose:()->Unit,onChange:(EditProject)->Boolean){
    val lanes=project.editorLanes()
    val rows=listOf("main" to "main","original" to "original")+lanes.map{it.id to it.kind}
    var renameId by remember{mutableStateOf<String?>(null)}
    var name by remember{mutableStateOf("")}
    val bounds=remember(project.id){mutableStateMapOf<String,Rect>()}
    var dragTarget by remember{mutableStateOf<String?>(null)}
    val latestProject=rememberUpdatedState(project)
    val latestChange=rememberUpdatedState(onChange)
    val sourceLane=lanes.firstOrNull{l->l.entries.any{it.id==selectedItem}}
    AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(stringResource(R.string.frame_manage_tracks))},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
            for((id,kind) in rows) key(id){
                val state=project.tracks.states[id]?:TrackState()
                val defaultName=stringResource(when(kind){
                    "main"->R.string.frame_main_video
                    "original"->R.string.frame_original_audio
                    "audio"->R.string.tool_order_audio
                    "pip"->R.string.tool_order_pip
                    "drawing"->R.string.parity_completion_drawing
                    "sticker"->R.string.tool_order_sticker
                    else->R.string.tool_order_group_text
                })
                val label=state.name.ifBlank{if(id.contains(":"))"$defaultName ${(id.substringAfter(":").toIntOrNull()?:0)+1}" else defaultName}
                OutlinedCard(Modifier.fillMaxWidth().onGloballyPositioned{bounds[id]=it.boundsInRoot()},
                    border=if(dragTarget==id)androidx.compose.foundation.BorderStroke(2.dp,MaterialTheme.colorScheme.primary)else CardDefaults.outlinedCardBorder()){
                    Column(Modifier.padding(10.dp),verticalArrangement=Arrangement.spacedBy(4.dp)){
                        Row(verticalAlignment=Alignment.CenterVertically){
                            if(id.contains(":")&&!state.locked)Icon(Icons.Rounded.DragHandle,stringResource(R.string.frame_track_controls),
                                modifier=Modifier.size(32.dp).pointerInput(id){
                                    var y=0f
                                    try{detectDragGesturesAfterLongPress(onDragStart={y=bounds[id]?.center?.y?:0f;dragTarget=id},onDragEnd={
                                        val target=dragTarget;dragTarget=null
                                        val p=latestProject.value;val order=p.editorLanes().map{it.id}
                                        val from=order.indexOf(id);val to=if(target==null)-1 else order.indexOf(target)
                                        if(from>=0&&to>=0&&from!=to)latestChange.value(p.reorderTrack(id,to-from))
                                    },onDragCancel={dragTarget=null}){change,amount->
                                        change.consume();y+=amount.y
                                        dragTarget=latestProject.value.editorLanes().firstOrNull{lane->
                                            latestProject.value.tracks.states[lane.id]?.locked!=true&&bounds[lane.id]?.let{y in it.top..it.bottom}==true
                                        }?.id
                                    }}finally{dragTarget=null}
                                })
                            Text(label,Modifier.weight(1f),style=MaterialTheme.typography.titleSmall)
                            TextButton(onClick={renameId=id;name=state.name.ifBlank{label}}){Text(stringResource(R.string.frame_track_rename))}
                        }
                        if(renameId==id){
                            OutlinedTextField(value=name,onValueChange={name=it.take(80)},singleLine=true,modifier=Modifier.fillMaxWidth())
                            TextButton(onClick={if(onChange(project.updateTrack(id,state.copy(name=name))))renameId=null}){Text(stringResource(R.string.parity_apply))}
                        }
                        Row(verticalAlignment=Alignment.CenterVertically){
                            Text(stringResource(R.string.frame_track_lock),Modifier.weight(1f))
                            Switch(state.locked,{onChange(project.updateTrack(id,state.copy(locked=it)))})
                        }
                        Row(verticalAlignment=Alignment.CenterVertically){
                            Text(stringResource(R.string.frame_track_visible),Modifier.weight(1f))
                            Switch(!state.hidden,{onChange(project.updateTrack(id,state.copy(hidden=!it)))})
                        }
                        if(id.contains(":"))Row(horizontalArrangement=Arrangement.spacedBy(4.dp)){
                            val index=lanes.indexOfFirst{it.id==id}
                            TextButton(enabled=!state.locked&&index>0,onClick={onChange(project.reorderTrack(id,-1))}){Text(stringResource(R.string.frame_track_up))}
                            TextButton(enabled=!state.locked&&index<lanes.lastIndex,onClick={onChange(project.reorderTrack(id,1))}){Text(stringResource(R.string.frame_track_down))}
                            if(sourceLane!=null&&selectedItem!=null&&sourceLane.kind==kind&&sourceLane.id!=id)
                                TextButton(enabled=!state.locked&&project.tracks.states[sourceLane.id]?.locked!=true,onClick={onChange(project.moveToLane(selectedItem,id))}){Text(stringResource(R.string.frame_track_move_here))}
                        }
                    }
                }
            }
        }
    },confirmButton={TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}})
}

internal data class TrimPreviewFrame(val file:File,val source:Double,val image:Boolean,val duration:Double)

@Composable
internal fun TrimPreviewSurface(frame:TrimPreviewFrame,modifier:Modifier){
    // Conflated frame requests; the original project is never rewritten until the edge is released.
    val frameUs=(frame.source.coerceAtLeast(0.0)*30).toLong()*1_000_000L/30
    var bitmap by remember(frame.file){mutableStateOf<Bitmap?>(null)}
    val latest=rememberUpdatedState(frameUs)
    LaunchedEffect(frame.file,frame.image){
        withContext(Dispatchers.IO){
            val r=MediaMetadataRetriever()
            try{
                if(!frame.image)r.setDataSource(frame.file.absolutePath)
                var last=-1L
                while(true){
                    val target=latest.value
                    if(target!=last){
                        last=target
                        val result=runCatching{
                            if(frame.image){
                                val opts=android.graphics.BitmapFactory.Options().apply{inJustDecodeBounds=true}
                                android.graphics.BitmapFactory.decodeFile(frame.file.absolutePath,opts)
                                opts.inSampleSize=generateSequence(1){it*2}.first{maxOf(opts.outWidth,opts.outHeight)/it<=1280}
                                opts.inJustDecodeBounds=false
                                android.graphics.BitmapFactory.decodeFile(frame.file.absolutePath,opts)
                            }else if(Build.VERSION.SDK_INT>=27){
                                val w=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()?.coerceAtLeast(1)?:1280
                                val h=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()?.coerceAtLeast(1)?:720
                                val scale=minOf(1.0,1280.0/maxOf(w,h))
                                r.getScaledFrameAtTime(target,MediaMetadataRetriever.OPTION_CLOSEST,(w*scale).toInt().coerceAtLeast(1),(h*scale).toInt().coerceAtLeast(1))
                            }else r.getFrameAtTime(target,MediaMetadataRetriever.OPTION_CLOSEST)
                        }.getOrNull()
                        if(result!=null)withContext(Dispatchers.Main){bitmap=result}
                    }
                    kotlinx.coroutines.delay(45)
                }
            }finally{r.release()}
        }
    }
    Box(modifier.background(Color.Black),contentAlignment=Alignment.Center){
        bitmap?.let{Image(it.asImageBitmap(),null,Modifier.fillMaxSize(),contentScale=ContentScale.Fit)}
        if(bitmap==null)CircularProgressIndicator()
        Text(frame.duration.timeLabel(),Modifier.align(Alignment.BottomCenter).padding(12.dp).background(Color.Black.copy(alpha=.7f)).padding(8.dp),color=Color.White,fontSize=12.sp)
    }
}
