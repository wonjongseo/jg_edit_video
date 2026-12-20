package com.jongseowon.frameeditor.model

import java.util.Locale
import kotlin.math.roundToLong

/** Export text layers in chronological order, excluding visual stickers. */
object SubtitleSrt {
    private fun stamp(ms:Long):String {
        return String.format(Locale.US,"%02d:%02d:%02d,%03d",ms/3600000,ms/60000%60,ms/1000%60,ms%1000)
    }
    fun encode(items:List<TextOverlay>,duration:Double):String {
        if(!duration.isFinite()||duration<=0)return ""
        val maxMs=(duration*1000).roundToLong()
        return items.asSequence().filter { !it.sticker&&it.text.isNotBlank()&&it.start.isFinite()&&it.end.isFinite() }
            .sortedBy { it.start }.mapNotNull { item ->
                val a=(item.start*1000).roundToLong().coerceIn(0,maxMs)
                val b=(item.end*1000).roundToLong().coerceIn(0,maxMs)
                val text=item.text.replace("\r\n","\n").replace('\r','\n').trim()
                    .lines().filter { it.isNotBlank() }.joinToString("\n")
                if(b<=a||text.isBlank())null else Triple(a,b,text)
            }.mapIndexed { index,(a,b,text)->"${index+1}\n${stamp(a)} --> ${stamp(b)}\n$text\n" }
            .joinToString("\n")
    }
}
