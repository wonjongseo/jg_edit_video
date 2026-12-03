package com.jongseowon.frameeditor.model

import org.junit.Assert.assertEquals
import org.junit.Test

class TextDictationPolicyTest {
    @Test fun preservesExistingTextAndWhitespace() {
        assertEquals("제목 안녕하세요", TextDictationPolicy.appending("  안녕하세요 ", "제목"))
        assertEquals("제목\n안녕하세요", TextDictationPolicy.appending("안녕하세요", "제목\n"))
    }
    @Test fun partialHypothesesReplaceRatherThanAccumulate() {
        val original = "영상:"
        assertEquals("영상: 안녕", TextDictationPolicy.appending("안녕", original))
        assertEquals("영상: 안녕하세요", TextDictationPolicy.appending("안녕하세요", original))
    }
    @Test fun emptyInputDoesNotEraseDraft() {
        assertEquals("원본", TextDictationPolicy.appending("  ", "원본"))
        assertEquals("새 문장", TextDictationPolicy.appending("새 문장", ""))
    }
}
