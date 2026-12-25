package com.jongseowon.frameeditor.model

/** Display-only spans. Original sound remains in the video mixer until detached. */
internal data class LinkedSourceAudioSpan(val clip: EditClip, val start: Double) {
    val id: String get() = "original:" + clip.id
    val end: Double get() = start + clip.duration
    fun sourceFraction(fraction: Double): Double =
        ((clip.timeMap.sourceAt(clip.duration * fraction.coerceIn(0.0, 1.0)) - clip.start) /
            (clip.end - clip.start).coerceAtLeast(.000001)).coerceIn(0.0, 1.0)
}

internal fun linkedSourceAudioSpans(clips: List<EditClip>, hasAudio: (EditClip) -> Boolean): List<LinkedSourceAudioSpan> {
    val index = MainClipIndex(clips)
    return clips.mapNotNull { clip ->
        if (clip.isImage || clip.originalAudioDetached || clip.duration <= 0.0 || !hasAudio(clip)) null
        else index.start(clip.id)?.let { LinkedSourceAudioSpan(clip, it) }
    }
}
