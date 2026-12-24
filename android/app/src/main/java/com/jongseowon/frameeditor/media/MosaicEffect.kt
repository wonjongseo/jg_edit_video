package com.jongseowon.frameeditor.media

import android.content.Context
import com.jongseowon.frameeditor.model.ClipTimeMap
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import com.jongseowon.frameeditor.model.MosaicRegion

/** 원본 UV 픽셀 양자화. 프레임마다 비트맵 복사 또는 할당을 하지 않습니다. */
@UnstableApi
internal class MosaicEffect(private val amount: Float, private val region: MosaicRegion? = null,
                            private val sourceStart: Double = 0.0, private val speed: Double = 1.0, private val timeMap:ClipTimeMap?=null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): BaseGlShaderProgram =
        object : BaseGlShaderProgram(useHdr, 1) {
            private val evaluator = region?.evaluator()
            private val program = GlProgram(
                "attribute vec4 aPosition; varying vec2 vUv; void main() { gl_Position=aPosition; vUv=aPosition.xy*0.5+0.5; }",
                """precision highp float;
                    uniform sampler2D uTex; uniform vec2 uGrid; uniform vec4 uBox; uniform float uEllipse; uniform float uActive;
                    varying vec2 vUv;
                    void main(){
                        vec2 delta=(vUv-uBox.xy)/max(uBox.zw,vec2(0.001));
                        bool inside = uEllipse>0.5 ? dot(delta,delta)<=1.0 : max(abs(delta.x),abs(delta.y))<=1.0;
                        vec2 p=(floor(vUv*uGrid)+0.5)/uGrid;
                        if(uActive>0.5 && inside) gl_FragColor=texture2D(uTex,clamp(p,uBox.xy-uBox.zw,uBox.xy+uBox.zw));
                        else gl_FragColor=texture2D(uTex,vUv);
                    }"""
            ).apply {
                setBufferAttribute("aPosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
            }
            override fun configure(inputWidth: Int, inputHeight: Int): Size {
                val blocks = (180f - amount.coerceIn(0f, 1f) * 168f).coerceAtLeast(12f)
                val ratio = inputWidth.toFloat() / inputHeight.coerceAtLeast(1)
                val grid = if (ratio >= 1f) floatArrayOf(blocks * ratio, blocks) else floatArrayOf(blocks, blocks / ratio)
                program.setFloatsUniform("uGrid", grid)
                return Size(inputWidth,inputHeight)
            }
            override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
                try {
                    program.use()
                    val time = timeMap?.sourceAt(presentationTimeUs/1_000_000.0) ?: (sourceStart + presentationTimeUs / 1_000_000.0 * speed)
                    val box = evaluator?.boxAt(time)
                    program.setFloatsUniform("uBox", if(box==null) floatArrayOf(.5f,.5f,.5f,.5f) else floatArrayOf(box.x,1-box.y,box.width/2,box.height/2))
                    program.setFloatUniform("uEllipse",if(region?.ellipse==true)1f else 0f)
                    program.setFloatUniform("uActive",if(region==null||region.activeAt(time))1f else 0f)
                    program.setSamplerTexIdUniform("uTex",inputTexId,0)
                    program.bindAttributesAndUniforms()
                    GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4)
                    GlUtil.checkGlError()
                } catch (e: Exception) { throw VideoFrameProcessingException(e, presentationTimeUs) }
            }
            override fun release() { try { program.delete() } finally { super.release() } }
        }
}
