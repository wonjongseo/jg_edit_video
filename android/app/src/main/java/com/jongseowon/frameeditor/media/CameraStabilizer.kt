package com.jongseowon.frameeditor.media

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File
import kotlin.math.*

/** Low-resolution translational camera-motion analysis. Rejects ambiguous/scene-cut matches.
 * This is not optical-flow or gyro stabilization. */
internal object CameraStabilizer {
    private fun gray(r:MediaMetadataRetriever,t:Double):GrayFrame{
        val w=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()?:160
        val h=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()?:90
        val scale=minOf(1.0,160.0/maxOf(1,w,h))
        val b=requireNotNull(if(Build.VERSION.SDK_INT>=27)r.getScaledFrameAtTime((t*1e6).toLong(),MediaMetadataRetriever.OPTION_CLOSEST,
            maxOf(2,(w*scale).toInt()),maxOf(2,(h*scale).toInt()))else r.getFrameAtTime((t*1e6).toLong(),MediaMetadataRetriever.OPTION_CLOSEST))
        val small=Bitmap.createScaledBitmap(b,160,90,true)
        try{
            val pixels=IntArray(160*90);small.getPixels(pixels,0,160,0,0,160,90)
            return GrayFrame(160,90,FloatArray(pixels.size){i->val c=pixels[i];(.299f*((c shr 16) and 255)+.587f*((c shr 8) and 255)+.114f*(c and 255))/255f})
        }finally{if(small!==b)small.recycle();b.recycle()}
    }
    /** Robust median of local patch translations; reject low texture, moving subjects and cuts. */
    internal fun translation(a:GrayFrame,b:GrayFrame):Pair<Float,Float>?{
        if(a.width!=b.width||a.height!=b.height)return null
        val hits=mutableListOf<Pair<Int,Int>>()
        for(cy in listOf(a.height/4,a.height/2,a.height*3/4))for(cx in listOf(a.width/4,a.width/2,a.width*3/4)){
            val samples=mutableListOf<Triple<Int,Int,Float>>()
            var sum=0f;var square=0f;var count=0
            for(y in -6..6 step 2)for(x in -6..6 step 2){val v=a.sample((cx+x).toFloat(),(cy+y).toFloat());sum+=v;square+=v*v;count++}
            if(square/count-(sum/count)*(sum/count)<.004f)continue
            for(dy in -6..6)for(dx in -8..8){
                var diff=0f
                for(y in -6..6 step 2)for(x in -6..6 step 2)diff+=abs(a.sample((cx+x).toFloat(),(cy+y).toFloat())-b.sample((cx+x+dx).toFloat(),(cy+y+dy).toFloat()))
                samples.add(Triple(dx,dy,diff/count))
            }
            val best=samples.minByOrNull{it.third}?:continue
            val rival=samples.filter{abs(it.first-best.first)>2||abs(it.second-best.second)>2}.minOfOrNull{it.third}?:1f
            if(best.third<.12f&&rival-best.third>.012f)hits.add(best.first to best.second)
        }
        if(hits.size<3)return null
        val dx=hits.map{it.first}.sorted()[hits.size/2]
        val dy=hits.map{it.second}.sorted()[hits.size/2]
        if(hits.count{abs(it.first-dx)<=2&&abs(it.second-dy)<=2}<3)return null
        return dx.toFloat()/a.width to dy.toFloat()/a.height
    }
    suspend fun analyze(file:File,clip:EditClip,progress:suspend(Float)->Unit):StabilizationSettings{
        require(!clip.isImage&&clip.end>clip.start&&clip.end-clip.start<=120.0)
        val r=MediaMetadataRetriever()
        try{
            r.setDataSource(file.absolutePath)
            val end=(clip.end-.001).coerceAtLeast(clip.start)
            val count=ceil((end-clip.start)*10).toInt().coerceAtLeast(1)+1
            val times=(0 until count).map{clip.start+(end-clip.start)*it/(count-1)}
            val steps=mutableListOf(0f to 0f);var last=gray(r,times.first());var matches=0
            for(i in 1 until count){
                currentCoroutineContext().ensureActive()
                val next=gray(r,times[i])
                val estimate=translation(last,next)
                if(estimate!=null)matches++
                steps.add(estimate?: (0f to 0f));last=next
                if(i%4==0)progress(i.toFloat()/count)
            }
            require(matches>=maxOf(1,(count-1)/2)){"Insufficient reliable camera motion"}
            progress(1f);return stabilizationFromMotion(times,steps)
        }finally{r.release()}
    }
}
