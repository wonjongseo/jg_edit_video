package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
import kotlinx.coroutines.runBlocking
class DrawingAndTranslationTest {
    @Test fun preservesExplicitBreaksAndBlankLines()=runBlocking {
        val calls=mutableListOf<String>()
        val result=SubtitleLineLayout.translate("\nfirst\r\n\nsecond\n"){calls+=it;"$it\ntranslated"}
        assertEquals("\nfirst translated\n\nsecond translated\n",result)
        assertEquals(listOf("first","second"),calls)
        assertEquals("one translated",SubtitleLineLayout.translate("one"){"one\ntranslated"})
    }
}
