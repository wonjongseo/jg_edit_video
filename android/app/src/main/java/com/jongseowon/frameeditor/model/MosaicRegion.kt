package com.jongseowon.frameeditor.model

import java.util.UUID
import kotlin.math.abs

/** Source UV coordinates (top-left origin), source time, no dependency on canvas aspect. */
data class MosaicBox(val x: Float = .5f, val y: Float = .5f, val width: Float = .4f, val height: Float = .4f) {
    fun normalized(): MosaicBox {
        fun safe(v: Float, fallback: Float) = if(v.isFinite()) v else fallback
        val w = safe(width,.4f).coerceIn(.05f,1f)
        val h = safe(height,.4f).coerceIn(.05f,1f)
        return MosaicBox(safe(x,.5f).coerceIn(w/2,1-w/2),safe(y,.5f).coerceIn(h/2,1-h/2),w,h)
    }
}
data class MosaicRegionKey(val time: Double, val box: MosaicBox)
data class MosaicRegion(
    val id: String = UUID.randomUUID().toString(),
    val start: Double, val end: Double,
    val box: MosaicBox = MosaicBox(),
    val keys: List<MosaicRegionKey> = emptyList(),
    val strength: Float = .9f, val ellipse: Boolean = true,
) {
    fun activeAt(time: Double) = time.isFinite() && time >= start && time <= end && strength.isFinite() && strength > 0
    fun withKey(time: Double, value: MosaicBox): MosaicRegion {
        if(!time.isFinite() || time !in start..end) return this
        return copy(keys=(keys.filterNot { abs(it.time-time)<.001 }+MosaicRegionKey(time,value.normalized())).sortedBy { it.time })
    }
    fun evaluator() = MosaicRegionEvaluator(box,keys)
}
class MosaicRegionEvaluator(private val fallback: MosaicBox, keys: List<MosaicRegionKey>) {
    private val sorted = keys.filter { it.time.isFinite() }.distinctBy { it.time }.sortedBy { it.time }
    fun boxAt(time: Double): MosaicBox {
        if(sorted.isEmpty() || !time.isFinite()) return fallback.normalized()
        val index = sorted.binarySearchBy(time) { it.time }
        if(index>=0) return sorted[index].box.normalized()
        val next = -index-1
        if(next==0) return sorted.first().box.normalized()
        if(next==sorted.size) return sorted.last().box.normalized()
        val a=sorted[next-1]; val b=sorted[next]
        val t=((time-a.time)/(b.time-a.time)).toFloat().coerceIn(0f,1f)
        val x=a.box.normalized();val y=b.box.normalized()
        fun lerp(a:Float,b:Float)=a+(b-a)*t
        return MosaicBox(lerp(x.x,y.x),lerp(x.y,y.y),lerp(x.width,y.width),lerp(x.height,y.height)).normalized()
    }
}
