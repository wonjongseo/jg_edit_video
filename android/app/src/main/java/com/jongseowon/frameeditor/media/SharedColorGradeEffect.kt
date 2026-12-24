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
import com.jongseowon.frameeditor.model.SharedColorGrade

/** Continuous GPU evaluation of the common Apple recipe (Apple samples a 24-cube LUT). */
@UnstableApi
internal class SharedColorGradeEffect(private val grade:SharedColorGrade):GlEffect {
    override fun toGlShaderProgram(context:Context,useHdr:Boolean):BaseGlShaderProgram =
        object:BaseGlShaderProgram(useHdr,1) {
            private val program=GlProgram(
                "attribute vec4 aPosition; varying vec2 vUv; void main(){ gl_Position=aPosition; vUv=aPosition.xy*0.5+0.5; }",
                """precision highp float;
                uniform sampler2D uTex; uniform vec4 uA; uniform vec4 uB; varying vec2 vUv;
                void main(){
                    vec4 src=texture2D(uTex,vUv);
                    float l=dot(src.rgb,vec3(.2126,.7152,.0722));
                    float middle=4.0*l*(1.0-l);float shadow=(1.0-l)*(1.0-l);float light=l*l;
                    float warm=uA.w*(.35+middle*.65);
                    float magenta=uB.x*(.35+middle*.65);float split=uB.w*.38;
                    vec3 tint=vec3(warm+magenta*.5+split*(light-shadow),-magenta*.75+split*shadow*.7,-warm+magenta*.5+split*(shadow-light));
                    vec3 value=(vec3(l)+(src.rgb-vec3(l))*uA.x)*pow(2.0,uA.z);
                    value=clamp((value-.5)*uA.y+.5+tint,0.0,1.0);
                    value-=uB.z*value*value*value*.45;
                    value=clamp(vec3(uB.y)+value*(1.0-uB.y),0.0,1.0);
                    gl_FragColor=vec4(value,src.a);
                }"""
            ).apply {
                setBufferAttribute("aPosition",GlUtil.getNormalizedCoordinateBounds(),GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
                setFloatsUniform("uA",grade.recipe.take(4).toFloatArray())
                setFloatsUniform("uB",grade.recipe.drop(4).toFloatArray())
            }
            override fun configure(inputWidth:Int,inputHeight:Int)=Size(inputWidth,inputHeight)
            override fun drawFrame(inputTexId:Int,presentationTimeUs:Long) {
                try {
                    program.use();program.setSamplerTexIdUniform("uTex",inputTexId,0)
                    program.bindAttributesAndUniforms();GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GlUtil.checkGlError()
                }catch(e:Exception){throw VideoFrameProcessingException(e,presentationTimeUs)}
            }
            override fun release(){try{program.delete()}finally{super.release()}}
        }
}
