package com.jongseowon.frameeditor.media

import android.content.Context
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.MultipleInputVideoGraph
import androidx.media3.transformer.CompositionPlayer
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.resolvedTransitions

internal fun needsMultiplePreviewInputs(project:EditProject):Boolean {
    val duration=project.duration
    if(project.videoLayers.any{it.start>=0 && it.start<duration && it.clip.duration>0}) return true
    return resolvedTransitions(project.clips).any{it!=null&&it.duration>=.001}
}

@UnstableApi
internal fun createPreviewPlayer(context:Context,multipleInputs:Boolean):CompositionPlayer =
    CompositionPlayer.Builder(context)
        .setPerStreamMediaProgressionEnabled(true)
        .apply { if(multipleInputs) setVideoGraphFactory(MultipleInputVideoGraph.Factory()) }
        .build()
