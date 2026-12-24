package com.jongseowon.frameeditor.media

import android.graphics.Bitmap
import android.graphics.PointF
import android.media.FaceDetector
import android.media.MediaMetadataRetriever
import android.os.Build
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File
import kotlin.math.*

data class SubjectTrackResult(val keys:List<MosaicRegionKey>,val complete:Boolean) {
    /** Never interpolate across untracked intervals. A partial track explicitly stops at its boundary. */
    fun applyTo(region:MosaicRegion)=region.copy(start=keys.first().time,end=keys.last().time,box=keys.first().box,keys=keys)
}
internal data class GrayFrame(val width:Int,val height:Int,val values:FloatArray) {
    fun sample(x:Float,y:Float):Float {
        val a=x.coerceIn(0f,(width-1).toFloat());val b=y.coerceIn(0f,(height-1).toFloat())
        val i=a.toInt();val j=b.toInt();val ni=minOf(i+1,width-1);val nj=minOf(j+1,height-1)
        val dx=a-i;val dy=b-j
        return (values[j*width+i]*(1-dx)+values[j*width+ni]*dx)*(1-dy)+(values[nj*width+i]*(1-dx)+values[nj*width+ni]*dx)*dy
    }
}
/** Bounded normalized-correlation tracker; stop instead of silently guessing through an occlusion. */
internal object SubjectMatcher {
    private const val SIDE=10
    fun patch(frame:GrayFrame,box:MosaicBox,out:FloatArray):Boolean {
        var sum=0f
        for(y in 0 until SIDE)for(x in 0 until SIDE) {
            val u=(box.x+box.width*((x+.5f)/SIDE-.5f))*frame.width
            val v=(box.y+box.height*((y+.5f)/SIDE-.5f))*frame.height
            val value=frame.sample(u,v);out[y*SIDE+x]=value;sum+=value
        }
        val mean=sum/out.size;var energy=0f
        for(i in out.indices){out[i]-=mean;energy+=out[i]*out[i]}
        if(energy<.008f*out.size)return false
        val scale=sqrt(energy)
        for(i in out.indices)out[i]/=scale
        return true
    }
    fun template(frame:GrayFrame,box:MosaicBox):FloatArray?=FloatArray(SIDE*SIDE).takeIf{patch(frame,box,it)}
    fun match(frame:GrayFrame,previous:MosaicBox,template:FloatArray):MosaicBox? {
        val sample=FloatArray(SIDE*SIDE)
        var best=-2f;var result=previous
        val candidates=ArrayList<Pair<MosaicBox,Float>>()
        val stepX=max(.012f,3f/frame.width);val stepY=max(.012f,3f/frame.height)
        val radiusX=max(.07f,previous.width*.55f);val radiusY=max(.07f,previous.height*.55f)
        val nx=minOf(14,ceil(radiusX/stepX).toInt());val ny=minOf(14,ceil(radiusY/stepY).toInt())
        for(scale in listOf(.92f,1f,1.08f))for(y in -ny..ny)for(x in -nx..nx) {
            val b=MosaicBox(previous.x+x*stepX,previous.y+y*stepY,previous.width*scale,previous.height*scale).normalized()
            if(!patch(frame,b,sample))continue
            var score=0f;for(i in sample.indices)score+=sample[i]*template[i]
            candidates.add(b to score)
            if(score>best){best=score;result=b}
        }
        val rival=candidates.asSequence().filter{(b,_)->abs(b.x-result.x)>result.width*.45f||abs(b.y-result.y)>result.height*.45f}.maxOfOrNull{it.second}?:-1f
        return result.takeIf{best>=.72f && best-rival>=.035f}
    }
}
internal object SubjectTracker {
    private fun frame(r:MediaMetadataRetriever,time:Double):Bitmap {
        val timestamp=(time.coerceAtLeast(0.0)*1_000_000).toLong()
        val width=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()?:320
        val height=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()?:180
        val rotation=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()?:0
        val rotated=rotation%180!=0
        val w0=if(rotated)height else width;val h0=if(rotated)width else height
        val factor=minOf(1.0,320.0/maxOf(1,w0,h0))
        val source=requireNotNull(if(Build.VERSION.SDK_INT>=27)r.getScaledFrameAtTime(timestamp,MediaMetadataRetriever.OPTION_CLOSEST,
            maxOf(2,(w0*factor).toInt()),maxOf(2,(h0*factor).toInt())) else r.getFrameAtTime(timestamp,MediaMetadataRetriever.OPTION_CLOSEST)){"Cannot decode source frame"}
        val scale=minOf(1.0,320.0/maxOf(source.width,source.height))
        val w=maxOf(2,(source.width*scale).toInt()/2*2);val h=maxOf(2,(source.height*scale).toInt())
        return try { Bitmap.createScaledBitmap(source,w,h,true).let{ if(it===source)source.copy(Bitmap.Config.ARGB_8888,false) else it } } finally { source.recycle() }
    }
    private fun gray(r:MediaMetadataRetriever,time:Double):GrayFrame {
        val b=frame(r,time)
        try{
            val p=IntArray(b.width*b.height);b.getPixels(p,0,b.width,0,0,b.width,b.height)
            return GrayFrame(b.width,b.height,FloatArray(p.size){i-> val c=p[i];(.2126f*((c shr 16) and 255)+.7152f*((c shr 8) and 255)+.0722f*(c and 255))/255f})
        }finally{b.recycle()}
    }
    fun faces(file:File,time:Double):List<MosaicBox> {
        val r=MediaMetadataRetriever()
        try{
            r.setDataSource(file.absolutePath)
            val b=frame(r,time)
            try{
                val rgb=b.copy(Bitmap.Config.RGB_565,false)
                try {
                    val faces=arrayOfNulls<FaceDetector.Face>(8)
                    val count=FaceDetector(rgb.width,rgb.height,8).findFaces(rgb,faces)
                    return faces.take(count).mapNotNull{f->
                        if(f==null||f.confidence()<.5f)null else{
                            val center=PointF();f.getMidPoint(center);val eyes=f.eyesDistance()
                            MosaicBox(center.x/rgb.width,(center.y+eyes*.35f)/rgb.height,eyes*2.65f/rgb.width,eyes*3.3f/rgb.height).normalized()
                        }
                    }.sortedByDescending { it.width*it.height }
                }finally{rgb.recycle()}
            }finally{b.recycle()}
        }finally{r.release()}
    }
    suspend fun track(file:File,start:Double,end:Double,seedTime:Double,seed:MosaicBox,progress:suspend(Float)->Unit):SubjectTrackResult {
        require(start.isFinite()&&end.isFinite()&&end>start&&end-start<=120&&seedTime in start..end)
        val r=MediaMetadataRetriever()
        try{
            r.setDataSource(file.absolutePath)
            val sampleEnd=(end-.001).coerceAtLeast(start)
            val origin=seedTime.coerceIn(start,sampleEnd)
            val initial=seed.normalized()
            val template=SubjectMatcher.template(gray(r,origin),initial)?:return SubjectTrackResult(listOf(MosaicRegionKey(origin,initial)),false)
            val output=mutableListOf(MosaicRegionKey(origin,initial))
            val step=.125
            val total=maxOf(1,ceil((end-start)/step).toInt())
            var done=0
            var complete=true
            for(direction in listOf(-1,1)){
                var last=initial;var time=origin
                val boundary=if(direction<0)start else sampleEnd
                while(abs(boundary-time)>.00001){
                    currentCoroutineContext().ensureActive()
                    val next=if(direction<0)maxOf(boundary,time-step)else minOf(boundary,time+step)
                    val match=SubjectMatcher.match(gray(r,next),last,template)
                    if(match==null){complete=false;break}
                    output.add(MosaicRegionKey(next,match));last=match;time=next
                    if(++done%4==0)progress((done.toFloat()/total).coerceIn(0f,1f))
                }
            }
            progress(1f)
            val sorted=output.sortedBy{it.time}.distinctBy{it.time}.toMutableList()
            if(complete&&sorted.last().time>=sampleEnd-.00001)sorted.add(MosaicRegionKey(end,sorted.last().box))
            return SubjectTrackResult(sorted,complete)
        }finally{r.release()}
    }
}
