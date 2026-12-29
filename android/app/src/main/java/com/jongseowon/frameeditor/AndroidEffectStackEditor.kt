package com.jongseowon.frameeditor

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.model.*
import java.time.Instant

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AndroidEffectStackEditor(clip: EditClip, stack: List<AndroidClipEffect>, timedColor:Boolean=false, change: (List<AndroidClipEffect>) -> Unit) {
    val context = LocalContext.current
    val resources = context.resources
    fun label(kind: String): String {
        val id = resources.getIdentifier("effect_title_"+kind,"string",context.packageName)
        return if(id!=0) resources.getString(id) else kind
    }
    fun categoryLabel(kind: String): String {
        val id=resources.getIdentifier("effect_category_"+kind,"string",context.packageName)
        return if(id!=0) resources.getString(id) else kind
    }
    var category by remember(clip.id,timedColor) { mutableStateOf(if(timedColor)"all" else "film") }
    var query by remember(clip.id) { mutableStateOf("") }
    var selected by remember(clip.id) { mutableStateOf<String?>(null) }
    val scopedStack=if(timedColor)stack.filter{it.kind in AndroidEffectCatalog.timedColorIds}else stack
    val active = scopedStack.firstOrNull { it.id == selected } ?: scopedStack.lastOrNull()
    Text(stringResource(if(timedColor)R.string.timed_color_filters else R.string.parity_effects), style=MaterialTheme.typography.titleSmall)
    OutlinedTextField(value=query,onValueChange={query=it},singleLine=true,
        label={Text(stringResource(R.string.effect_search))},modifier=Modifier.fillMaxWidth())
    Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
        if(!timedColor) AndroidEffectCatalog.categories.forEach { item ->
            FilterChip(selected=category==item,onClick={category=item},label={Text(categoryLabel(item))})
        }
    }
    val visible=AndroidEffectCatalog.entries.filter {
        AndroidEffectCatalog.browsable(it,timedColor) && (if(query.isBlank()) timedColor || it.category==category else label(it.id).contains(query,true)||it.id.contains(query,true))
    }
    visible.forEach { entry ->
        val kind=entry.id
        OutlinedCard(onClick={
            val next=AndroidVideoEffects.toggle(stack,kind,clip.start,clip.end)
            selected=next.lastOrNull { it.kind==kind }?.id
            change(next)
        },modifier=Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth().padding(10.dp),verticalAlignment=Alignment.CenterVertically) {
                Text(label(kind),Modifier.weight(1f))
                Text(if(stack.any { it.kind==kind }) "✓" else "+",color=MaterialTheme.colorScheme.primary)
            }
        }
    }
    Text(stringResource(R.string.parity_applied,scopedStack.size))
    Row(Modifier.horizontalScroll(rememberScrollState())) {
        scopedStack.forEach { entry ->
            val index=AndroidVideoEffects.ids.indexOf(entry.kind)
            if(index>=0) FilterChip(selected=active?.id==entry.id,onClick={selected=entry.id},label={Text(label(entry.kind))})
        }
    }
    if (active != null) {
        fun update(entry: AndroidClipEffect) = change(stack.map { if(it.id==entry.id) entry else it })
        Text(stringResource(R.string.parity_intensity,(active.amount*100).toInt()))
        Slider(value=active.amount,onValueChange={update(active.copy(intensity=it))})
        val duration=clip.duration.toFloat()
        if(duration>.05f) {
            val low=clip.timeMap.localAt(active.sourceStart).toFloat().coerceIn(0f,duration)
            val high=clip.timeMap.localAt(active.sourceEnd).toFloat().coerceIn(low,duration)
            Text(stringResource(R.string.parity_range,low,high))
            RangeSlider(value=low..high,onValueChange={range ->
                if(range.endInclusive-range.start>=.01f) update(active.copy(sourceStart=clip.timeMap.sourceAt(range.start.toDouble()),sourceEnd=clip.timeMap.sourceAt(range.endInclusive.toDouble())))
            },valueRange=0f..duration)
        }
        if(active.kind=="camcorder_vhs") {
            val c=active.camcorder ?: AndroidCamcorderSettings.sample
            fun set(value: AndroidCamcorderSettings)=update(active.copy(camcorder=value))
            listOf(Triple(R.string.parity_rec,c.showREC,{v:Boolean->set(c.copy(showREC=v))}),
                Triple(R.string.parity_viewfinder,c.showFrame,{v:Boolean->set(c.copy(showFrame=v))}),
                Triple(R.string.parity_date,c.showDate,{v:Boolean->set(c.copy(showDate=v))}),
                Triple(R.string.parity_time,c.showTime,{v:Boolean->set(c.copy(showTime=v))})).forEach { (label,value,action) ->
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                    Text(stringResource(label),Modifier.weight(1f)); Switch(value,action)
                }
            }
            val date=Instant.ofEpochMilli(c.timestampMillis).atZone(c.zone)
            if(c.showDate) TextButton(onClick={
                DatePickerDialog(context,{_,year,month,day ->
                    val next=java.time.LocalDate.of(year,month+1,day).atTime(date.toLocalTime()).atZone(c.zone)
                    set(c.copy(timestampMillis=next.toInstant().toEpochMilli()))
                },date.year,date.monthValue-1,date.dayOfMonth).show()
            }) { Text(c.stampLines().last()) }
            if(c.showTime) TextButton(onClick={
                TimePickerDialog(context,{_,hour,minute ->
                    set(c.copy(timestampMillis=date.withHour(hour).withMinute(minute).toInstant().toEpochMilli()))
                },date.hour,date.minute,true).show()
            }) { Text(c.stampLines().first()) }
            Text(stringResource(R.string.parity_noise,(c.noiseAmount*100).toInt()))
            Slider(value=c.noiseAmount,onValueChange={set(c.copy(noise=it))})
        }
        TextButton(onClick={change(stack.filterNot { it.id==active.id });selected=null}) { Text(stringResource(R.string.parity_remove)) }
    }
}
