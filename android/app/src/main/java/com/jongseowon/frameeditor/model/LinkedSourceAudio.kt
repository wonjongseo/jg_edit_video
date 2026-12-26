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

/** Source ownership prevents reconnecting an unrelated import of the same file. Legacy
 * projects may reconnect only if exactly one detached video and one unowned audio match. */
internal fun EditProject.reconnectOriginalAudio(audioId:String):EditProject? {
    val audioLayer=audio.firstOrNull{it.id==audioId}?:return null
    // 원본 연결 모델이 보존하지 못하는 독립 레이어 설정은 재연결 전 해제해야 한다.
    if(audioLayer.voice||audioLayer.duckUnderVoice)return null
    val index=MainClipIndex(clips)
    fun matches(c:EditClip):Boolean=c.originalAudioDetached&&!c.isImage&&c.speedCurve==null&&
        c.fileName==audioLayer.fileName&&kotlin.math.abs(c.start-audioLayer.sourceStart)<.001&&
        kotlin.math.abs(c.end-audioLayer.sourceEnd)<.001&&kotlin.math.abs(c.speed-audioLayer.playbackSpeed)<.001&&
        kotlin.math.abs((index.start(c.id)?:Double.NEGATIVE_INFINITY)-audioLayer.start)<.001
    val owner=if(audioLayer.originalClipId!=null)clips.singleOrNull{it.id==audioLayer.originalClipId&&matches(it)}
        else clips.singleOrNull(::matches)
    owner?:return null
    if(audio.any{it.id!=audioId&&(it.originalClipId==owner.id||
        (audioLayer.originalClipId==null&&it.originalClipId==null&&it.fileName==audioLayer.fileName&&
            kotlin.math.abs(it.start-audioLayer.start)<.001&&kotlin.math.abs(it.sourceStart-audioLayer.sourceStart)<.001&&
            kotlin.math.abs(it.sourceEnd-audioLayer.sourceEnd)<.001))})return null
    val updated=owner.copy(originalAudioDetached=false,appearance=owner.appearance.copy(
        volume=audioLayer.volume,fadeIn=audioLayer.fadeIn,fadeOut=audioLayer.fadeOut,originalGainKeys=audioLayer.gainKeys,noiseThreshold=audioLayer.noiseThreshold,pitchSemitones=audioLayer.pitchSemitones))
    return copy(clips=clips.map{if(it.id==owner.id)updated else it},audio=audio.filterNot{it.id==audioId})
}

internal fun ClipAppearance.withOriginalGainKey(source:Double,gain:Float):ClipAppearance =
    if(!source.isFinite()||!gain.isFinite())this else copy(originalGainKeys=(originalGainKeys.filterNot{kotlin.math.abs(it.sourceTime-source)<=.001}+
        AudioGainKey(source,gain.coerceIn(0f,2f))).sortedBy{it.sourceTime})
