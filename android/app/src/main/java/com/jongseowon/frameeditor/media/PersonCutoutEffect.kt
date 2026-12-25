package com.jongseowon.frameeditor.media

import android.content.Context
import android.graphics.Bitmap
import android.opengl.GLES20.*
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import com.jongseowon.frameeditor.model.PersonCutout
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit

/** On-device human segmentation. Downsample input for inference; composite full-resolution RGBA. */
@UnstableApi
internal class PersonCutoutEffect(private val settings:PersonCutout):GlEffect {
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram =
        object:BaseGlShaderProgram(useHdr,1){
            private val vertex="attribute vec4 aPosition; varying vec2 uv; void main(){gl_Position=aPosition;uv=aPosition.xy*.5+.5;}"
            private val down=GlProgram(vertex,"precision mediump float; varying vec2 uv; uniform sampler2D tex; void main(){gl_FragColor=texture2D(tex,uv);}")
            private val composite=GlProgram(vertex,"precision mediump float; varying vec2 uv; uniform sampler2D tex; uniform sampler2D matte; uniform vec2 limits; void main(){vec4 c=texture2D(tex,uv);float a=smoothstep(limits.x,limits.y,texture2D(matte,uv).r);gl_FragColor=vec4(c.rgb*a,c.a*a);}")
            private val segmenter=Segmentation.getClient(SelfieSegmenterOptions.Builder().setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE).enableRawSizeMask().build())
            private val tex=IntArray(2)
            private val framebuffer=IntArray(1)
            private var w=256;private var h=256
            private var pixels=ByteBuffer.allocateDirect(w*h*4)
            private var argb=IntArray(w*h)
            init{
                for(p in listOf(down,composite))p.setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
                glGenTextures(2,tex,0);glGenFramebuffers(1,framebuffer,0)
                for(id in tex){glBindTexture(GL_TEXTURE_2D,id);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE)}
            }
            override fun configure(inputWidth:Int,inputHeight:Int):Size{
                val ratio=320.0/maxOf(inputWidth,inputHeight,1)
                w=(inputWidth*ratio).toInt().coerceIn(128,320);h=(inputHeight*ratio).toInt().coerceIn(128,320)
                pixels=ByteBuffer.allocateDirect(w*h*4);argb=IntArray(w*h)
                glBindTexture(GL_TEXTURE_2D,tex[0]);glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA,w,h,0,GL_RGBA,GL_UNSIGNED_BYTE,null)
                return Size(inputWidth,inputHeight)
            }
            override fun drawFrame(inputTexId:Int,presentationTimeUs:Long){
                val saved=IntArray(1);val viewport=IntArray(4)
                glGetIntegerv(GL_FRAMEBUFFER_BINDING,saved,0);glGetIntegerv(GL_VIEWPORT,viewport,0)
                try{
                    try{
                        glBindFramebuffer(GL_FRAMEBUFFER,framebuffer[0]);glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,tex[0],0)
                        check(glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE)
                        glViewport(0,0,w,h);down.use();down.setSamplerTexIdUniform("tex",inputTexId,0);down.bindAttributesAndUniforms();glDrawArrays(GL_TRIANGLE_STRIP,0,4)
                        pixels.clear();glReadPixels(0,0,w,h,GL_RGBA,GL_UNSIGNED_BYTE,pixels)
                        for(y in 0 until h)for(x in 0 until w){
                            val i=((h-1-y)*w+x)*4
                            argb[y*w+x]=(0xff shl 24) or ((pixels.get(i).toInt() and 255) shl 16) or ((pixels.get(i+1).toInt() and 255) shl 8) or (pixels.get(i+2).toInt() and 255)
                        }
                    }finally{glBindFramebuffer(GL_FRAMEBUFFER,saved[0]);glViewport(viewport[0],viewport[1],viewport[2],viewport[3])}
                    val bitmap=Bitmap.createBitmap(argb,w,h,Bitmap.Config.ARGB_8888)
                    val task=segmenter.process(InputImage.fromBitmap(bitmap,0))
                    val mask=try{Tasks.await(task,10,TimeUnit.SECONDS)}finally{if(task.isComplete)bitmap.recycle()else task.addOnCompleteListener{bitmap.recycle()}}
                    val mw=mask.width;val mh=mask.height
                    val floats=mask.buffer.duplicate().order(ByteOrder.nativeOrder()).asFloatBuffer()
                    val bytes=ByteBuffer.allocateDirect(mw*mh*4)
                    for(y in mh-1 downTo 0)for(x in 0 until mw){val c=(floats.get(y*mw+x).coerceIn(0f,1f)*255).toInt().toByte();bytes.put(c);bytes.put(c);bytes.put(c);bytes.put(255.toByte())}
                    bytes.flip()
                    glActiveTexture(GL_TEXTURE1);glBindTexture(GL_TEXTURE_2D,tex[1]);glPixelStorei(GL_UNPACK_ALIGNMENT,1)
                    try{glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA,mw,mh,0,GL_RGBA,GL_UNSIGNED_BYTE,bytes)}finally{glPixelStorei(GL_UNPACK_ALIGNMENT,4)}
                    composite.use();composite.setSamplerTexIdUniform("tex",inputTexId,0);composite.setSamplerTexIdUniform("matte",tex[1],1)
                    val lo=(settings.threshold-settings.feather).coerceIn(0f,.99f);val hi=(settings.threshold+settings.feather).coerceIn(lo+.001f,1f)
                    composite.setFloatsUniform("limits",floatArrayOf(lo,hi));composite.bindAttributesAndUniforms();glDrawArrays(GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()
                }catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
            }
            override fun release(){try{segmenter.close();down.delete();composite.delete();glDeleteTextures(2,tex,0);glDeleteFramebuffers(1,framebuffer,0)}finally{super.release()}}
        }
}
