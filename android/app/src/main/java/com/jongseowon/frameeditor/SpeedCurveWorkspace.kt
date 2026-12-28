package com.jongseowon.frameeditor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import java.util.Locale

@Composable
internal fun SpeedCurveWorkspace(project:EditProject,clip:EditClip,repository:ProjectRepository,dismiss:()->Unit,
                                 onError:(String)->Unit,save:(EditClip)->Boolean) {
    val original=clip.speedCurve
    var points by remember(clip) { mutableStateOf(if(original!=null) (listOf(SpeedPoint(clip.start,original.speedAt(clip.start)))+
        original.points.filter{it.source>clip.start&&it.source<clip.end}+SpeedPoint(clip.end,original.speedAt(clip.end))).distinctBy{it.source}
        else (0..4).map { SpeedPoint(clip.start+(clip.end-clip.start)*it/4,clip.speed) }) }
    var modified by remember(clip){mutableStateOf(false)}
    var easing by remember(clip) { mutableStateOf(original?.easing?:"smooth") }
    var constant by remember(clip) { mutableStateOf(original==null) }
    var rate by remember(clip) { mutableFloatStateOf(clip.speed.toFloat().coerceIn(.1f,10f)) }
    var selected by remember { mutableIntStateOf(0) }
    val edited=if(!modified)clip else clip.copy(speed=rate.toDouble(),speedCurve=if(constant)null else ClipSpeedCurve(points,easing).normalized())
    var review by remember { mutableStateOf<EditClip?>(null) }
    val accent=MaterialTheme.colorScheme.primary
    val secondary=MaterialTheme.colorScheme.onSurfaceVariant
    fun preset(values:List<Double>){points=values.mapIndexed { i,v->SpeedPoint(clip.start+(clip.end-clip.start)*i/(values.size-1),v) };constant=false;selected=0;modified=true}
    AndroidEditorWorkspace(onDismissRequest=dismiss,title={Text(stringResource(R.string.advanced_speed_curve))},text={
        Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            val preview=review
            if(preview!=null){
                val model=remember(preview){project.copy(clips=listOf(preview),audio=emptyList(),overlays=emptyList(),videoLayers=emptyList())}
                ArtworkFrame(model,repository,0.0,Modifier.fillMaxWidth().height(180.dp),{_,_->},onError,showControls=true)
                TextButton(onClick={review=null}){Text(stringResource(R.string.advanced_back_to_edit))}
            } else Column(Modifier.weight(1f).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)){
                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                    FilterChip(constant,{constant=true;modified=true},{Text(stringResource(R.string.tool_order_speed))})
                    FilterChip(!constant,{constant=false;modified=true},{Text(stringResource(R.string.advanced_speed_curve))})
                }
                if(constant){
                    Text(String.format(Locale.US,"%.2f×",rate))
                    Slider(rate,{rate=it;modified=true},valueRange=.1f..10f)
                    Row(Modifier.horizontalScroll(rememberScrollState())) { listOf(.1f,.15f,.25f,.5f,1f,2f,5f,10f).forEach { v -> FilterChip(kotlin.math.abs(rate-v)<.001f,{rate=v;modified=true},{Text(String.format(Locale.US,"%.2f×",v))}) } }
                }else{
                    Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                        listOf(R.string.advanced_speed_rise to listOf(.5, .75,1.0,2.0,3.0),
                            R.string.advanced_speed_fall to listOf(3.0,2.0,1.0,.75,.5),
                            R.string.advanced_speed_pulse to listOf(1.0,.5,3.0,.5,1.0),
                            R.string.advanced_speed_reset to listOf(1.0,1.0,1.0,1.0,1.0)).forEach { (label,values)-> TextButton(onClick={preset(values)}){Text(stringResource(label))} }
                    }
                    val curve=ClipSpeedCurve(points,easing)
                    Canvas(Modifier.fillMaxWidth().height(125.dp)){
                        fun y(v:Double)=size.height*(1f-((kotlin.math.ln(v/.1)/kotlin.math.ln(100.0)).toFloat().coerceIn(0f,1f)))
                        drawLine(secondary,Offset(0f,y(1.0)),Offset(size.width,y(1.0)),1f)
                        for(i in 0 until 100){
                            fun p(n:Int)=Offset(size.width*n/100f,y(curve.speedAt(clip.start+(clip.end-clip.start)*n/100)))
                            drawLine(accent,p(i),p(i+1),3f)
                        }
                        points.forEachIndexed { i,point-> drawCircle(if(i==selected)accent else secondary,5.dp.toPx(),Offset((size.width*(point.source-clip.start)/(clip.end-clip.start)).toFloat(),y(point.speed))) }
                    }
                    Row(Modifier.horizontalScroll(rememberScrollState())){
                        points.forEachIndexed { i,point->FilterChip(selected==i,{selected=i},{Text(String.format(Locale.US,"%.2f s",point.source-clip.start))}) }
                    }
                    val point=points[selected.coerceIn(0,points.lastIndex)]
                    Text(String.format(Locale.US,"%.2f×",point.speed))
                    Slider(point.speed.toFloat(),{value->modified=true;points=points.mapIndexed { i,p->if(i==selected)p.copy(speed=value.toDouble())else p }},valueRange=.1f..10f)
                    Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                        TextButton(enabled=points.size<32 && points.zipWithNext().any{(a,b)->b.source-a.source>.1},onClick={
                            val pair=points.zipWithNext().maxByOrNull{(a,b)->b.source-a.source}
                            if(pair!=null){
                                val at=(pair.first.source+pair.second.source)/2
                                val p=SpeedPoint(at,curve.speedAt(at));points=(points+p).sortedBy{it.source};selected=points.indexOf(p);modified=true
                            }
                        }){Text(stringResource(R.string.parity_key_add))}
                        TextButton(enabled=selected in 1 until points.lastIndex,onClick={
                            points=points.filterIndexed{i,_->i!=selected};selected=(selected-1).coerceAtLeast(0);modified=true
                        }){Text(stringResource(R.string.parity_key_remove))}
                    }
                    if(selected in 1 until points.lastIndex){
                        val lo=points[selected-1].source+.01;val hi=points[selected+1].source-.01
                        if(hi>lo)Slider(point.source.toFloat().coerceIn(lo.toFloat(),hi.toFloat()),{v->
                            points=points.mapIndexed{i,p->if(i==selected)p.copy(source=v.toDouble())else p};modified=true
                        },valueRange=lo.toFloat()..hi.toFloat())
                    }
                    Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                        FilterChip(easing=="linear",{easing="linear";modified=true},{Text(stringResource(R.string.advanced_speed_linear))})
                        FilterChip(easing=="smooth",{easing="smooth";modified=true},{Text(stringResource(R.string.advanced_speed_smooth))})
                    }
                }
                Text(stringResource(R.string.advanced_duration,clip.duration,edited.duration))
                Text(stringResource(R.string.advanced_speed_notice),style=MaterialTheme.typography.bodySmall)
                Button(onClick={review=edited},modifier=Modifier.fillMaxWidth()){Text(stringResource(R.string.android_shared_ui_050))}
            }
        }
    },confirmButton={TextButton(enabled=edited.duration>=.05,onClick={save(edited)}){Text(stringResource(R.string.parity_apply))}},
    dismissButton={TextButton(onClick=dismiss){Text(stringResource(R.string.parity_close))}})
}
