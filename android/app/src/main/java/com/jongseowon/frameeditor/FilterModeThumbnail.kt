package com.jongseowon.frameeditor

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as PixelColor
import android.media.MediaMetadataRetriever
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import com.jongseowon.frameeditor.model.*
import java.io.File
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Small source sample for the filter grid; final preview/export retain the shared GPU renderer. */
internal fun loadModeSample(file:File,clip:EditClip,local:Double):Bitmap?=runCatching{
    if(clip.isImage){
        val o=BitmapFactory.Options().apply{inJustDecodeBounds=true}
        BitmapFactory.decodeFile(file.absolutePath,o)
        o.inSampleSize=generateSequence(1){it*2}.first{maxOf(o.outWidth,o.outHeight)/it<=480}
        o.inJustDecodeBounds=false
        BitmapFactory.decodeFile(file.absolutePath,o)
    }else{
        val r=MediaMetadataRetriever()
        try{
            r.setDataSource(file.absolutePath)
            val time=clip.timeMap.sourceAt(local.coerceIn(0.0,clip.duration)).coerceIn(clip.start,maxOf(clip.start,clip.end-.001))
            val bitmap=r.getFrameAtTime((time*1_000_000).toLong(),MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            bitmap?.let{
                val scale=minOf(1.0,480.0/maxOf(it.width,it.height))
                val small=Bitmap.createScaledBitmap(it,(it.width*scale).toInt().coerceAtLeast(1),(it.height*scale).toInt().coerceAtLeast(1),true)
                if(small!==it)it.recycle()
                small
            }
        }finally{r.release()}
    }
}.getOrNull()

internal fun filterSampleBitmap(source:Bitmap,id:String):Bitmap {
    val w=source.width;val h=source.height
    val pixels=IntArray(w*h)
    source.getPixels(pixels,0,w,0,0,w,h)
    val grade=SharedColorGrades.get(id)?.recipe
    val matrix=AndroidColorPresets.matrix(id)
    fun channel(v:Float)=(v.coerceIn(0f,1f)*255).roundToInt()
    for(i in pixels.indices){
        val c=pixels[i]
        val r=PixelColor.red(c)/255f;val g=PixelColor.green(c)/255f;val b=PixelColor.blue(c)/255f
        val l=.2126f*r+.7152f*g+.0722f*b
        val values=when{
            grade!=null->{
                val middle=4*l*(1-l);val shadow=(1-l)*(1-l);val light=l*l
                val warm=grade[3]*(.35f+middle*.65f);val magenta=grade[4]*(.35f+middle*.65f);val split=grade[7]*.38f
                val tint=floatArrayOf(warm+magenta*.5f+split*(light-shadow),-magenta*.75f+split*shadow*.7f,-warm+magenta*.5f+split*(shadow-light))
                floatArrayOf(r,g,b).mapIndexed{j,x->
                    val v=(((l+(x-l)*grade[0])*2f.pow(grade[2])-.5f)*grade[1]+.5f+tint[j]).coerceIn(0f,1f)
                    grade[5]+(v-grade[6]*v*v*v*.45f)*(1-grade[5])
                }.toFloatArray()
            }
            matrix!=null->FloatArray(3){j->r*matrix[j]+g*matrix[4+j]+b*matrix[8+j]+matrix[12+j]}
            id=="mono"->floatArrayOf(l,l,l)
            id=="negative"->floatArrayOf(1-r,1-g,1-b)
            id=="warm"->floatArrayOf(r*1.12f,g,b*.82f)
            id=="cool"->floatArrayOf(r*.85f,g,b*1.12f)
            else->floatArrayOf(r,g,b)
        }
        pixels[i]=PixelColor.argb(PixelColor.alpha(c),channel(values[0]),channel(values[1]),channel(values[2]))
    }
    return Bitmap.createBitmap(pixels,w,h,Bitmap.Config.ARGB_8888)
}

@Composable
internal fun FilterModeThumbnail(source:Bitmap?,id:String,modifier:Modifier=Modifier){
    val bitmap by produceState<Bitmap?>(null,source,id){
        value=source?.let{withContext(Dispatchers.Default){filterSampleBitmap(it,id)}}
    }
    Box(modifier.background(MaterialTheme.colorScheme.surfaceVariant)){
        bitmap?.let{Image(it.asImageBitmap(),null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)}
    }
}
