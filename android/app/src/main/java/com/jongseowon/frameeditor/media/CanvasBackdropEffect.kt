package com.jongseowon.frameeditor.media

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.opengl.GLES20
import android.opengl.GLUtils
import android.os.Build
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import com.jongseowon.frameeditor.model.CanvasBackdrop
import java.io.File
import kotlin.math.*

/** 동일 합성 경로에 실제 배경을 렌더링한다. 일반 검정 배경은 기존 Presentation 경로. */
@UnstableApi
internal class CanvasBackdropEffect(private val style:CanvasBackdrop,private val output:Size,
                                    private val fill:Boolean,private val file:File?):GlEffect{
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram{
        require(!useHdr){"Canvas backdrop HDR is not supported"}
        val b=requireNotNull(style.normalized())
        return object:BaseGlShaderProgram(false,1){
            private val tex=IntArray(1)
            private var photoAspect=1f
            private val program=GlProgram(
                "attribute vec4 aPosition; varying vec2 uv; void main(){gl_Position=aPosition;uv=aPosition.xy*.5+.5;}",
                """
                precision highp float;
                varying vec2 uv;
                uniform sampler2D sourceTex;
                uniform sampler2D photoTex;
                uniform vec2 fgScale;
                uniform vec2 bgScale;
                uniform vec2 photoScale;
                uniform vec2 outSize;
                uniform vec3 colorA;
                uniform vec3 colorB;
                uniform vec4 params;
                uniform vec2 direction;
                vec2 coord(vec2 scale){return (uv-.5)/scale+.5;}
                vec3 sourceColor(vec2 p){return texture2D(sourceTex,clamp(p,0.0,1.0)).rgb;}
                void main(){
                    vec2 pos=coord(fgScale);
                    bool inside=pos.x>=0.0&&pos.x<=1.0&&pos.y>=0.0&&pos.y<=1.0;
                    vec4 fg=inside?texture2D(sourceTex,pos):vec4(0.0);
                    if(fg.a>=.999){gl_FragColor=vec4(fg.rgb,1.0);return;}
                    vec3 bg=colorA;
                    if(params.x==1.0){
                        float span=max(.001,dot(abs(direction),outSize));
                        float t=clamp(.5+dot((uv-.5)*outSize,direction)/span,0.0,1.0);
                        bg=mix(colorA,colorB,t);
                    }else if(params.x==2.0){
                        vec2 p=coord(bgScale);
                        float sigma=min(outSize.x,outSize.y)*.065*params.y;
                        vec2 stepv=sigma/(outSize*bgScale);
                        bg=vec3(0.0);float weights=0.0;
                        for(int y=-2;y<=2;y++){for(int x=-2;x<=2;x++){
                            vec2 d=vec2(float(x),float(y));
                            float w=exp(-dot(d,d)*.5);
                            bg+=sourceColor(p+d*stepv)*w;weights+=w;
                        }}
                        bg/=weights;
                    }else if(params.x==3.0){
                        float cell=max(8.0,min(outSize.x,outSize.y)/18.0);
                        vec2 p=uv*outSize/cell;
                        vec2 f=fract(p);float q=0.0;
                        if(params.z==1.0)q=step(.5,fract((p.x+p.y)*1.41421356));
                        else if(params.z==2.0)q=mod(floor(p.x*2.0)+floor(p.y*2.0),2.0);
                        else if(params.z==3.0)q=1.0-smoothstep(.15,.16,length(f-.5));
                        else if(params.z==4.0){
                            for(int i=0;i<7;i++){float n=float(i);vec2 at=vec2(mod(n*7.0+3.0,11.0)/11.0,(n+1.0)/8.0);vec2 delta=f-at;
                                q=max(q,(1.0-step(.071,delta.x))*(1.0-step(.02,delta.y))*step(0.0,delta.x)*step(0.0,delta.y));}
                        }else q=1.0-step(max(1.0/cell,1.0/22.0),min(f.x,f.y));
                        bg=mix(colorA,colorB,q);
                    }else if(params.x==4.0){
                        vec2 p=coord(photoScale);bg=texture2D(photoTex,vec2(p.x,1.0-p.y)).rgb;
                    }
                    gl_FragColor=vec4(fg.rgb+bg*(1.0-fg.a),1.0);
                }
                """.trimIndent()
            )
            init{
                program.setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
                val colors=if(b.mode=="pattern")CanvasBackdrop.patterns.getValue(b.pattern)else b.first to b.second
                fun rgb(value:Long)=floatArrayOf(((value shr 16) and 255)/255f,((value shr 8) and 255)/255f,(value and 255)/255f)
                program.setFloatsUniform("colorA",rgb(colors.first));program.setFloatsUniform("colorB",rgb(colors.second))
                val mode=listOf("solid","gradient","blur","pattern","image").indexOf(b.mode)
                program.setFloatsUniform("params",floatArrayOf(mode.toFloat(),b.strength,CanvasBackdrop.patterns.keys.indexOf(b.pattern).toFloat(),0f))
                val radians=Math.toRadians(b.angle.toDouble())
                program.setFloatsUniform("direction",floatArrayOf(cos(radians).toFloat(),-sin(radians).toFloat()))
                program.setFloatsUniform("outSize",floatArrayOf(output.width.toFloat(),output.height.toFloat()))
                if(b.mode=="image"){
                    try{
                        val image=requireNotNull(file?.takeIf{it.isFile})
                        val maxTexture=IntArray(1);GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE,maxTexture,0)
                        val limit=minOf(maxTexture[0],4096,maxOf(output.width,output.height)).coerceAtLeast(1)
                        val bitmap=decodeBackdrop(image,limit)
                        try{
                            photoAspect=bitmap.width.toFloat()/bitmap.height
                            GLES20.glGenTextures(1,tex,0);GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,tex[0])
                            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR)
                            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR)
                            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE)
                            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE)
                            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D,0,bitmap,0);GlUtil.checkGlError()
                        }finally{bitmap.recycle()}
                    }catch(e:Exception){program.delete();GLES20.glDeleteTextures(1,tex,0);throw e}
                }
            }
            override fun configure(inputWidth:Int,inputHeight:Int):Size{
                val dest=output.width.toFloat()/output.height
                fun scale(aspect:Float,cover:Boolean):FloatArray{
                    val r=aspect/dest
                    return if(cover)floatArrayOf(max(1f,r),max(1f,1f/r))else floatArrayOf(min(1f,r),min(1f,1f/r))
                }
                program.setFloatsUniform("fgScale",scale(inputWidth.toFloat()/inputHeight,fill))
                program.setFloatsUniform("bgScale",scale(inputWidth.toFloat()/inputHeight,true))
                program.setFloatsUniform("photoScale",scale(photoAspect,true))
                return output
            }
            override fun drawFrame(inputTexId:Int,presentationTimeUs:Long){
                try{program.use();program.setSamplerTexIdUniform("sourceTex",inputTexId,0)
                    program.setSamplerTexIdUniform("photoTex",if(tex[0]!=0)tex[0]else inputTexId,1)
                    program.bindAttributesAndUniforms();GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()
                }catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
            }
            override fun release(){try{program.delete();GLES20.glDeleteTextures(1,tex,0)}finally{super.release()}}
        }
    }
}

private fun decodeBackdrop(file:File,limit:Int):Bitmap{
    if(Build.VERSION.SDK_INT>=28)return ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)){decoder,info,_->
        decoder.allocator=ImageDecoder.ALLOCATOR_SOFTWARE
        decoder.setTargetColorSpace(android.graphics.ColorSpace.get(android.graphics.ColorSpace.Named.SRGB))
        val ratio=min(1.0,limit.toDouble()/maxOf(info.size.width,info.size.height))
        decoder.setTargetSize(maxOf(1,(info.size.width*ratio).toInt()),maxOf(1,(info.size.height*ratio).toInt()))
    }
    val opts=BitmapFactory.Options().apply{inJustDecodeBounds=true}
    BitmapFactory.decodeFile(file.absolutePath,opts);require(opts.outWidth>0&&opts.outHeight>0)
    opts.inSampleSize=generateSequence(1){it*2}.first{maxOf(opts.outWidth,opts.outHeight)/it<=limit}
    opts.inJustDecodeBounds=false
    val bitmap=requireNotNull(BitmapFactory.decodeFile(file.absolutePath,opts))
    val orientation=runCatching{android.media.ExifInterface(file.absolutePath).getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION,1)}.getOrDefault(1)
    val matrix=android.graphics.Matrix().apply{
        when(orientation){2->setScale(-1f,1f);3->setRotate(180f);4->setScale(1f,-1f);5->{setRotate(90f);postScale(-1f,1f)};6->setRotate(90f);7->{setRotate(-90f);postScale(-1f,1f)};8->setRotate(-90f)}
    }
    return try{Bitmap.createBitmap(bitmap,0,0,bitmap.width,bitmap.height,matrix,true).also{if(it!==bitmap)bitmap.recycle()}}catch(e:Exception){bitmap.recycle();throw e}
}
