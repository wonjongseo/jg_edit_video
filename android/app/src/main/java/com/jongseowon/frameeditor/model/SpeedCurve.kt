package com.jongseowon.frameeditor.model

import kotlin.math.*

data class SpeedPoint(val source:Double,val speed:Double)
/** Source-time points survive trimming and splitting. Midpoint steps are shared by renderer and time index. */
data class ClipSpeedCurve(val points:List<SpeedPoint>,val easing:String="linear") {
    fun normalized():ClipSpeedCurve=copy(points=points.filter { it.source.isFinite()&&it.speed.isFinite()&&it.source>=0 }
        .distinctBy { it.source }.sortedBy { it.source }.take(32).map { it.copy(speed=it.speed.coerceIn(.25,10.0)) },
        easing=if(easing=="smooth")"smooth" else "linear")
    fun speedAt(source:Double):Double {
        val p=points
        if(p.isEmpty())return 1.0
        if(source<=p.first().source)return p.first().speed
        val next=p.indexOfFirst { it.source>source }
        if(next<0)return p.last().speed
        val a=p[next-1];val b=p[next];val raw=((source-a.source)/(b.source-a.source)).coerceIn(0.0,1.0)
        val t=if(easing=="smooth")raw*raw*(3-2*raw)else raw
        return a.speed+(b.speed-a.speed)*t
    }
}
data class SpeedSection(val sourceStart:Double,val sourceEnd:Double,val rate:Double,val localStart:Double) {
    val localEnd get()=localStart+(sourceEnd-sourceStart)/rate
}
class ClipTimeMap(start:Double,end:Double,speed:Double,curve:ClipSpeedCurve?) {
    private val from=start
    private val to=maxOf(start,end)
    private val default=speed.takeIf { it.isFinite() }?.coerceIn(.25,10.0)?:1.0
    val sections:List<SpeedSection>
    init {
        val c=curve?.normalized()?.takeIf { it.points.size>=2 }
        val boundaries=mutableListOf(from,to)
        c?.points?.zipWithNext()?.forEach { (a,b) ->
            val count=ceil((b.source-a.source)/.10).toInt().coerceIn(1,64)
            for(i in 0..count) {
                val t=a.source+(b.source-a.source)*i/count
                if(t>from&&t<to)boundaries.add(t)
            }
        }
        // Determine rate on the original sampling grid, even when a trim intersects a section.
        val full=c?.points?.zipWithNext()?.flatMap { (a,b) ->
            val n=ceil((b.source-a.source)/.10).toInt().coerceIn(1,64)
            (0..n).map { a.source+(b.source-a.source)*it/n }
        }?.distinct()?.sorted().orEmpty()
        var local=0.0
        sections=boundaries.distinct().sorted().zipWithNext().map { (a,b) ->
            val mid=(a+b)/2
            val left=full.lastOrNull { it<=mid };val right=full.firstOrNull { it>mid }
            val sample=if(left!=null&&right!=null)(left+right)/2 else mid
            val rate=(c?.speedAt(sample)?:default).toFloat().toDouble()
            SpeedSection(a,b,rate,local).also { local=it.localEnd }
        }
    }
    val duration get()=sections.lastOrNull()?.localEnd?:0.0
    private fun sourceSection(source:Double)=sections.lastOrNull { it.sourceStart<=source }?:sections.firstOrNull()
    fun rateAt(source:Double):Double=sourceSection(source)?.rate?:default
    fun nextSourceChange(source:Double):Double?=sections.firstOrNull { it.sourceStart>source+1e-7 }?.sourceStart
    fun localAt(source:Double):Double {
        val s=source.coerceIn(from,to);val part=sourceSection(s)?:return 0.0
        return (part.localStart+(s-part.sourceStart)/part.rate).coerceIn(0.0,duration)
    }
    fun sourceAt(local:Double):Double {
        val t=local.coerceIn(0.0,duration)
        val part=sections.lastOrNull { it.localStart<=t }?:return from
        return (part.sourceStart+(t-part.localStart)*part.rate).coerceIn(from,to)
    }
}
