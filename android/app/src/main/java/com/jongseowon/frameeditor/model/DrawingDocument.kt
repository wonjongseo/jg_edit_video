package com.jongseowon.frameeditor.model

import kotlin.math.*

data class DrawingPoint(val x:Float,val y:Float)
data class DrawingStroke(val tool:String,val color:Long,val width:Float,val opacity:Float,val points:List<DrawingPoint>)
data class DrawingDocument(val strokes:List<DrawingStroke> = emptyList()) {
    val pointCount get()=strokes.sumOf { it.points.size }
    fun append(stroke:DrawingStroke):DrawingDocument {
        if(strokes.size>=256 || pointCount+stroke.points.size>50000 || stroke.points.isEmpty())return this
        return copy(strokes=strokes+stroke)
    }
    fun erase(point:DrawingPoint,aspect:Float):DrawingDocument {
        val sx=max(1f,aspect);val sy=max(1f,1f/aspect)
        fun distance(a:DrawingPoint,b:DrawingPoint):Float {
            val ax=(a.x-point.x)*sx;val ay=(a.y-point.y)*sy
            val dx=(b.x-a.x)*sx;val dy=(b.y-a.y)*sy
            val t=if(dx*dx+dy*dy>0f)(-(ax*dx+ay*dy)/(dx*dx+dy*dy)).coerceIn(0f,1f)else 0f
            return sqrt((ax+t*dx)*(ax+t*dx)+(ay+t*dy)*(ay+t*dy))
        }
        val index=strokes.indexOfLast { stroke ->
            val p=stroke.points
            p.isNotEmpty() && (if(p.size==1)distance(p[0],p[0])<max(.025f,stroke.width/2) else p.zipWithNext().any { (a,b)->distance(a,b)<max(.025f,stroke.width/2) })
        }
        return if(index<0)this else copy(strokes=strokes.filterIndexed { i,_->i!=index })
    }
}
