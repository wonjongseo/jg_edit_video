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
    @Test fun srtOrderBoundsAndMultiline() {
        val overlays=listOf(TextOverlay(text="다음",start=2.0,end=8.0),TextOverlay(text="첫 줄\n둘째 줄",start=-.5,end=1.25),
            TextOverlay(text="★",start=0.0,end=1.0,sticker=true))
        assertEquals("1\n00:00:00,000 --> 00:00:01,250\n첫 줄\n둘째 줄\n\n2\n00:00:02,000 --> 00:00:03,000\n다음\n",SubtitleSrt.encode(overlays,3.0))
    }
}
