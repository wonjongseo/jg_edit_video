package com.jongseowon.frameeditor.media

import android.content.Context
import android.media.MediaMetadataRetriever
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
import com.jongseowon.frameeditor.BuildConfig
import com.jongseowon.frameeditor.R
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditProject
import java.io.File

data class ExportProgress(
    val fraction: Float? = null,
    val elapsedSeconds: Long = 0,
    val bytes: Long = 0,
    val waiting: Boolean = false,
    val peakPssBytes: Long = 0,
    val summary: String? = null,
    val diagnosticsSummary: String? = null,
)

@OptIn(UnstableApi::class)
class MediaRenderer(context: Context, private val repository: ProjectRepository) {
    private val appContext = context.applicationContext
    private var transformer: Transformer? = null

    private var pendingOutput: File? = null
    private var exportToken: Any? = null

    fun cancel() {
        val current = transformer
        val output = pendingOutput
        exportToken = null
        transformer = null
        pendingOutput = null
        try { current?.cancel() } finally { output?.delete() }
    }

    private fun readOutputDurationMs(output: File): Long? {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(output.absolutePath)
            return reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
        } finally { reader.release() }
    }

    fun export(project: EditProject, output: File, onProgress: (ExportProgress) -> Unit, onComplete: (Result<File>) -> Unit) {
        check(transformer == null) { appContext.getString(R.string.l10n_export_busy) }
        val directory = requireNotNull(output.parentFile)
        check(directory.isDirectory || directory.mkdirs()) { appContext.getString(R.string.l10n_export_folder) }
        require(project.clips.isNotEmpty() && project.duration.isFinite() && project.duration > 0) { appContext.getString(R.string.l10n_empty_export) }
        require(project.exportOptions.height in 144..4320 && project.exportOptions.bitrateMbps in 1..200 && project.exportOptions.codec in listOf("h264","hevc")) { appContext.getString(R.string.l10n_invalid_settings) }
        HdrExportPolicy.validate(project, repository, appContext)
        val reserve = 128L * 1024 * 1024
        check(ExportOutputValidation.hasSpace(project.duration, project.exportOptions.bitrateMbps, directory.usableSpace, reserve)) { appContext.getString(R.string.l10n_export_space) }
        val start = SystemClock.elapsedRealtime()
        var encodingStart = start
        var peakPss = 0L
        var thermal = -1
        var nextSample = start
        val power = appContext.getSystemService(Context.POWER_SERVICE) as PowerManager
        fun sample(now: Long, force: Boolean = false) {
            if (!BuildConfig.DEBUG || (!force && now < nextSample)) return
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
        val token = Any()
        val current = Transformer.Builder(appContext)
            .setVideoMimeType(if (project.exportOptions.codec == "hevc") MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoderFactory)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    if (exportToken !== token) return
                    exportToken = null
                    transformer = null
                    pendingOutput = null
                    val now = SystemClock.elapsedRealtime()
                    sample(now,true)
                    // Read the finalized container, not just Transformer's last sample timestamp.
                    val durationMs = runCatching { readOutputDurationMs(output) }.getOrNull()
                    val seconds = (durationMs ?: 0L) / 1000.0
                    val measuredFPS = if(seconds > 0) exportResult.videoFrameCount / seconds else 0.0
                    val fpsLimit = project.exportOptions.fpsLimit
                    val colorValid=project.exportOptions.colorMode=="sdr" || runCatching{HdrExportPolicy.matchesOutput(HdrExportPolicy.readColor(output),project.exportOptions.colorMode)}.getOrDefault(false)
                    if (colorValid && output.isFile && output.length() > 0 && exportResult.videoFrameCount > 0 && exportResult.width == expectedSize.width && exportResult.height == expectedSize.height && ExportOutputValidation.matches(project.duration, durationMs, exportResult.videoFrameCount, fpsLimit)) {
                        val bytes = android.text.format.Formatter.formatFileSize(appContext, output.length())
                        val summary = appContext.getString(R.string.export_output_summary,
                            exportResult.width, exportResult.height, measuredFPS, exportResult.videoFrameCount, seconds, bytes)
                        val diagnostics = if (BuildConfig.DEBUG) {
                            val encoding = (now - encodingStart) / 1000.0
                            val peak = if (peakPss > 0) android.text.format.Formatter.formatFileSize(appContext, peakPss)
                                else appContext.getString(R.string.export_measurement_unavailable)
                            val heat = appContext.resources.getStringArray(R.array.export_thermal_states).getOrNull(thermal)
                                ?: appContext.getString(R.string.export_measurement_unavailable)
                            appContext.getString(R.string.export_diagnostics_summary,
                                (encodingStart - start) / 1000.0, encoding, if (encoding > 0) seconds / encoding else 0.0, peak, heat)
                        } else null
                        onProgress(ExportProgress(1f, (now-start)/1000, output.length(), peakPssBytes = peakPss,
                            summary = summary, diagnosticsSummary = diagnostics))
                        onComplete(Result.success(output))
                    } else {
                        output.delete()
                        val message=appContext.getString(R.string.l10n_export_invalid)
                        val details="expected=${expectedSize.width}x${expectedSize.height}/${project.duration}s, actual=${exportResult.width}x${exportResult.height}/${seconds}s, frames=${exportResult.videoFrameCount}, fps=$measuredFPS, ceiling=$fpsLimit, color=$colorValid"
                        android.util.Log.e("FrameExport",details)
                        onComplete(Result.failure(IllegalStateException(if(BuildConfig.DEBUG)"$message ($details)"else message)))
                    }
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    if (exportToken !== token) return
                    exportToken = null
                    transformer = null
                    pendingOutput = null
                    output.delete()
                    onComplete(Result.failure(exportException))
                }
            })
            .build()
        transformer = current
        pendingOutput = output
        exportToken = token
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
                        onComplete(Result.failure(IllegalStateException(appContext.getString(R.string.l10n_export_space_lost))))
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
