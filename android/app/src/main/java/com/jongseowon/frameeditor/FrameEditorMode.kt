package com.jongseowon.frameeditor

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

/** A mode replaces content in the editor's own window, not a second Activity/Dialog. */
internal enum class EditorModePlacement { TOOLBAR, SHARED_PREVIEW, OWN_PREVIEW, MODAL }
internal fun editorModePlacement(route:String?):EditorModePlacement=when(route){
    "텍스트 추가","PIP 추가","영상 더보기"->EditorModePlacement.TOOLBAR
    "오디오","오디오 편집","원본 오디오","내장 음원","효과음 목록","즐겨찾기 목록","음성 생성","스티커","내장 스티커","PIP 레이아웃"->EditorModePlacement.SHARED_PREVIEW
    "PIP","비율","크기","회전","위치","배율","자르기","불투명도","크로마키","배경 제거","효과","필터","모자이크","음량","애니메이션","화면전환","마스크","Pan & Zoom","키프레임"->EditorModePlacement.OWN_PREVIEW
    else->EditorModePlacement.MODAL
}
internal data class InlineEditorMode(val placement:EditorModePlacement,val route:String,
    val preview:(@Composable (Modifier)->Unit)?=null)
internal val LocalInlineEditorMode=compositionLocalOf<InlineEditorMode?>{null}

@Composable
internal fun FrameEditorSplit(modeKey:String,preview:@Composable (Modifier)->Unit,panel:@Composable (Modifier)->Unit,
                              modifier:Modifier=Modifier.fillMaxSize(),initialPanelFraction:Float=.65f){
    BoxWithConstraints(modifier.testTag("frame-editor-mode-"+modeKey)){
        val wide=maxWidth>maxHeight&&maxWidth>=560.dp
        var portrait by rememberSaveable(modeKey){mutableFloatStateOf(initialPanelFraction)}
        var landscape by rememberSaveable(modeKey){mutableFloatStateOf(.55f)}
        val fraction=(if(wide)landscape else portrait).coerceIn(.26f,.80f)
        val extent=if(wide)constraints.maxWidth else constraints.maxHeight
        val handle:@Composable ()->Unit={
            val latest=rememberUpdatedState<(Float)->Unit>({delta->
                val change=delta/extent.coerceAtLeast(1)
                if(wide)landscape=(landscape-change).coerceIn(.26f,.80f)
                else portrait=(portrait-change).coerceIn(.26f,.80f)
            })
            Box((if(wide)Modifier.width(12.dp).fillMaxHeight()else Modifier.height(12.dp).fillMaxWidth())
                .background(MaterialTheme.colorScheme.surface)
                .testTag("editor-mode-resize")
                .pointerInput(wide){detectDragGestures{event,amount->event.consume();latest.value(if(wide)amount.x else amount.y)}},
                contentAlignment=Alignment.Center){
                Box((if(wide)Modifier.width(3.dp).height(32.dp)else Modifier.width(32.dp).height(3.dp))
                    .background(MaterialTheme.colorScheme.onSurfaceVariant,RoundedCornerShape(3.dp)))
            }
        }
        if(wide)Row(Modifier.fillMaxSize()){
            preview(Modifier.weight(1-fraction).fillMaxHeight());handle();panel(Modifier.weight(fraction).fillMaxHeight())
        }else Column(Modifier.fillMaxSize()){
            preview(Modifier.weight(1-fraction).fillMaxWidth());handle();panel(Modifier.weight(fraction).fillMaxWidth())
        }
    }
}
