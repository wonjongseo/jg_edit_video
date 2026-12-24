package com.jongseowon.frameeditor.media

import android.content.Context
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.MultipleInputVideoGraph
import androidx.media3.transformer.CompositionPlayer
import com.jongseowon.frameeditor.model.EditProject

internal fun needsMultiplePreviewInputs(project:EditProject):Boolean {
    val duration=project.duration
    if(project.videoLayers.any{it.start>=0 && it.start<duration && it.clip.duration>0}) return true
    return project.clips.zipWithNext().any{(a,b)->
        val outgoing=(a.appearance.transition=="dissolve" || a.appearance.animationOut=="fade") &&
            minOf(if(a.appearance.transition=="dissolve")a.appearance.transitionSeconds else a.appearance.animationSeconds,a.duration/2,b.duration)>=.05
        val incoming=b.appearance.animationIn=="fade" && minOf(b.appearance.animationSeconds,b.duration/2,a.duration)>=.05
        outgoing||incoming
    }
}

@UnstableApi
internal fun createPreviewPlayer(context:Context,multipleInputs:Boolean):CompositionPlayer =
    CompositionPlayer.Builder(context)
        .setPerStreamMediaProgressionEnabled(true)
        .apply { if(multipleInputs) setVideoGraphFactory(MultipleInputVideoGraph.Factory()) }
        .build()
