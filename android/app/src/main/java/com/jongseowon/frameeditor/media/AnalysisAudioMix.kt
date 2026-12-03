package com.jongseowon.frameeditor.media

import android.content.Context
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.*
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditProject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** 분석용 믹스는 임시 AAC 파일을 사용하며 취소/실패 시 삭제합니다. */
@UnstableApi
object AnalysisAudioMix {
    suspend fun render(context: Context, repository: ProjectRepository, project: EditProject): File =
        withContext(Dispatchers.Main.immediate) {
            val output = File(context.cacheDir, "mix-${java.util.UUID.randomUUID()}.m4a")
            suspendCancellableCoroutine { continuation ->
                var transformer: Transformer? = null
                try {
                    val composition = ProjectComposition.buildAudio(project, repository)
                    val instance = Transformer.Builder(context).setAudioMimeType(MimeTypes.AUDIO_AAC)
                        .addListener(object : Transformer.Listener {
                            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                                if (!continuation.isActive) { output.delete(); return }
                                if (output.length() > 0) continuation.resume(output) { _, file, _ -> file.delete() }
                                else { output.delete(); continuation.resumeWithException(IllegalStateException("오디오 믹스가 비어 있습니다.")) }
                            }
                            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                                output.delete()
                                if (continuation.isActive) continuation.resumeWithException(exportException)
                            }
                        }).build()
                    transformer = instance
                    continuation.invokeOnCancellation {
                        android.os.Handler(android.os.Looper.getMainLooper()).post { transformer?.cancel(); output.delete() }
                    }
                    instance.start(composition, output.absolutePath)
                } catch (e: Exception) {
                    transformer?.cancel(); output.delete()
                    if (continuation.isActive) continuation.resumeWithException(e)
                }
            }
        }
}
