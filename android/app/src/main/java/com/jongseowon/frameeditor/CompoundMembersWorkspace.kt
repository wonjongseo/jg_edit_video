package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CompoundMembersWorkspace(project:EditProject,group:CompoundGroup,repository:ProjectRepository,
                                      onClose:()->Unit,onSave:(EditProject)->Unit){
    var draft by remember(group){mutableStateOf(project.clips.filter{it.id in group.members})}
    var selected by remember(group){mutableStateOf(group.members.first())}
    var review by remember{mutableStateOf(false)}
    var reviewRevision by remember{mutableIntStateOf(0)}
    val member=draft.firstOrNull{it.id==selected}?:draft.first()
    val index=draft.indexOf(member)
    fun change(value:EditClip){review=false;draft=draft.map{if(it.id==value.id)value else it}}
    val candidate=project.replaceCompoundMembers(group,draft)
    AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(stringResource(R.string.frame_compound_edit_members))},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
            draft.forEachIndexed{i,c->
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                    FilterChip(selected==c.id,{selected=c.id;review=false},label={Text("${i+1}. ${c.fileName}",maxLines=1)},modifier=Modifier.weight(1f))
                    TextButton(enabled=i>0,onClick={draft=draft.toMutableList().apply{add(i-1,removeAt(i))};review=false}){Text("↑")}
                    TextButton(enabled=i<draft.lastIndex,onClick={draft=draft.toMutableList().apply{add(i+1,removeAt(i))};review=false}){Text("↓")}
                }
            }
            Text("${index+1} · ${member.duration.timeLabel()}")
            val sourceMax=member.sourceDuration.toFloat()
            if(sourceMax>.05f){
                Text(stringResource(R.string.frame_member_trim))
                RangeSlider(member.start.toFloat().coerceIn(0f,sourceMax)..member.end.toFloat().coerceIn(0f,sourceMax),{range->
                    if(range.endInclusive-range.start>=.05f)change(member.copy(start=range.start.toDouble(),end=range.endInclusive.toDouble().coerceAtMost(member.sourceDuration)))
                },valueRange=0f..sourceMax)
            }
            Text(stringResource(R.string.tool_order_speed)+" · "+String.format(java.util.Locale.US,"%.2f×",member.speed))
            Slider(member.speed.toFloat().coerceIn(.25f,10f),{change(member.copy(speed=it.toDouble()))},
                valueRange=.25f..10f,enabled=member.speedCurve==null&&!member.isImage)
            Text(stringResource(R.string.tool_order_volume))
            Slider(member.appearance.volume.coerceIn(0f,2f),{change(member.copy(appearance=member.appearance.copy(volume=it)))},
                valueRange=0f..2f,enabled=!member.originalAudioDetached&&!member.isImage)
            Text(stringResource(R.string.frame_video_opacity))
            Slider(member.appearance.pose.opacity.coerceIn(0f,1f),{value->
                change(member.copy(appearance=member.appearance.copy(pose=member.appearance.pose.copy(opacity=value))))
            },enabled=member.appearance.channelKeys(ClipMotionChannel.OPACITY).isEmpty())
            AndroidFilterGrid(member.appearance.filter){filter->change(member.copy(appearance=member.appearance.copy(filter=filter,lutFile=null)))}
            TextButton(onClick={review=!review;reviewRevision++}){Text(stringResource(R.string.parity_preview))}
            if(review)key(reviewRevision){
                val preview=project.copy(clips=draft,overlays=emptyList(),audio=emptyList(),videoLayers=emptyList(),
                    tracks=TimelineTracks(),compoundGroups=emptyList(),multicamGroups=emptyList(),exportOptions=ExportOptions())
                ArtworkFrame(preview,repository,draft.take(index).sumOf{it.duration},Modifier.fillMaxWidth().height(180.dp),{_,_->},{},showControls=true)
            }
        }
    },confirmButton={TextButton(enabled=candidate!=null,onClick={candidate?.let(onSave)}){Text(stringResource(R.string.parity_apply))}},
    dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}})
}
