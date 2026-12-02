package com.jongseowon.frameeditor.media

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.Effects
import androidx.media3.effect.OverlayEffect
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditProject
import java.io.File

data class ExportProgress(
    val fraction: Float? = null,
    val elapsedSeconds: Long = 0,
    val bytes: Long = 0,
    val waiting: Boolean = false,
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
        check(directory.usableSpace >= reserve) { "내보내기에 필요한 저장 공간이 부족합니다." }
        val start = SystemClock.elapsedRealtime()
        var lastActivity = start
        var lastProgress: Float? = null
        var lastBytes = 0L
        var nextDiskCheck = start
        onProgress(ExportProgress())
        val sequenceItems = project.clips.map { clip ->
            val file = repository.mediaFile(project, clip)
            check(file.isFile) { "프로젝트 영상 파일을 찾을 수 없습니다: ${clip.fileName}" }
            val mediaItem = MediaItem.Builder().setUri(Uri.fromFile(file)).setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs((clip.start * 1000).toLong())
                    .setEndPositionMs((clip.end * 1000).toLong())
                    .build(),
            ).build()
            EditedMediaItem.Builder(mediaItem)
                .setSpeed(object : SpeedProvider {
                    override fun getSpeed(timeUs: Long): Float = clip.speed.toFloat()
                    override fun getNextSpeedChangeTimeUs(timeUs: Long): Long = androidx.media3.common.C.TIME_UNSET
                })
                .build()
        }
        val compositionBuilder = Composition.Builder(EditedMediaItemSequence.Builder(sequenceItems).build())
        if (project.overlays.isNotEmpty()) {
            // 전체 Composition 시간축에서 텍스트 및 키를 평가합니다.
            compositionBuilder.setEffects(Effects(emptyList(), listOf(OverlayEffect(listOf(ProjectTextOverlay(project.overlays))))))
        }
        val composition = compositionBuilder.build()
        val settings = VideoEncoderSettings.Builder().setBitrate(12_000_000).build()
        val encoderFactory = DefaultEncoderFactory.Builder(appContext)
            .setRequestedVideoEncoderSettings(settings)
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
                    if (output.isFile && output.length() > 0) {
                        onProgress(ExportProgress(1f, (SystemClock.elapsedRealtime() - start) / 1000, output.length()))
                        onComplete(Result.success(output))
                    } else {
                        output.delete()
                        onComplete(Result.failure(IllegalStateException("출력 영상 파일이 비어 있습니다.")))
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
                onProgress(ExportProgress(lastProgress, (now - start) / 1000, lastBytes, now - lastActivity >= 90_000L))
                progressHandler.postDelayed(this, 500)
            }
        }
        progressHandler.post(progressPoll)
    }
}
