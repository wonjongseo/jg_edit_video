package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository

@Composable
internal fun CompoundWorkspace(project:EditProject,selected:EditClip?,repository:ProjectRepository,onClose:()->Unit,onSave:(EditProject)->Unit){
    val existing=project.validCompounds().firstOrNull{selected?.id in it.members}
    var editMembers by remember{mutableStateOf(false)}
    if(existing!=null&&editMembers){CompoundMembersWorkspace(project,existing,repository,{editMembers=false},onSave);return}
    val start=project.clips.indexOfFirst{it.id==selected?.id}.coerceAtLeast(0)
    val available=project.clips.drop(start).takeWhile{c->project.validCompounds().none{c.id in it.members}&&project.multicamGroups.none{g->g.cuts.any{it.id==c.id}}}
    val defaultName=stringResource(R.string.frame_compound)
    var name by remember{mutableStateOf(existing?.name?:defaultName)}
    var count by remember{mutableIntStateOf(minOf(2,available.size))}
    var speed by remember{mutableFloatStateOf(1f)}
    var changeVolume by remember{mutableStateOf(false)}
    var volume by remember{mutableFloatStateOf(1f)}
    val candidate=if(existing==null)project.createCompound(available.take(count).map{it.id},name)else
        project.adjustCompound(existing,speed.takeIf{it!=1f}?.toDouble(),volume.takeIf{changeVolume})?.let{p->p.copy(compoundGroups=p.compoundGroups.map{if(it.id==existing.id)it.copy(name=name.trim().ifBlank{defaultName})else it})}
    AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(defaultName)},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
            Text(stringResource(R.string.frame_compound_hint))
            OutlinedTextField(name,{name=it.take(80)},singleLine=true,modifier=Modifier.fillMaxWidth())
            if(existing==null){
                Text(stringResource(R.string.frame_compound_members)+" · $count")
                if(available.size>=2){
                    Slider(count.toFloat(),{count=it.toInt().coerceIn(2,available.size)},valueRange=2f..maxOf(2.001f,available.size.toFloat()),steps=(available.size-3).coerceAtLeast(0))
                    available.take(count).forEachIndexed{i,c->Text("${start+i+1}. ${c.fileName} · ${c.duration.timeLabel()}")}
                }else Text(stringResource(R.string.frame_compound_need),color=MaterialTheme.colorScheme.error)
            }else{
                Button(onClick={editMembers=true}){Text(stringResource(R.string.frame_compound_edit_members))}
                project.clips.filter{it.id in existing.members}.forEachIndexed{i,c->Text("${i+1}. ${c.fileName} · ${c.duration.timeLabel()}")}
                Text(stringResource(R.string.tool_order_speed)+" × "+String.format(java.util.Locale.US,"%.2f",speed))
                Slider(speed,{speed=it},valueRange=.25f..4f)
                Row{Checkbox(changeVolume,{changeVolume=it});Text(stringResource(R.string.tool_order_volume))}
                if(changeVolume)Slider(volume,{volume=it},valueRange=0f..2f)
                TextButton(onClick={onSave(project.copy(compoundGroups=project.compoundGroups.filterNot{it.id==existing.id}))}){Text(stringResource(R.string.frame_compound_ungroup))}
            }
        }
    },confirmButton={TextButton(enabled=candidate!=null&&name.isNotBlank(),onClick={candidate?.let(onSave)}){Text(stringResource(R.string.parity_apply))}},
    dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}})
}
