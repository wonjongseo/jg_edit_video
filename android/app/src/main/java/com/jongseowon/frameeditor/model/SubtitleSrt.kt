package com.jongseowon.frameeditor.model

import java.util.Locale
import kotlin.math.roundToLong

/** Export text layers in chronological order, excluding visual stickers. */
object SubtitleSrt {
    private fun stamp(ms:Long):String {
        return String.format(Locale.US,"%02d:%02d:%02d,%03d",ms/3600000,ms/60000%60,ms/1000%60,ms%1000)
    }
    private val timing = Regex("""^(\d{2,}):([0-5]\d):([0-5]\d)[,.](\d{3})\s+-->\s+(\d{2,}):([0-5]\d):([0-5]\d)[,.](\d{3})(?:\s+.*)?$""")
    fun decode(text: String, duration: Double): List<TextOverlay> {
        require(duration.isFinite() && duration > 0)
        require(text.length <= 4_000_000) { "SRT too large" }
        val normalized = text.removePrefix("\uFEFF").replace("\r\n", "\n").replace('\r','\n').trim()
        if (normalized.isBlank()) return emptyList()
        val blocks = normalized.split(Regex("""\n[ \t]*\n+"""))
        require(blocks.size <= 10_000) { "Too many captions" }
        fun seconds(values: List<String>, offset: Int): Double =
            values[offset].toDouble()*3600 + values[offset+1].toDouble()*60 + values[offset+2].toDouble() + values[offset+3].toDouble()/1000
        return blocks.mapNotNull { block ->
            val lines=block.lines()
            val index=if(lines.first().trim().matches(Regex("""\d+"""))) 1 else 0
            val match=timing.matchEntire(lines.getOrNull(index)?.trim().orEmpty()) ?: error("Invalid SRT timecode")
            val from=seconds(match.groupValues,1)
            val to=seconds(match.groupValues,5)
            require(from.isFinite() && to.isFinite() && to>from) { "Invalid SRT duration" }
            val body=lines.drop(index+1).joinToString("\n").trim()
            require(body.isNotBlank()) { "Empty caption" }
            if(from>=duration) null else TextOverlay(text=body, x=.5f,y=.83f,start=from,end=minOf(to,duration),style="clean")
        }.sortedBy { it.start }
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
