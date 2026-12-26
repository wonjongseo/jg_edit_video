package com.jongseowon.frameeditor.media

import com.jongseowon.frameeditor.R

import android.content.Context
import android.net.Uri
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import java.io.File
import java.util.UUID
import java.util.zip.ZipInputStream
import kotlin.math.roundToInt

/** 영상 음성 파일만 인식하며 마이크 서비스로 대체하지 않습니다. */
object SubtitleEngine {
    fun modelRoot(context: Context) = File(context.filesDir, "offline-asr-model")
    fun modelDirectory(context: Context): File? = modelRoot(context).walkTopDown().maxDepth(3).firstOrNull {
        it.isDirectory && File(it, "am/final.mdl").isFile && File(it, "conf/model.conf").isFile
    }
    suspend fun installModel(context: Context, uri: Uri) {
        val temp = File(context.filesDir, "asr-import-${UUID.randomUUID()}").apply { mkdirs() }
        try {
            var total = 0L
            val stream = context.contentResolver.openInputStream(uri) ?: error(context.getString(R.string.l10n_model_open))
            ZipInputStream(stream.buffered()).use { zip ->
                var entries = 0
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val entry = zip.nextEntry ?: break
                    require(++entries <= 20_000) { context.getString(R.string.l10n_model_files) }
                    val file = File(temp, entry.name).canonicalFile
                    require(file.path.startsWith(temp.canonicalPath + File.separator)) { context.getString(R.string.l10n_model_path) }
                    if (entry.isDirectory) file.mkdirs()
                    else {
                        file.parentFile?.mkdirs()
                        file.outputStream().use { out ->
                            val bytes = ByteArray(65536)
                            while (true) {
                                currentCoroutineContext().ensureActive()
                                val n = zip.read(bytes)
                                if (n < 0) break
                                total += n
                                require(total <= 750L * 1024 * 1024) { context.getString(R.string.l10n_model_size) }
                                out.write(bytes, 0, n)
                            }
                        }
                    }
                    zip.closeEntry()
                }
            }
            val model = temp.walkTopDown().maxDepth(3).firstOrNull {
                it.isDirectory && File(it, "am/final.mdl").isFile && File(it, "conf/model.conf").isFile
            } ?: error(context.getString(R.string.l10n_model_missing))
            // 기존 모델을 교체하기 전에 실제 네이티브 모델을 검사합니다.
            Model(model.absolutePath).use { }
            val root = modelRoot(context)
            val backup = File(context.filesDir, "asr-previous-${UUID.randomUUID()}")
            if (root.exists()) check(root.renameTo(backup))
            if (!model.renameTo(root)) { backup.renameTo(root); error(context.getString(R.string.l10n_model_save)) }
            backup.deleteRecursively()
        } finally { temp.deleteRecursively() }
    }

    private data class Word(val text: String, val start: Double, val end: Double)
    suspend fun generate(project: EditProject, clips: List<EditClip>, repository: ProjectRepository, modelPath: File,
                         progress: (Float) -> Unit, sourceFile: (EditClip) -> File = { repository.mediaFile(project, it) }): List<TextOverlay> {
        val result = mutableListOf<TextOverlay>()
        val total = clips.sumOf { it.end - it.start }.coerceAtLeast(.001)
        var processed = 0.0
        val index = MainClipIndex(project.clips)
        Model(modelPath.absolutePath).use { model ->
            for (clip in clips) {
                currentCoroutineContext().ensureActive()
                if (clip.isImage) { processed += clip.duration; continue }
                val words = mutableListOf<Word>()
                val global = index.start(clip.id) ?: continue
                Recognizer(model, 16000f).use { recognizer ->
                    recognizer.setWords(true)
                    val pcm = ByteArray(6400)
                    var pos = 0
                    var nextSample = clip.start
                    var fed = 0L
                    fun collect(json: String) {
                        val array = JSONObject(json).optJSONArray("result") ?: return
                        for (i in 0 until array.length()) {
                            val word = array.getJSONObject(i)
                            val text = word.optString("word").trim()
                            if (text.isNotEmpty()) words.add(Word(text, word.getDouble("start"), word.getDouble("end")))
                        }
                    }
                    fun flush() {
                        if (pos > 0 && recognizer.acceptWaveForm(pcm, pos)) collect(recognizer.result)
                        pos = 0
                    }
                    SmartEditor.envelope(sourceFile(clip), clip.start, clip.end, 1.0) { t, value, rate ->
                        val signed = (value * 32767).roundToInt().coerceIn(-32768, 32767)
                        // 시간 누락은 무음으로 채워 자막이 앞당겨지지 않게 합니다.
                        while (nextSample <= t + .5 / rate && nextSample < clip.end) {
                            val sample = if (t - nextSample > .04) 0 else signed
                            pcm[pos++] = sample.toByte(); pcm[pos++] = (sample shr 8).toByte()
                            nextSample += 1.0 / 16000; fed++
                            if (pos == pcm.size) { flush(); progress(((processed + nextSample - clip.start) / total).toFloat().coerceIn(0f,1f)) }
                        }
                    }
                    flush()
                    if (fed > 0) collect(recognizer.finalResult)
                }
                var group = mutableListOf<Word>()
                fun emit() {
                    if (group.isEmpty()) return
                    val begin = global + group.first().start / clip.speed
                    val end = minOf(global + clip.duration, global + group.last().end / clip.speed)
                    if (end > begin) result.add(TextOverlay(text = group.joinToString(" ") { it.text }, x = .5f, y = .83f,
                        fontSize = 22f, style = "default", start = begin, end = end, color = 0xFFFFFFFF))
                    group = mutableListOf()
                }
                for (word in words) {
                    if (group.isNotEmpty() && (word.start - group.last().end > .7 || word.end - group.first().start > 4.0 ||
                        group.sumOf { it.text.length + 1 } + word.text.length > 42)) emit()
                    group.add(word)
                }
                emit()
                processed += clip.end - clip.start
                progress((processed / total).toFloat().coerceIn(0f,1f))
            }
        }
        return result
    }
}
