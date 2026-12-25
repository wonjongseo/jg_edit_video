package com.jongseowon.frameeditor

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** SF Symbols diamond/diamond.fill counterpart, not Material's faceted gemstone. */
@Composable
internal fun FrameKeyframeIcon(filled: Boolean, label: String?, tint: Color, modifier: Modifier = Modifier) {
    Canvas(if (label == null) modifier else modifier.semantics { contentDescription = label }) {
        val r = size.minDimension * .36f
        val x = size.width / 2
        val y = size.height / 2
        val path = Path().apply { moveTo(x,y-r); lineTo(x+r,y); lineTo(x,y+r); lineTo(x-r,y); close() }
        if (filled) drawPath(path,tint) else drawPath(path,tint,style=Stroke(1.8.dp.toPx()))
    }
}

/** Apple WorkspaceKeyframeCurveIcon: endpoints and the cubic between them. */
@Composable
internal fun FrameKeyframeCurveIcon(label:String, tint:Color, modifier:Modifier=Modifier) {
    Canvas(modifier.semantics { contentDescription=label }) {
        val scale=size.minDimension/24f
        val ox=(size.width-24f*scale)/2f
        val oy=(size.height-24f*scale)/2f
        fun x(v:Float)=ox+v*scale
        fun y(v:Float)=oy+v*scale
        val path=Path().apply {
            moveTo(x(6.8f),y(19f))
            cubicTo(x(15f),y(19f),x(9f),y(5f),x(17.2f),y(5f))
        }
        val stroke=Stroke(width=1.7.dp.toPx(),cap=androidx.compose.ui.graphics.StrokeCap.Round)
        drawPath(path,tint,style=stroke)
        drawCircle(tint,2.2f*scale,androidx.compose.ui.geometry.Offset(x(4.5f),y(19f)),style=stroke)
        drawCircle(tint,2.2f*scale,androidx.compose.ui.geometry.Offset(x(19.5f),y(5f)),style=stroke)
    }
}
