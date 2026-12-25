package com.jongseowon.frameeditor.media

import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLExt
import android.opengl.GLES20
import android.opengl.GLUtils
import android.os.Build
import android.os.SystemClock
import android.view.Surface
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.ReverseVideoSettings
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.ceil

/**
 * 원본 미디어는 건드리지 않습니다. 역순으로 한 장씩 디코딩하고 GLES를 통해
 * 하드웨어 인코더 표면에 전달하므로 4K 프레임 전체를 배열에 보관하지 않습니다.
 */
object ReverseVideoRenderer {
    private const val MIME = "video/avc"
    fun retrySuggestion(source: File, settings: ReverseVideoSettings): ReverseVideoSettings {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(source.absolutePath)
            val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            settings.retrySuggestion(maxOf(w,h),runCatching { frameRate(source,retriever) }.getOrDefault(0.0))
        } catch (_: Exception) {
            settings.retrySuggestion(0,0.0)
        } finally { runCatching { retriever.release() } }
    }
    private fun frameRate(file: File, retriever: MediaMetadataRetriever): Double {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.absolutePath)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                if (format.getString(MediaFormat.KEY_MIME)?.startsWith("video/") != true) continue
                val rate = runCatching { format.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble() }
                    .getOrElse { runCatching { format.getFloat(MediaFormat.KEY_FRAME_RATE).toDouble() }.getOrDefault(0.0) }
                if (rate.isFinite() && rate > 0) return rate
                break
            }
        } finally { extractor.release() }
        if (Build.VERSION.SDK_INT >= 28) {
            val frames = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toDoubleOrNull()
            val ms = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull()
            if (frames != null && ms != null && ms > 0 && frames > 0) return frames*1000/ms
        }
        return retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toDoubleOrNull() ?: 0.0
    }

    suspend fun render(source: File, clip: EditClip, settings: ReverseVideoSettings, output: File,
                       interpolate:Boolean=false,progress: suspend (Float) -> Unit): Double {
        require(!clip.isImage && clip.duration.isFinite() && clip.duration > .04 && clip.duration <= 30.0001) {
            "역재생은 동영상 30초 이하 구간에서 지원합니다."
        }
        require(source.isFile && !output.exists() && output != source)
        val retriever = MediaMetadataRetriever()
        var audioExtractor:MediaExtractor?=null
        var codec: MediaCodec? = null
        var surface: Surface? = null
        var drawer: EncoderSurface? = null
        var muxer: MediaMuxer? = null
        var started = false
        var muxerStarted = false
        var succeeded = false
        try {
            retriever.setDataSource(source.absolutePath)
            val rawW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val rawH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val rotated = rotation % 180 != 0
            val (width,height) = settings.outputDimensions(if(rotated)rawH else rawW,if(rotated)rawW else rawH)
            val fps = settings.outputFPS(if(settings.frameRate == 0) frameRate(source,retriever) else 0.0)
            val inputFps=if(interpolate)frameRate(source,retriever)else 0.0
            if(interpolate)require(inputFps>0&&inputFps<fps&&clip.start==0.0&&clip.end==clip.sourceDuration&&clip.speed==1.0&&clip.speedCurve==null){"Interpolation requires a full source and a higher target FPS"}
            // 한 장의 끝 패딩 프레임은 컨테이너의 마지막 프레임 duration 차이를 흡수합니다.
            // 프로젝트에서는 원래 영상 구간 길이까지만 사용합니다.
            val count = ceil(clip.duration*fps).toInt().coerceAtLeast(1)+1
            val bitrate = (width.toDouble()*height*fps*.12).coerceIn(1_000_000.0,160_000_000.0).toInt()
            val reserve = 128L*1024*1024
            val parent = requireNotNull(output.parentFile)
            require(parent.usableSpace >= reserve+(count/fps*bitrate/8).toLong()) { "역재생 파일 저장 공간이 부족합니다." }
            val format = MediaFormat.createVideoFormat(MIME,width,height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE,bitrate)
                setFloat(MediaFormat.KEY_FRAME_RATE,fps.toFloat())
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1)
                if (Build.VERSION.SDK_INT >= 29) setInteger(MediaFormat.KEY_MAX_B_FRAMES,0)
            }
            val codecName = MediaCodecList(MediaCodecList.REGULAR_CODECS).findEncoderForFormat(format)
                ?: error("선택한 역재생 해상도/FPS를 기기 인코더가 지원하지 않습니다.")
            val encoder = MediaCodec.createByCodecName(codecName)
            codec = encoder
            encoder.configure(format,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE)
            val encoderSurface = encoder.createInputSurface()
            surface = encoderSurface
            val gl = EncoderSurface(encoderSurface,width,height)
            drawer = gl
            encoder.start(); started = true
            val writer = MediaMuxer(output.absolutePath,MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = writer
            val info = MediaCodec.BufferInfo()
            var track = -1
            var audioTrack=-1
            if(interpolate){
                val ext=MediaExtractor();audioExtractor=ext;ext.setDataSource(source.absolutePath)
                val index=(0 until ext.trackCount).firstOrNull{ext.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true}
                if(index!=null){
                    val format=ext.getTrackFormat(index)
                    require(format.getString(MediaFormat.KEY_MIME)=="audio/mp4a-latm"){"Frame blending currently requires AAC audio"}
                    audioTrack=writer.addTrack(format);ext.selectTrack(index)
                }
            }
            var samples = 0
            suspend fun drain(eos: Boolean) {
                var last = SystemClock.elapsedRealtime()
                while (true) {
                    currentCoroutineContext().ensureActive()
                    when (val index = encoder.dequeueOutputBuffer(info,if(eos)10_000 else 0)) {
                        MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            if (!eos) return
                            check(SystemClock.elapsedRealtime()-last < 30_000) { "역재생 인코더가 응답하지 않습니다." }
                        }
                        MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(!muxerStarted)
                            track = writer.addTrack(encoder.outputFormat)
                            writer.start(); muxerStarted = true
                            last = SystemClock.elapsedRealtime()
                        }
                        else -> if (index >= 0) {
                            val end = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            try {
                                if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                                    check(muxerStarted)
                                    val buffer = requireNotNull(encoder.getOutputBuffer(index))
                                    buffer.position(info.offset); buffer.limit(info.offset+info.size)
                                    writer.writeSampleData(track,buffer,info); samples++
                                }
                            } finally { encoder.releaseOutputBuffer(index,false) }
                            last = SystemClock.elapsedRealtime()
                            if (end) return
                        }
                    }
                }
            }

            val speed = clip.speed.coerceIn(.25,10.0)
            for (i in 0 until count) {
                currentCoroutineContext().ensureActive()
                if (i%30 == 0) require(parent.usableSpace >= reserve) { "역재생 중 저장 공간이 부족합니다." }
                drain(false)
                val seconds = (if(interpolate)i/fps else clip.timeMap.sourceAt(clip.duration-(i+.5)/fps)).coerceIn(clip.start,maxOf(clip.start,clip.end-.000001))
                fun decode(t:Double):Bitmap? {
                    val time=(t.coerceIn(clip.start,maxOf(clip.start,clip.end-.000001))*1e6).toLong()
                    return if(Build.VERSION.SDK_INT>=27)retriever.getScaledFrameAtTime(time,MediaMetadataRetriever.OPTION_CLOSEST,width,height)else retriever.getFrameAtTime(time,MediaMetadataRetriever.OPTION_CLOSEST)
                }
                val frame=if(!interpolate)decode(seconds) else {
                    val index=kotlin.math.floor(seconds*inputFps)
                    val fraction=(seconds*inputFps-index).toFloat().coerceIn(0f,1f)
                    val a=requireNotNull(decode(index/inputFps))
                    if(fraction<.001f)a else {
                        val next=decode((index+1)/inputFps)
                        if(next==null)a else try{
                            Bitmap.createBitmap(a.width,a.height,Bitmap.Config.ARGB_8888).also{out->
                                val canvas=android.graphics.Canvas(out)
                                canvas.drawBitmap(a,0f,0f,null)
                                canvas.drawBitmap(next,null,android.graphics.Rect(0,0,a.width,a.height),android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG).apply{alpha=(fraction*255).toInt()})
                            }
                        }finally{a.recycle();next.recycle()}
                    }
                }
                requireNotNull(frame) { "역재생의 원본 프레임을 읽지 못했습니다." }
                var bitmap = frame
                try {
                    // 일부 장치의 retriever가 방향 미적용 프레임을 반환하면 한 번만 보정합니다.
                    if (rotated && (frame.width > frame.height) != (width > height)) {
                        bitmap = Bitmap.createBitmap(frame,0,0,frame.width,frame.height,Matrix().apply { postRotate(rotation.toFloat()) },true)
                    }
                    if (bitmap.config != Bitmap.Config.ARGB_8888) {
                        val converted = requireNotNull(bitmap.copy(Bitmap.Config.ARGB_8888,false))
                        if (bitmap !== frame) bitmap.recycle()
                        bitmap = converted
                    }
                    gl.draw(bitmap,(i*1_000_000_000.0/fps).toLong())
                } finally {
                    if (bitmap !== frame) bitmap.recycle()
                    frame.recycle()
                }
                if (i%5==0 || i==count-1) progress((i+1f)/count)
            }
            encoder.signalEndOfInputStream()
            drain(true)
            check(muxerStarted && samples == count) { "역재생 프레임 수가 선택한 설정과 일치하지 않습니다." }
            if(audioTrack>=0){
                val ext=requireNotNull(audioExtractor)
                val formatIndex=ext.sampleTrackIndex
                if(formatIndex>=0){
                    val maxInput=runCatching{ext.getTrackFormat(formatIndex).getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)}.getOrDefault(1024*1024).coerceIn(65536,8*1024*1024)
                    val buffer=ByteBuffer.allocateDirect(maxInput)
                    val audioInfo=MediaCodec.BufferInfo()
                    var last=-1L
                    while(ext.sampleTime>=0&&ext.sampleTime<clip.sourceDuration*1e6){
                        currentCoroutineContext().ensureActive();buffer.clear()
                        val size=ext.readSampleData(buffer,0);if(size<0)break
                        val t=ext.sampleTime
                        if(t>last){audioInfo.set(0,size,t,if(ext.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC!=0)MediaCodec.BUFFER_FLAG_KEY_FRAME else 0);writer.writeSampleData(audioTrack,buffer,audioInfo);last=t}
                        ext.advance()
                    }
                }
            }
            writer.stop(); muxerStarted = false
            val result = MediaMetadataRetriever()
            val duration = try {
                result.setDataSource(output.absolutePath)
                val w = result.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                val h = result.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                val d = (result.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull() ?: 0.0)/1000
                require(w == width && h == height && d+.001 >= clip.duration && abs(d-count/fps) <= maxOf(.05,2/fps)) {
                    "역재생 결과의 해상도 또는 재생 길이가 올바르지 않습니다."
                }
                d
            } finally { result.release() }
            currentCoroutineContext().ensureActive()
            succeeded = true
            return duration
        } finally {
            runCatching { drawer?.close() }
            runCatching { surface?.release() }
            if (started) runCatching { codec?.stop() }
            runCatching { codec?.release() }
            if (muxerStarted) runCatching { muxer?.stop() }
            runCatching { muxer?.release() }
            runCatching { retriever.release() };runCatching{audioExtractor?.release()}
            if (!succeeded) output.delete()
        }
    }
}

/** EGL 시간 스탬프로 24/25/30/50/60 fps 및 원본 소수 FPS를 그대로 인코더에 전달합니다. */
private class EncoderSurface(surface: Surface, private val width: Int, private val height: Int) : AutoCloseable {
    private var display = EGL14.EGL_NO_DISPLAY
    private var context = EGL14.EGL_NO_CONTEXT
    private var window = EGL14.EGL_NO_SURFACE
    private var program = 0
    private var texture = 0
    private var textureWidth = 0
    private var textureHeight = 0
    private val vertices = ByteBuffer.allocateDirect(16*4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply {
        put(floatArrayOf(-1f,-1f,0f,1f, 1f,-1f,1f,1f, -1f,1f,0f,0f, 1f,1f,1f,0f)); position(0)
    }

    init {
        try {
            display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            check(display != EGL14.EGL_NO_DISPLAY && EGL14.eglInitialize(display,IntArray(2),0,IntArray(2),0))
            val attrs = intArrayOf(EGL14.EGL_RED_SIZE,8,EGL14.EGL_GREEN_SIZE,8,EGL14.EGL_BLUE_SIZE,8,
                EGL14.EGL_RENDERABLE_TYPE,EGL14.EGL_OPENGL_ES2_BIT,EGL14.EGL_SURFACE_TYPE,EGL14.EGL_WINDOW_BIT,
                0x3142,1,EGL14.EGL_NONE)
            val configs = arrayOfNulls<android.opengl.EGLConfig>(1)
            val found = IntArray(1)
            check(EGL14.eglChooseConfig(display,attrs,0,configs,0,1,found,0) && found[0] > 0)
            val config = requireNotNull(configs[0])
            context = EGL14.eglCreateContext(display,config,EGL14.EGL_NO_CONTEXT,intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION,2,EGL14.EGL_NONE),0)
            check(context != EGL14.EGL_NO_CONTEXT)
            window = EGL14.eglCreateWindowSurface(display,config,surface,intArrayOf(EGL14.EGL_NONE),0)
            check(window != EGL14.EGL_NO_SURFACE && EGL14.eglMakeCurrent(display,window,window,context))
            val vs = shader(GLES20.GL_VERTEX_SHADER,"attribute vec2 aPosition; attribute vec2 aTex; varying vec2 vTex; void main(){gl_Position=vec4(aPosition,0.0,1.0);vTex=aTex;}")
            val fs = shader(GLES20.GL_FRAGMENT_SHADER,"precision mediump float; varying vec2 vTex; uniform sampler2D uTexture; void main(){gl_FragColor=texture2D(uTexture,vTex);}")
            program = GLES20.glCreateProgram()
            GLES20.glAttachShader(program,vs); GLES20.glAttachShader(program,fs); GLES20.glLinkProgram(program)
            GLES20.glDeleteShader(vs); GLES20.glDeleteShader(fs)
            val status = IntArray(1); GLES20.glGetProgramiv(program,GLES20.GL_LINK_STATUS,status,0)
            check(status[0] == GLES20.GL_TRUE)
            val ids = IntArray(1); GLES20.glGenTextures(1,ids,0); texture = ids[0]
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,texture)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE)
        } catch (error: Throwable) {
            close(); throw error
        }
    }

    private fun shader(kind: Int, code: String): Int {
        val id = GLES20.glCreateShader(kind)
        GLES20.glShaderSource(id,code); GLES20.glCompileShader(id)
        val status = IntArray(1); GLES20.glGetShaderiv(id,GLES20.GL_COMPILE_STATUS,status,0)
        check(status[0] == GLES20.GL_TRUE) { GLES20.glGetShaderInfoLog(id) }
        return id
    }

    fun draw(bitmap: Bitmap, timestampNs: Long) {
        GLES20.glViewport(0,0,width,height)
        GLES20.glUseProgram(program)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,texture)
        if (textureWidth == bitmap.width && textureHeight == bitmap.height) {
            GLUtils.texSubImage2D(GLES20.GL_TEXTURE_2D,0,0,0,bitmap)
        } else {
            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D,0,bitmap,0)
            textureWidth = bitmap.width; textureHeight = bitmap.height
        }
        val p = GLES20.glGetAttribLocation(program,"aPosition")
        val t = GLES20.glGetAttribLocation(program,"aTex")
        vertices.position(0); GLES20.glVertexAttribPointer(p,2,GLES20.GL_FLOAT,false,16,vertices)
        vertices.position(2); GLES20.glVertexAttribPointer(t,2,GLES20.GL_FLOAT,false,16,vertices)
        GLES20.glEnableVertexAttribArray(p); GLES20.glEnableVertexAttribArray(t)
        GLES20.glUniform1i(GLES20.glGetUniformLocation(program,"uTexture"),0)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4)
        check(GLES20.glGetError() == GLES20.GL_NO_ERROR) { "역재생 프레임 GPU 처리 실패" }
        check(EGLExt.eglPresentationTimeANDROID(display,window,timestampNs) && EGL14.eglSwapBuffers(display,window)) { "역재생 인코더 프레임 전달 실패" }
    }

    override fun close() {
        if (display == EGL14.EGL_NO_DISPLAY) return
        if (window != EGL14.EGL_NO_SURFACE && context != EGL14.EGL_NO_CONTEXT) {
            EGL14.eglMakeCurrent(display,window,window,context)
            if (texture != 0) GLES20.glDeleteTextures(1,intArrayOf(texture),0)
            if (program != 0) GLES20.glDeleteProgram(program)
        }
        EGL14.eglMakeCurrent(display,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_CONTEXT)
        if (window != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display,window)
        if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display,context)
        EGL14.eglReleaseThread() // 미리보기와 공유하는 기본 display는 종료하지 않습니다.
        display = EGL14.EGL_NO_DISPLAY
    }
}
