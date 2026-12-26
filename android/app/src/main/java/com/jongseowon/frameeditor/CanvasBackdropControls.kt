package com.jongseowon.frameeditor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.model.CanvasBackdrop

@Composable
internal fun CanvasBackdropControls(value:CanvasBackdrop?,busy:Boolean,change:(CanvasBackdrop?)->Unit,pickImage:()->Unit){
    val backdrop=value?:CanvasBackdrop("solid")
    var tab by remember{mutableStateOf(value?.mode?:"solid")}
    Text(stringResource(R.string.parity15_canvas_background),style=MaterialTheme.typography.titleSmall)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){
        val tabs=listOf("solid" to R.string.parity15_canvas_solid,"gradient" to R.string.parity15_background_gradient,
            "blur" to R.string.frame_text_blur,"pattern" to R.string.parity15_canvas_pattern,"image" to R.string.parity15_canvas_image)
        tabs.forEach{(id,label)->
            FilterChip(tab==id,{tab=id;if(id=="blur"&&value?.mode!="blur")change(CanvasBackdrop("blur"))},{Text(stringResource(label))},enabled=!busy)
        }
    }
    fun hex(color:Long)="#"+(color and 0xFFFFFFL).toString(16).uppercase().padStart(6,'0')
    fun color(text:String)=text.trim().removePrefix("#").takeIf{it.matches(Regex("[0-9A-Fa-f]{6}"))}?.toLongOrNull(16)?.or(0xFF000000L)
    @Composable fun swatch(color:Long,selected:Boolean,action:()->Unit){
        Box(Modifier.size(40.dp).background(Color(color),RoundedCornerShape(6.dp))
            .border(if(selected)3.dp else 1.dp,if(selected)MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline,RoundedCornerShape(6.dp))
            .semantics{contentDescription=hex(color)}.clickable(enabled=!busy,onClick=action))
    }
    @Composable fun hexInput(initial:Long,apply:(Long)->Unit){
        var text by remember(initial){mutableStateOf(hex(initial))}
        val valid=color(text)
        Row(verticalAlignment=Alignment.CenterVertically){
            OutlinedTextField(text,{text=it.take(7)},Modifier.weight(1f),singleLine=true,label={Text("#RRGGBB")},enabled=!busy)
            TextButton(enabled=valid!=null&&!busy,onClick={valid?.let(apply)}){Text(stringResource(R.string.parity_apply))}
        }
    }
    when(tab){
        "solid"->{
            CanvasBackdrop.solidColors.chunked(6).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                row.forEach{c->swatch(c,backdrop.mode=="solid"&&backdrop.first==c){change(CanvasBackdrop("solid",c))}}
            }}
            hexInput(backdrop.first){change(CanvasBackdrop("solid",it))}
        }
        "gradient"->{
            CanvasBackdrop.gradients.chunked(4).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                row.forEach{(a,b)->Box(Modifier.weight(1f).height(44.dp).background(Brush.horizontalGradient(listOf(Color(a),Color(b))),RoundedCornerShape(6.dp))
                    .border(if(value?.mode=="gradient"&&value.first==a&&value.second==b)3.dp else 1.dp,MaterialTheme.colorScheme.outline,RoundedCornerShape(6.dp))
                    .semantics{contentDescription=hex(a)+" → "+hex(b)}.clickable(enabled=!busy){change(CanvasBackdrop("gradient",a,b,315f))})}
                repeat(4-row.size){Spacer(Modifier.weight(1f))}
            }}
            val gradient=backdrop.takeIf{it.mode=="gradient"}?:CanvasBackdrop("gradient",CanvasBackdrop.gradients.first().first,CanvasBackdrop.gradients.first().second,315f)
            hexInput(gradient.first){change(gradient.copy(first=it))}
            hexInput(gradient.second){change(gradient.copy(second=it))}
            var angle by remember(gradient.angle){mutableFloatStateOf(gradient.angle)}
            Text(angle.toInt().toString()+"°")
            Slider(angle,{angle=it},valueRange=0f..360f,onValueChangeFinished={change(gradient.copy(angle=angle))},enabled=!busy)
        }
        "blur"->{
            var strength by remember(backdrop.strength){mutableFloatStateOf(backdrop.strength)}
            Text((strength*100).toInt().toString()+"%")
            Slider(strength,{strength=it},onValueChangeFinished={change(CanvasBackdrop("blur",strength=strength))},enabled=!busy)
        }
        "pattern"->{
            val labels=listOf(R.string.parity15_pattern_grid,R.string.parity15_pattern_stripes,R.string.parity15_pattern_checker,R.string.parity15_pattern_dots,R.string.parity15_pattern_paper,R.string.parity15_pattern_darkgrid)
            CanvasBackdrop.patterns.keys.toList().chunked(2).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                row.forEach{id->FilterChip(backdrop.mode=="pattern"&&backdrop.pattern==id,{change(CanvasBackdrop("pattern",pattern=id))},{Text(stringResource(labels[CanvasBackdrop.patterns.keys.indexOf(id)]))},enabled=!busy,modifier=Modifier.weight(1f))}
            }}
        }
        "image"->{
            TextButton(enabled=!busy,onClick=pickImage,modifier=Modifier.testTag("canvas-background-image")){Text(stringResource(R.string.parity15_canvas_image)+(if(value?.mode=="image")" ✓"else ""))}
            if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
        }
    }
    TextButton(enabled=!busy,onClick={tab="solid";change(null)},modifier=Modifier.testTag("canvas-background-reset")){Text(stringResource(R.string.android_shared_ui_034))}
}
