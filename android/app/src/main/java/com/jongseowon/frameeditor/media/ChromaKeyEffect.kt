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
import com.jongseowon.frameeditor.model.ChromaSettings

/** Color distance in chroma space with soft matte and despill. Outputs premultiplied RGBA. */
@UnstableApi
internal class ChromaKeyEffect(settings:ChromaSettings):GlEffect {
    private val s=settings.normalized()
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram =
        object:BaseGlShaderProgram(useHdr,1){
            private val program=GlProgram(
                "attribute vec4 aPosition; varying vec2 uv; void main(){gl_Position=aPosition;uv=aPosition.xy*0.5+0.5;}",
                """
                precision mediump float;
                varying vec2 uv; uniform sampler2D tex; uniform vec3 keyColor; uniform vec3 params;
                vec2 chroma(vec3 c){return vec2(dot(c,vec3(-.168736,-.331264,.5)),dot(c,vec3(.5,-.418688,-.081312)));}
                void main(){
                  vec4 src=texture2D(tex,uv);
                  float d=length(chroma(src.rgb)-chroma(keyColor));
                  float a=smoothstep(params.x,params.x+params.y,d);
                  float l=dot(src.rgb,vec3(.299,.587,.114));
                  vec3 c=mix(src.rgb,vec3(l),params.z*(1.0-a));
                  gl_FragColor=vec4(c*a,src.a*a);
                }
                """.trimIndent()
            ).apply{
                setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
                setFloatsUniform("keyColor",floatArrayOf(((s.color shr 16) and 255).toFloat()/255,((s.color shr 8) and 255).toFloat()/255,(s.color and 255).toFloat()/255))
                setFloatsUniform("params",floatArrayOf(s.tolerance,s.softness,s.spill))
            }
            override fun configure(inputWidth:Int,inputHeight:Int)=Size(inputWidth,inputHeight)
            override fun drawFrame(inputTexId:Int,presentationTimeUs:Long){
                try{
                    program.use();program.setSamplerTexIdUniform("tex",inputTexId,0)
                    program.bindAttributesAndUniforms();GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()
                }catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
            }
            override fun release(){try{program.delete()}finally{super.release()}}
        }
}
