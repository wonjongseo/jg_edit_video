package com.jongseowon.frameeditor.media

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.Build
import android.os.Debug
import android.os.PowerManager
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditProject
import java.io.File
import java.util.Locale

data class ExportProgress(
    val fraction: Float? = null,
    val elapsedSeconds: Long = 0,
    val bytes: Long = 0,
    val waiting: Boolean = false,
    val peakPssBytes: Long = 0,
    val summary: String? = null,
)

@OptIn(UnstableApi::class)
class MediaRenderer(context: Context, private val repository: ProjectRepository) {
    private val appContext = context.applicationContext
    private var transformer: Transformer? = null

    private var pendingOutput: File? = null

    fun cancel() {
        val current = transformer
        transformer = null
        current?.cancel()
        pendingOutput?.delete()
        pendingOutput = null
    }

    fun export(project: EditProject, output: File, onProgress: (ExportProgress) -> Unit, onComplete: (Result<File>) -> Unit) {
        check(transformer == null) { "이미 내보내는 중입니다." }
        val directory = requireNotNull(output.parentFile)
        check(directory.isDirectory || directory.mkdirs()) { "내보내기 폴더를 만들지 못했습니다." }
        val reserve = 128L * 1024 * 1024
        val estimatedBytes = (project.duration * (project.exportOptions.bitrateMbps * 1_000_000L + 256_000) / 8).toLong()
        check(directory.usableSpace >= reserve + estimatedBytes) { "예상 출력 파일을 저장할 공간이 부족합니다." }
        val start = SystemClock.elapsedRealtime()
        var encodingStart = start
        var peakPss = 0L
        var thermal = -1
        var nextSample = start
        val power = appContext.getSystemService(Context.POWER_SERVICE) as PowerManager
        fun sample(now: Long, force: Boolean = false) {
            if (!force && now < nextSample) return
            nextSample = now + 2000
            peakPss = maxOf(peakPss, Debug.getPss()*1024L)
            if (Build.VERSION.SDK_INT >= 29) thermal = maxOf(thermal,power.currentThermalStatus)
        }
        sample(start)
        var lastActivity = start
        var lastProgress: Float? = null
        var lastBytes = 0L
        var nextDiskCheck = start
        onProgress(ExportProgress())
        val expectedSize = repository.canvasSize(project, project.exportOptions.height)
        val composition = ProjectComposition.build(project, repository, preview = false)
        val settings = VideoEncoderSettings.Builder().setBitrate(project.exportOptions.bitrateMbps * 1_000_000).build()
        val encoderFactory = DefaultEncoderFactory.Builder(appContext)
            .setRequestedVideoEncoderSettings(settings)
            .setEnableFallback(false)
            .build()
        val current = Transformer.Builder(appContext)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoderFactory)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    if (pendingOutput != output) return
                    transformer = null
                    pendingOutput = null
                    val now = SystemClock.elapsedRealtime()
                    sample(now,true)
                    val seconds = exportResult.approximateDurationMs / 1000.0
                    val measuredFPS = if(seconds > 0) exportResult.videoFrameCount / seconds else 0.0
                    val fpsLimit = project.exportOptions.fpsLimit
                    if (output.isFile && output.length() > 0 && exportResult.videoFrameCount > 0 && exportResult.width == expectedSize.width && exportResult.height == expectedSize.height && kotlin.math.abs(exportResult.approximateDurationMs - project.duration * 1000) < maxOf(1000.0, project.duration * 5.0) && (fpsLimit <= 0 || measuredFPS <= fpsLimit+maxOf(0.5,2/seconds.coerceAtLeast(.001)))) {
                        val encoding = (now-encodingStart)/1000.0
                        val peak = if (peakPss > 0) android.text.format.Formatter.formatFileSize(appContext,peakPss) else "측정 불가"
                        val heat = listOf("정상","약함","보통","심함","위험","비상","종료").getOrNull(thermal) ?: "측정 불가"
                        val bytes = android.text.format.Formatter.formatFileSize(appContext,output.length())
                        val summary = String.format(Locale.US,
                            "결과: %d×%d · 약 %.2f fps (%d 프레임) · %.2f초 · %s\n준비 %.1f초 · 인코딩/대기 %.1f초\n인코딩 기준 실시간 대비 %.2f배 · 관측 최대 PSS %s · 최고 발열 상태 %s",
                            exportResult.width,exportResult.height,measuredFPS,exportResult.videoFrameCount,seconds,bytes,
                            (encodingStart-start)/1000.0,encoding,if(encoding>0)seconds/encoding else 0.0,peak,heat)
                        onProgress(ExportProgress(1f, (now-start)/1000, output.length(),peakPssBytes=peakPss,summary=summary))
                        onComplete(Result.success(output))
                    } else {
                        output.delete()
                        onComplete(Result.failure(IllegalStateException("출력 영상의 크기, 프레임 속도 또는 재생 길이가 올바르지 않습니다.")))
                    }
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    if (pendingOutput != output) return
                    transformer = null
                    pendingOutput = null
                    output.delete()
                    onComplete(Result.failure(exportException))
                }
            })
            .build()
        transformer = current
        pendingOutput = output
        try {
            encodingStart = SystemClock.elapsedRealtime()
            current.start(composition, output.absolutePath)
        } catch (failure: Exception) {
            cancel()
            onComplete(Result.failure(failure))
            return
        }
        val progressHolder = androidx.media3.transformer.ProgressHolder()
        val progressHandler = Handler(Looper.getMainLooper())
        val progressPoll = object : Runnable {
            override fun run() {
                if (transformer !== current) return
                val now = SystemClock.elapsedRealtime()
                sample(now)
                val state = current.getProgress(progressHolder)
                val fraction = if (state == Transformer.PROGRESS_STATE_AVAILABLE) progressHolder.progress / 100f else null
                val bytes = output.length()
                if ((fraction ?: 0f) > (lastProgress ?: 0f) || bytes > lastBytes) lastActivity = now
                if (fraction != null) lastProgress = maxOf(fraction, lastProgress ?: 0f)
                lastBytes = maxOf(bytes, lastBytes)
                if (now >= nextDiskCheck) {
                    nextDiskCheck = now + 5000
                    if (directory.usableSpace < reserve) {
                        cancel()
                        onComplete(Result.failure(IllegalStateException("내보내기 중 저장 공간이 부족해졌습니다.")))
                        return
                    }
                }
                onProgress(ExportProgress(lastProgress, (now - start) / 1000, lastBytes, now - lastActivity >= 90_000L,peakPss))
                progressHandler.postDelayed(this, 500)
            }
        }
        progressHandler.post(progressPoll)
    }
}
