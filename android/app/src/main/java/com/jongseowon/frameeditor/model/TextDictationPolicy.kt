package com.jongseowon.frameeditor.model

// 매 부분 결과는 전체 가설이므로 최초 입력에 합칩니다.
object TextDictationPolicy {
    fun appending(transcript: String, original: String): String {
        val text = transcript.trim()
        if (text.isEmpty()) return original
        if (original.isEmpty()) return text
        return original + (if (original.last().isWhitespace()) "" else " ") + text
    }
}
