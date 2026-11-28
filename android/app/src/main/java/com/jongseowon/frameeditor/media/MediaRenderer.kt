package com.jongseowon.frameeditor.media

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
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

    fun export(project: EditProject, output: File, onProgress: (Float) -> Unit, onComplete: (Result<File>) -> Unit) {
        val main = Handler(Looper.getMainLooper())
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
        val composition = Composition.Builder(EditedMediaItemSequence.Builder(sequenceItems).build()).build()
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
                    main.post { onProgress(1f); onComplete(Result.success(output)) }
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    if (pendingOutput != output) return
                    transformer = null
                    pendingOutput = null
                    output.delete()
                    main.post { onComplete(Result.failure(exportException)) }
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
                if (current.getProgress(progressHolder) == Transformer.PROGRESS_STATE_AVAILABLE) onProgress(progressHolder.progress / 100f)
                progressHandler.postDelayed(this, 250)
            }
        }
        progressHandler.post(progressPoll)
    }
}
