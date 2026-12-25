package com.jongseowon.frameeditor.model

import kotlin.math.*

data class PersonCutout(val threshold:Float=.5f,val feather:Float=.12f)

data class ChromaSettings(val color:Long=0xFF00FF00,val tolerance:Float=.28f,val softness:Float=.12f,val spill:Float=.5f){
    fun normalized()=copy(tolerance=tolerance.takeIf{it.isFinite()}?.coerceIn(.01f,1f)?:.28f,
        softness=softness.takeIf{it.isFinite()}?.coerceIn(.001f,.5f)?:.12f,spill=spill.takeIf{it.isFinite()}?.coerceIn(0f,1f)?:.5f)
}
data class StabilizationPoint(val sourceTime:Double,val x:Float,val y:Float)
data class StabilizationSettings(val points:List<StabilizationPoint>,val strength:Float=1f,val zoom:Float=1.12f){
    fun offset(source:Double):Pair<Float,Float>{
        if(points.isEmpty())return 0f to 0f
        var lo=0;var hi=points.size
        while(lo<hi){val mid=(lo+hi)/2;if(points[mid].sourceTime<=source)lo=mid+1 else hi=mid}
        val a=points[(lo-1).coerceAtLeast(0)];val b=points[lo.coerceAtMost(points.lastIndex)]
        val f=if(a.sourceTime==b.sourceTime)0f else ((source-a.sourceTime)/(b.sourceTime-a.sourceTime)).toFloat().coerceIn(0f,1f)
        val scale=strength.coerceIn(0f,1f)
        return (a.x+(b.x-a.x)*f)*scale to (a.y+(b.y-a.y)*f)*scale
    }
}
/** Centered moving-average camera path. Offsets are NDC translations, not an animation preset. */
internal fun stabilizationFromMotion(times:List<Double>,steps:List<Pair<Float,Float>>,window:Int=5):StabilizationSettings{
    require(times.isNotEmpty()&&times.size==steps.size&&times.zipWithNext().all{it.first<it.second})
    var x=0f;var y=0f
    val path=steps.map{(dx,dy)->x+=dx;y+=dy;x to y}
    val points=path.mapIndexed{i,p->
        val segment=path.subList(maxOf(0,i-window),minOf(path.size,i+window+1))
        val smoothX=segment.map{it.first}.average().toFloat()
        val smoothY=segment.map{it.second}.average().toFloat()
        StabilizationPoint(times[i],(2*(smoothX-p.first)).coerceIn(-.25f,.25f),(-2*(smoothY-p.second)).coerceIn(-.25f,.25f))
    }
    val zoom=(1f+points.maxOf{max(abs(it.x),abs(it.y))}+.025f).coerceIn(1.025f,1.3f)
    return StabilizationSettings(points,1f,zoom)
}
