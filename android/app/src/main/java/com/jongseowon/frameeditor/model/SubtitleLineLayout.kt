package com.jongseowon.frameeditor.model

internal object SubtitleLineLayout {
    fun lines(text:String):List<String> = text.replace("\r\n","\n").replace(Regex("[\\r\\u000B\\u000C\\u0085\\u2028\\u2029]"),"\n").split('\n')
    fun singleLine(text:String):String = lines(text).map{it.trim()}.filter{it.isNotEmpty()}.joinToString(" ")
    suspend fun translate(text:String,translateLine:suspend (String)->String):String =
        lines(text).map{line->
            if(line.isBlank())line else singleLine(translateLine(line)).also{require(it.isNotBlank()){"Empty translation"}}
        }.joinToString("\n")
}
