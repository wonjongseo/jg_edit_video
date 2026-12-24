package com.jongseowon.frameeditor.media

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import com.jongseowon.frameeditor.model.DrawingDocument

/** One vector renderer for interactive drawing, normal preview and export. */
object DrawingArtworkRenderer {
    fun bounds(doc:DrawingDocument,width:Int,height:Int):RectF {
        var left=width.toFloat();var top=height.toFloat();var right=0f;var bottom=0f
        doc.strokes.forEach { s ->
            val margin=s.width*minOf(width,height)*(if(s.tool=="neon")1.8f else .8f)
            s.points.forEach { p -> left=minOf(left,p.x*width-margin);right=maxOf(right,p.x*width+margin);top=minOf(top,p.y*height-margin);bottom=maxOf(bottom,p.y*height+margin) }
        }
        return if(right>left && bottom>top)RectF(left.coerceAtLeast(0f)-width/2f,top.coerceAtLeast(0f)-height/2f,
            right.coerceAtMost(width.toFloat())-width/2f,bottom.coerceAtMost(height.toFloat())-height/2f)else RectF(0f,0f,0f,0f)
    }
    fun draw(canvas:Canvas,doc:DrawingDocument,width:Int,height:Int,alpha:Float=1f) {
        if(width<=0||height<=0)return
        val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeJoin=Paint.Join.ROUND;strokeCap=Paint.Cap.ROUND;style=Paint.Style.STROKE }
        for(s in doc.strokes) {
            if(s.points.isEmpty())continue
            val path=Path().apply {
                moveTo(s.points.first().x*width,s.points.first().y*height)
                s.points.drop(1).forEach { lineTo(it.x*width,it.y*height) }
            }
            val base=(s.width*minOf(width,height)).coerceAtLeast(1f)
            fun pass(color:Int,w:Float,opacity:Float) {
                paint.color=color;paint.alpha=(Color.alpha(color)*alpha*s.opacity*opacity).toInt().coerceIn(0,255)
                paint.strokeWidth=w
                if(s.points.size==1) {
                    paint.style=Paint.Style.FILL;canvas.drawCircle(s.points[0].x*width,s.points[0].y*height,w/2,paint);paint.style=Paint.Style.STROKE
                } else canvas.drawPath(path,paint)
            }
            when(s.tool) {
                "neon" -> { pass(s.color.toInt(),base*3f,.13f);pass(s.color.toInt(),base*1.8f,.35f);pass(s.color.toInt(),base,1f);pass(Color.WHITE,base*.35f,.95f) }
                "highlighter" -> pass(s.color.toInt(),base*1.6f,.42f)
                "brush" -> { pass(s.color.toInt(),base*1.4f,.24f);pass(s.color.toInt(),base,.9f) }
                else -> pass(s.color.toInt(),base,1f)
            }
        }
    }
}
