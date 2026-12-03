package com.jongseowon.frameeditor.media

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.graphics.Bitmap
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.currentCoroutineContext
import java.io.File
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.sqrt
import kotlin.math.roundToInt

data class AnalysisBin(val start: Double, val end: Double, val rms: Double)
data class EditSpan(val start: Double, val end: Double)
enum class SmartMode(val title: String) {
    SILENCE("무음·저음량 구간 제거"), SOUND("음량 급상승 분할"),
    BEAT("음악 박자 추정 분할"), HIGHLIGHT("화면·음량 변화 구간 추출");

    companion object {
        const val SECTION_TITLE = "분석 기반 편집"
    }

    val noCandidateMessage: String get() = when (this) {
        SILENCE -> "제거할 무음·저음량 구간을 찾지 못했습니다. 전체가 조용하거나 제거 기준을 충족하지 않으면 삭제하지 않습니다."
        SOUND -> "분할할 만큼 뚜렷한 음량 급상승 지점을 찾지 못했습니다."
        BEAT -> "반복되는 박자를 추정할 수 없습니다. 선택 구간에 일정한 리듬이 있는 소리를 넣고 다시 분석해 주세요."
        HIGHLIGHT -> "추출할 만큼 뚜렷한 화면·음량 변화 구간을 찾지 못했습니다."
    }
}

object SmartEditor {
    /** 분석할 오디오 없음, 후보 없음 및 변경이 없는 후보를 구별합니다. */
    fun noChangeReason(bins: List<AnalysisBin>, mode: SmartMode, spans: List<EditSpan>, from: Double, to: Double): String? {
        if (bins.isEmpty() && mode != SmartMode.HIGHLIGHT) {
            return if (mode == SmartMode.BEAT) "선택 구간의 오디오 믹스에 분석할 소리가 없습니다."
                else "선택한 영상에서 원본 오디오를 읽을 수 없습니다. 원본 소리가 있는 구간을 선택해 주세요."
        }
        if (spans.isEmpty()) return mode.noCandidateMessage
        val removesTime = mode == SmartMode.SILENCE || mode == SmartMode.HIGHLIGHT
        val removed = to - from - spans.sumOf { it.end - it.start }
        if (if (removesTime) removed <= .000001 else spans.size < 2) return mode.noCandidateMessage
        return null
    }

    /** 전체 PCM을 보관하지 않고 압축 오디오를 순차 디코딩합니다. */
    suspend fun envelope(file: File, from: Double, to: Double, step: Double = .05, pcmFrame: ((Double, Double, Int) -> Unit)? = null): List<AnalysisBin> {
        require(from >= 0 && to > from && step > 0)
        val interval = maxOf(step, (to - from) / 200_000)
        val count = kotlin.math.ceil((to - from) / interval).toInt().coerceAtLeast(1)
        val squares = DoubleArray(count); val samples = LongArray(count)
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        try {
            extractor.setDataSource(file.absolutePath)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return emptyList()
            val format = extractor.getTrackFormat(track)
            extractor.selectTrack(track)
            extractor.seekTo((from * 1_000_000).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val codec = MediaCodec.createDecoderByType(requireNotNull(format.getString(MediaFormat.KEY_MIME)))
            decoder = codec
            codec.configure(format, null, null, 0); codec.start()
            val info = MediaCodec.BufferInfo()
            var inputDone = false; var outputDone = false
            var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var idle = 0
            while (!outputDone) {
                currentCoroutineContext().ensureActive()
                var progressed = false
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(5_000)
                    if (index >= 0) {
                        val buffer = requireNotNull(codec.getInputBuffer(index)); buffer.clear()
                        val time = extractor.sampleTime
                        val size = if (time < 0 || time > (to * 1_000_000).toLong()) -1 else extractor.readSampleData(buffer, 0)
                        if (size < 0) { codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                        else { codec.queueInputBuffer(index, 0, size, time, 0); extractor.advance() }
                        progressed = true
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 5_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val out = codec.outputFormat; sampleRate = out.getInteger(MediaFormat.KEY_SAMPLE_RATE); channels = out.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    val encoding = if (out.containsKey(MediaFormat.KEY_PCM_ENCODING)) out.getInteger(MediaFormat.KEY_PCM_ENCODING) else android.media.AudioFormat.ENCODING_PCM_16BIT
                    require(encoding == android.media.AudioFormat.ENCODING_PCM_16BIT) { "지원하지 않는 PCM 형식입니다." }
                    progressed = true
                } else if (index >= 0) {
                    try {
                        val buffer = requireNotNull(codec.getOutputBuffer(index)).duplicate().order(ByteOrder.nativeOrder())
                        buffer.position(info.offset); buffer.limit(info.offset + info.size)
                        var frame = 0
                        while (buffer.remaining() >= 2 * channels) {
                            val t = info.presentationTimeUs / 1_000_000.0 + frame.toDouble() / sampleRate
                            val bin = ((t - from) / interval).toInt()
                            var mono = 0.0
                            repeat(channels) {
                                val value = buffer.short / 32768.0
                                mono += value
                                if (t >= from && t < to && bin in squares.indices) { squares[bin] += value * value; samples[bin]++ }
                            }
                            if (t >= from && t < to) pcmFrame?.invoke(t, mono / channels, sampleRate)
                            frame++
                        }
                        outputDone = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    } finally { codec.releaseOutputBuffer(index, false) }
                    progressed = true
                }
                idle = if (progressed) 0 else idle + 1
                check(idle < 1500) { "오디오 디코더가 응답하지 않습니다." }
            }
        } finally { runCatching { decoder?.stop() }; decoder?.release(); extractor.release() }
        // 실제 디코딩된 샘플이 없다면 무음으로 오인하지 않습니다.
        if (samples.none { it > 0 }) return emptyList()
        return squares.indices.map { i -> AnalysisBin(from + i * interval, minOf(to, from + (i + 1) * interval),
            if (samples[i] > 0) sqrt(squares[i] / samples[i]) else 0.0) }
    }

    fun propose(bins: List<AnalysisBin>, mode: SmartMode, from: Double, to: Double): List<EditSpan> {
        if (bins.isEmpty()) return emptyList()
        val average = bins.map { it.rms }.average()
        val threshold = maxOf(.012, average * .18)
        return when (mode) {
            SmartMode.SILENCE -> {
                val spans = mutableListOf<EditSpan>()
                var start: Double? = null
                for (bin in bins) {
                    if (bin.rms >= threshold) { if (start == null) start = bin.start }
                    else if (start != null) { spans.add(EditSpan(maxOf(from, start - .08), minOf(to, bin.start + .08))); start = null }
                }
                if (start != null) spans.add(EditSpan(maxOf(from, start - .08), to))
                merge(spans, .35).filter { it.end - it.start >= .12 }
            }
            SmartMode.SOUND, SmartMode.BEAT -> {
                var last = from
                val peaks = mutableListOf<Double>()
                for (i in 1 until bins.lastIndex) {
                    val bin = bins[i]
                    val previous = bins[i - 1].rms
                    val onset = bin.rms - previous
                    if (bin.rms >= maxOf(.025, average) && onset > maxOf(.012, average * .35) &&
                        bin.start - last >= if (mode == SmartMode.BEAT) .25 else .5) {
                        peaks.add(bin.start); last = bin.start
                    }
                }
                if (mode == SmartMode.BEAT && peaks.size >= 3) {
                    val periods = peaks.zipWithNext { a,b -> b - a }.filter { it in .27..1.0 }.sorted()
                    if (periods.isEmpty()) return emptyList()
                    val period = periods[periods.size / 2]
                    val boundaries = generateSequence(peaks.first()) { it + period }.takeWhile { it < to - .1 }.filter { it > from + .1 }.toList()
                    (listOf(from) + boundaries + to).zipWithNext(::EditSpan)
                } else if (mode == SmartMode.SOUND && peaks.isNotEmpty()) (listOf(from) + peaks.filter { it < to - .05 } + to).zipWithNext(::EditSpan)
                else emptyList()
            }
            SmartMode.HIGHLIGHT -> merge(bins.sortedByDescending { it.rms }.take((bins.size * .18).roundToInt().coerceAtLeast(1))
                .map { EditSpan(maxOf(from, it.start - .6), minOf(to, it.end + .6)) }, .25)
        }
    }

    /** 무음 영상도 최대 600개의 축소 프레임으로 움직임을 분석합니다. */
    suspend fun activity(file: File, from: Double, to: Double, audio: List<AnalysisBin>): List<AnalysisBin> {
        val retriever = MediaMetadataRetriever()
        val result = mutableListOf<AnalysisBin>()
        val step = maxOf(.5, (to - from) / 600)
        try {
            retriever.setDataSource(file.absolutePath)
            var previous: IntArray? = null
            var t = from
            while (t < to) {
                currentCoroutineContext().ensureActive()
                val frame = if (android.os.Build.VERSION.SDK_INT < 27) retriever.getFrameAtTime((t * 1_000_000).toLong(), MediaMetadataRetriever.OPTION_CLOSEST_SYNC) else retriever.getScaledFrameAtTime((t * 1_000_000).toLong(), MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 32, 32)
                if (frame != null) {
                    val small = Bitmap.createScaledBitmap(frame, 32, 32, true)
                    val pixels = IntArray(1024); small.getPixels(pixels, 0, 32, 0, 0, 32, 32)
                    if (small !== frame) small.recycle()
                    frame.recycle()
                    fun luminance(pixel: Int) = ((pixel shr 16 and 255) * 3 + (pixel shr 8 and 255) * 6 + (pixel and 255)) / 10
                    val motion = previous?.let { old -> pixels.indices.sumOf { abs(luminance(old[it]) - luminance(pixels[it])) } / (1024.0 * 255) } ?: 0.0
                    val sound = audio.getOrNull(((t - from) / (audio.firstOrNull()?.let { it.end - it.start } ?: 1.0)).toInt())?.rms ?: 0.0
                    result.add(AnalysisBin(t, minOf(to, t + step), motion + sound)); previous = pixels
                }
                t += step
            }
        } finally { retriever.release() }
        return result.filter { it.rms > .001 }
    }

    private fun merge(spans: List<EditSpan>, gap: Double): List<EditSpan> {
        val result = mutableListOf<EditSpan>()
        for (span in spans.sortedBy { it.start }) {
            val last = result.lastOrNull()
            if (last != null && span.start <= last.end + gap) result[result.lastIndex] = last.copy(end = maxOf(last.end, span.end))
            else result.add(span)
        }
        return result
    }

    /** 선택 클립만 교체하며 원본 시간 키를 유지하고 내부 전환은 제거합니다. */
    fun apply(project: EditProject, clip: EditClip, spans: List<EditSpan>): EditProject {
        require(spans.isNotEmpty() && spans.all { it.start >= clip.start && it.end <= clip.end && it.end - it.start > .01 })
        require(spans.zipWithNext().all { (a,b) -> a.end <= b.start + .000001 })
        val position = project.clips.indexOf(clip); require(position >= 0)
        val replacement = spans.mapIndexed { i, span -> clip.copy(id = if (i == 0) clip.id else java.util.UUID.randomUUID().toString().uppercase(),
            start = span.start, end = span.end, appearance = clip.appearance.copy(transition = if (i == spans.lastIndex) clip.appearance.transition else "none")) }
        return project.copy(clips = project.clips.toMutableList().apply { removeAt(position); addAll(position, replacement) })
    }
}
