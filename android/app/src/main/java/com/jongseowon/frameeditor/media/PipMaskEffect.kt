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

/** PIP 마스크의 바깥쪽은 검은색이 아니라 투명해야 하며 하위 영상은 그대로 유지한다. */
@UnstableApi
internal class PipMaskEffect(private val shape:String):GlEffect{
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram=object:BaseGlShaderProgram(useHdr,1){
        private val program=GlProgram("attribute vec4 aPosition; varying vec2 uv; void main(){gl_Position=aPosition;uv=aPosition.xy*.5+.5;}",
            """
            precision mediump float;
            varying vec2 uv; uniform sampler2D tex; uniform vec2 size; uniform vec2 params;
            void main(){
                vec4 src=texture2D(tex,uv);
                vec2 pos=(uv-.5)*size;
                float edge=1.0;
                float d=params.x>.5?length(pos)-min(size.x,size.y)*.45:max(abs(pos.x)-size.x*.42,abs(pos.y)-size.y*.30);
                float mask=1.0-smoothstep(-edge,edge,d);
                gl_FragColor=mask<=0.0?vec4(0.0):vec4(src.rgb,src.a*mask);
            }
            """.trimIndent()).apply{
                setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
                setFloatsUniform("params",floatArrayOf(if(shape=="circle")1f else 0f,0f))
            }
        override fun configure(inputWidth:Int,inputHeight:Int):Size{
            program.setFloatsUniform("size",floatArrayOf(inputWidth.toFloat(),inputHeight.toFloat()))
            return Size(inputWidth,inputHeight)
        }
        override fun drawFrame(inputTexId:Int,presentationTimeUs:Long){
            try{program.use();program.setSamplerTexIdUniform("tex",inputTexId,0);program.bindAttributesAndUniforms();GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()}
            catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
        }
        override fun release(){try{program.delete()}finally{super.release()}}
    }
}
