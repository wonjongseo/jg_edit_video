package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class AudioAndSrtParityTest {
    @Test fun audioGainSurvivesSplit() {
        val a=AudioLayer(fileName="voice.wav",name="voice",sourceDuration=10.0,sourceStart=2.0,sourceEnd=8.0,start=1.0)
            .withGainKey(2.0,0f).withGainKey(6.0,2f)
        assertEquals(1f,a.gainEvaluator().gainAt(4.0),.0001f)
        val split=a.split(3.0)!!
        assertEquals(1f,split.second.gainEvaluator().gainAt(split.second.sourceStart),.0001f)
        assertEquals(a.gainKeys,split.first.gainKeys)
        assertEquals(2f,a.gainEvaluator().gainAt(8.0),.0001f)
    }
    @Test fun srtImportRoundTripAndRejectInvalid() {
        val source="\uFEFF2\r\n00:00:02,000 --> 00:00:08,000\r\n次\r\n\r\n1\r\n00:00:00,250 --> 00:00:01,250\r\n첫 줄\r\nSecond line\r\n"
        val parsed=SubtitleSrt.decode(source,3.0)
        assertEquals(2,parsed.size)
        assertEquals("첫 줄\nSecond line",parsed.first().text)
        assertEquals(.25,parsed.first().start,.0001)
        assertEquals(3.0,parsed.last().end,.0001)
        val roundTrip=SubtitleSrt.decode(SubtitleSrt.encode(parsed,3.0),3.0)
        assertEquals(parsed.map { Triple(it.start,it.end,it.text) },roundTrip.map { Triple(it.start,it.end,it.text) })
        assertTrue(runCatching { SubtitleSrt.decode("1\n00:00:05,000 --> 00:00:01,000\ninvalid",10.0) }.isFailure)
        assertTrue(runCatching { SubtitleSrt.decode("not a subtitle",3.0) }.isFailure)
        assertTrue(SubtitleSrt.decode("1\n00:00:05,000 --> 00:00:06,000\nOutside",3.0).isEmpty())
    }
    @Test fun srtOrderBoundsAndMultiline() {
        val overlays=listOf(TextOverlay(text="다음",start=2.0,end=8.0),TextOverlay(text="첫 줄\n둘째 줄",start=-.5,end=1.25),
            TextOverlay(text="★",start=0.0,end=1.0,sticker=true))
        assertEquals("1\n00:00:00,000 --> 00:00:01,250\n첫 줄\n둘째 줄\n\n2\n00:00:02,000 --> 00:00:03,000\n다음\n",SubtitleSrt.encode(overlays,3.0))
    }
}
