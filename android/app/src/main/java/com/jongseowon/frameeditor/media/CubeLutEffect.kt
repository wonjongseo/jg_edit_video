package com.jongseowon.frameeditor.media

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import com.jongseowon.frameeditor.model.CubeLut
import java.io.File
import java.nio.ByteBuffer

/** 3D LUT packed as horizontal blue slices. Hardware bilinear RG + explicit interpolation of B. */
@UnstableApi
internal class CubeLutEffect(private val file:File,private val intensity:Float):GlEffect{
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram{
        require(file.isFile&&file.length() in 1..16L*1024*1024)
        val lut=file.bufferedReader().useLines{CubeLut.parse(it)}
        return object:BaseGlShaderProgram(useHdr,1){
            private val n=lut.size
            private val texture=IntArray(1)
            private val program=GlProgram(
                "attribute vec4 aPosition; varying vec2 uv; void main(){gl_Position=aPosition;uv=aPosition.xy*.5+.5;}",
                """
                precision highp float;
                varying vec2 uv;
                uniform sampler2D sourceTex;uniform sampler2D cubeTex;
                uniform vec3 domainMin;uniform vec3 domainMax;uniform vec2 params;
                vec3 sliceColor(vec3 p,float b){float n=params.x;return texture2D(cubeTex,vec2((p.r+.5+b*n)/(n*n),(p.g+.5)/n)).rgb;}
                void main(){vec4 src=texture2D(sourceTex,uv);vec3 p=clamp((src.rgb-domainMin)/(domainMax-domainMin),0.0,1.0)*(params.x-1.0);
                float b=floor(p.b);vec3 color=mix(sliceColor(p,b),sliceColor(p,min(b+1.0,params.x-1.0)),fract(p.b));
                gl_FragColor=vec4(mix(src.rgb,color,params.y),src.a);}
                """.trimIndent()
            ).apply{
                setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
                setFloatsUniform("domainMin",lut.minimum);setFloatsUniform("domainMax",lut.maximum)
                setFloatsUniform("params",floatArrayOf(n.toFloat(),intensity.coerceIn(0f,1f)))
            }
            init{
                val limit=IntArray(1);GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE,limit,0)
                require(n*n<=limit[0]){"LUT exceeds GPU texture size"}
                val data=ByteBuffer.allocateDirect(n*n*n*4)
                for(g in 0 until n)for(b in 0 until n)for(r in 0 until n){
                    val i=((b*n+g)*n+r)*3
                    repeat(3){data.put((lut.rgb[i+it]*255+.5f).toInt().toByte())}
                    data.put(255.toByte())
                }
                data.flip()
                GLES20.glGenTextures(1,texture,0);GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,texture[0])
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D,0,GLES20.GL_RGBA,n*n,n,0,GLES20.GL_RGBA,GLES20.GL_UNSIGNED_BYTE,data)
                GlUtil.checkGlError()
            }
            override fun configure(inputWidth:Int,inputHeight:Int)=Size(inputWidth,inputHeight)
            override fun drawFrame(inputTexId:Int,presentationTimeUs:Long){
                try{program.use();program.setSamplerTexIdUniform("sourceTex",inputTexId,0);program.setSamplerTexIdUniform("cubeTex",texture[0],1)
                    program.bindAttributesAndUniforms();GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()
                }catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
            }
            override fun release(){try{program.delete();GLES20.glDeleteTextures(1,texture,0)}finally{super.release()}}
        }
    }
}
