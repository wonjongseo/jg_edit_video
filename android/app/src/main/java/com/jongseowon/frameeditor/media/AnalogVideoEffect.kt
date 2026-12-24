package com.jongseowon.frameeditor.media

import android.content.Context
import com.jongseowon.frameeditor.model.ClipTimeMap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.Typeface
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.CanvasOverlay
import androidx.media3.effect.GlEffect
import com.jongseowon.frameeditor.model.AndroidClipEffect
import com.jongseowon.frameeditor.model.AndroidCamcorderSettings
import com.jongseowon.frameeditor.model.AndroidVideoEffects
import kotlin.math.roundToInt

/** GPU-only analog texture; no per-frame full-resolution bitmap readback. */
@UnstableApi
internal class AnalogVideoEffect(private val effect: AndroidClipEffect, private val start: Double, private val speed: Double,private val timeMap:ClipTimeMap?=null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): BaseGlShaderProgram =
        object : BaseGlShaderProgram(useHdr, 1) {
            private val program = GlProgram(
                "attribute vec4 aPosition; varying vec2 vUv; void main(){gl_Position=aPosition;vUv=aPosition.xy*0.5+0.5;}",
                """
                precision highp float;
                uniform sampler2D uTex; uniform vec2 uSize; uniform vec4 uParams;
                varying vec2 vUv;
                float hash(vec2 p){return fract(sin(dot(p,vec2(12.9898,78.233)))*43758.5453);}
                vec4 sampleAt(vec2 p){return texture2D(uTex,clamp(p,vec2(0.0),vec2(1.0)));}
                void main(){
                    vec4 original=sampleAt(vUv);
                    float mode=uParams.x, amount=uParams.y, t=uParams.z, noise=uParams.w;
                    vec2 uv=vUv;
                    vec3 c=original.rgb;
                    if(mode<0.5 || (mode>2.5 && mode<4.5)){
                        float shift=(mode>3.5?0.012+0.008*sin(t*5.0):0.009);
                        if(mode<0.5) shift*=noise;
                        c=vec3(sampleAt(uv+vec2(shift,0.0)).r,sampleAt(uv-vec2(shift*0.5,0.0)).gb);
                    }
                    if(mode<2.5){
                        if(mode>1.5){vec2 grid=vec2(320.0,320.0*uSize.y/uSize.x); c=sampleAt((floor(uv*grid)+0.5)/grid).rgb;}
                        float grain=(hash(floor(uv*uSize)+floor(t*24.0))-0.5)*0.16*noise;
                        float scan=sin(uv.y*min(uSize.y,720.0)*3.14159)*0.07*noise;
                        if(mode<0.5){
                            float band=fract(t*0.19+0.25);
                            if(abs(uv.y-band)<0.012) c=sampleAt(uv+vec2(0.015*noise*sin(t*10.0),0.0)).rgb;
                            c=mix(vec3(dot(c,vec3(0.299,0.587,0.114))),c,0.83)*0.91+0.07;
                        }
                        c+=grain+scan;
                    }
                    if(mode>4.5 && mode<5.5) c*=0.91+0.09*sin(uv.y*min(uSize.y,720.0)*3.14159+t*4.0);
                    if(mode>5.5 && mode<7.5){
                        float row=floor(uv.y*24.0); float seed=hash(vec2(row,floor(t*12.0)));
                        if(seed>0.83) c=sampleAt(uv+vec2((seed-0.9)*0.25,0.0)).rgb;
                        if(mode<6.5 && fract(t*2.4)<0.18) c=floor(c*8.0)/8.0;
                    }
                    gl_FragColor=vec4(mix(original.rgb,clamp(c,0.0,1.0),amount),original.a);
                }
                """.trimIndent()
            ).apply { setBufferAttribute("aPosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE) }
            override fun configure(inputWidth: Int, inputHeight: Int): Size {
                program.setFloatsUniform("uSize", floatArrayOf(inputWidth.toFloat(), inputHeight.toFloat()))
                return Size(inputWidth, inputHeight)
            }
            override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
                try {
                    val source = timeMap?.sourceAt(presentationTimeUs/1_000_000.0) ?: (start + presentationTimeUs / 1_000_000.0 * speed)
                    val amount = if (effect.activeAt(source)) effect.amount else 0f
                    program.use()
                    program.setSamplerTexIdUniform("uTex", inputTexId, 0)
                    program.setFloatsUniform("uParams", floatArrayOf(AndroidVideoEffects.analogIds.indexOf(effect.kind).toFloat(),
                        amount, (effect.effectTime(source, speed) % 3600.0).toFloat(), effect.camcorder?.noiseAmount ?: .65f))
                    program.bindAttributesAndUniforms()
                    GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
                    GlUtil.checkGlError()
                } catch (e: Exception) { throw VideoFrameProcessingException(e, presentationTimeUs) }
            }
            override fun release() { try { program.delete() } finally { super.release() } }
        }
}

/** Fixed stamp from the project; REC animation is a pure function of presentation time. */
@UnstableApi
internal class CamcorderHudOverlay(private val effect: AndroidClipEffect, private val start: Double,
                                   private val speed: Double,private val timeMap:ClipTimeMap?=null) : CanvasOverlay(true) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD) }
    private val settings = effect.camcorder ?: AndroidCamcorderSettings.sample
    private val lines = settings.stampLines()
    override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
        canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        val source = timeMap?.sourceAt(presentationTimeUs/1_000_000.0) ?: (start + presentationTimeUs / 1_000_000.0 * speed)
        if (!effect.activeAt(source)) return
        val w = canvas.width.toFloat(); val h = canvas.height.toFloat(); val s = minOf(w,h)
        val ix=w*.055f; val iy=h*.075f; val arm=s*.105f
        val alpha=(effect.amount*230).roundToInt()
        paint.color=Color.WHITE; paint.alpha=alpha; paint.strokeWidth=maxOf(1f,s*.004f)
        if (effect.kind == "viewfinder" || settings.showFrame) {
            for (x in listOf(ix,w-ix)) for (y in listOf(iy,h-iy)) {
                canvas.drawLine(x,y,x+(if(x<w/2) arm else -arm),y,paint)
                canvas.drawLine(x,y,x,y+(if(y<h/2) arm else -arm),paint)
            }
        }
        if (effect.kind != "camcorder_vhs") return
        paint.textSize=s*.046f
        paint.setShadowLayer(maxOf(1f,s*.002f),1f,1f,Color.BLACK)
        if (settings.showREC) {
            val x=w-ix-paint.measureText("REC")-s*.012f
            val y=iy+s*.055f
            canvas.drawText("REC",x,y,paint)
            if (effect.effectTime(source,speed)%1.0 < .65) {
                paint.color=Color.RED; paint.alpha=alpha
                canvas.drawCircle(x-s*.022f,y-paint.textSize*.35f,s*.012f,paint)
                paint.color=Color.WHITE; paint.alpha=alpha
            }
        }
        paint.textSize=s*.035f
        for ((index,line) in lines.withIndex()) canvas.drawText(line,ix+s*.012f,h-iy-s*.012f-(lines.lastIndex-index)*paint.textSize*1.2f,paint)
        paint.clearShadowLayer()
    }
}
