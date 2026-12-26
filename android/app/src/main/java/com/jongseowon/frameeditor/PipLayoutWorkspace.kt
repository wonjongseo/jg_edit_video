package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.media3.common.util.UnstableApi
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.delay

/** 레이아웃 선택은 소스 추가/삭제/개별 영상 도구와 분리한다. 전체 변경을 한 번 확정한다. */
@OptIn(UnstableApi::class)
@Composable
internal fun PipLayoutWorkspace(project:EditProject,initialId:String?,repository:ProjectRepository,time:Double,
                                onClose:()->Unit,onError:(String)->Unit,onApply:(EditProject)->Boolean){
    val context=LocalContext.current
    var selected by remember(project.id){mutableStateOf(initialId?:project.videoLayers.lastOrNull()?.id)}
    var layers by remember(project.id){mutableStateOf(project.videoLayers)}
    var rendered by remember(project.id){mutableStateOf(project.videoLayers)}
    var preset by remember(project.id){mutableStateOf(VideoLayoutPreset.FREE)}
    var ratio by remember(project.id){mutableFloatStateOf(.5f)}
    val next=remember(project,layers){project.copy(videoLayers=layers)}
    val review=remember(project,rendered){project.copy(videoLayers=rendered)}
    val active=layers.firstOrNull{it.id==selected}
    val anchor=time.coerceIn(0.0,project.duration)
    LaunchedEffect(layers){delay(180);rendered=layers}
    fun apply(value:VideoLayoutPreset,split:Float){
        val target=active?:return
        val group=if(value.cells.size<=1)listOf(target)else layers.filter{it.start<=anchor&&it.end>anchor}
        if(value.cells.size>1&&group.size!=value.cells.size){onError(context.getString(R.string.l10n_pip_count,value.cells.size));return}
        if(group.any{project.trackState(it.id).locked||project.trackState(it.id).hidden}){onError(context.getString(R.string.l10n_project_changed));return}
        val r=split.toDouble().coerceIn(.2,.8)
        val cells=when(value){
            VideoLayoutPreset.SIDE_BY_SIDE->listOf(LayoutCell(r/2,.5,r,1.0,true),LayoutCell((1+r)/2,.5,1-r,1.0,true))
            VideoLayoutPreset.STACKED->listOf(LayoutCell(.5,r/2,1.0,r,true),LayoutCell(.5,(1+r)/2,1.0,1-r,true))
            else->value.cells
        }
        val map=group.mapIndexed{i,l->l.id to cells.getOrNull(i)}.toMap()
        layers=layers.map{l->if(l.id in map)l.copy(layout=map[l.id])else l}
        preset=value
    }
    val preview:@Composable (Modifier)->Unit={modifier->
        ArtworkFrame(review,repository,anchor,modifier,{_,_->},onError,showControls=true)
    }
    CompositionLocalProvider(LocalInlineEditorMode provides InlineEditorMode(EditorModePlacement.SHARED_PREVIEW,"pip-layout",preview)){
        AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(stringResource(R.string.android_shared_ui_007))},text={
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                    layers.forEachIndexed{i,l->FilterChip(l.id==selected,{selected=l.id},{Text(stringResource(R.string.tool_order_pip)+" "+(i+1))})}
                }
                val labels=mapOf("free" to R.string.l10n_free,"topLeft" to R.string.l10n_top_left,"topRight" to R.string.l10n_top_right,"bottomLeft" to R.string.l10n_bottom_left,"bottomRight" to R.string.l10n_bottom_right,"sideBySide" to R.string.l10n_side_by_side,"stacked" to R.string.l10n_stacked,"grid" to R.string.l10n_grid)
                VideoLayoutPreset.entries.chunked(2).forEach{row->Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                    row.forEach{v->FilterChip(preset==v,{apply(v,ratio)},{Text(stringResource(labels.getValue(v.stableId)))},modifier=Modifier.weight(1f))}
                    if(row.size==1)Spacer(Modifier.weight(1f))
                }}
                if(preset.stableId in listOf("sideBySide","stacked")){
                    RangeControl(stringResource(R.string.parity_canvas),ratio,.2f.. .8f,percent=true,resetValue=.5f){ratio=it;apply(preset,it)}
                }
                TextButton(onClick={layers=project.videoLayers;preset=VideoLayoutPreset.FREE;ratio=.5f}){Text(stringResource(R.string.android_shared_ui_034))}
            }
        },confirmButton={TextButton(enabled=project.permitsTrackEdit(next),onClick={onApply(next)}){Text(stringResource(R.string.parity_apply))}},
            dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}})
    }
}
