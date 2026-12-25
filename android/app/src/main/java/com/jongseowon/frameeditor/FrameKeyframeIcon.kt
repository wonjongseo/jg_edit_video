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
