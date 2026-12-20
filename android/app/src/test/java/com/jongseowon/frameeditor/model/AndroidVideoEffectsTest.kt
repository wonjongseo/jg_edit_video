package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class AndroidVideoEffectsTest {
    @Test fun stackAndTimeRange() {
        val a=AndroidVideoEffects.toggle(emptyList(),"camcorder_vhs",2.0,8.0)
        val b=AndroidVideoEffects.toggle(a,"rgb_split",2.0,8.0)
        assertEquals(2,b.size)
        assertNotNull(b.first().camcorder)
        assertFalse(b.first().activeAt(1.99))
        assertTrue(b.first().activeAt(2.0))
        assertFalse(b.first().activeAt(8.0))
        assertEquals(1.0,b.first().effectTime(4.0,2.0),.00001)
        assertEquals(listOf("rgb_split"),AndroidVideoEffects.toggle(b,"camcorder_vhs",2.0,8.0).map { it.kind })
    }
    @Test fun fixedStampAndBounds() {
        val c=AndroidCamcorderSettings.sample
        assertEquals(listOf("PM 12:00","JAN. 01 2000"),c.stampLines())
        assertEquals(listOf("PM 12:00"),c.copy(showDate=false).stampLines())
        assertEquals(emptyList<String>(),c.copy(showDate=false,showTime=false).stampLines())
        assertEquals(.65f,c.copy(noise=Float.NaN).noiseAmount,0f)
        assertEquals(1f,c.copy(noise=3f).noiseAmount,0f)
    }
    @Test fun scopeKeepsOtherEffectsAndReverseMapsRange() {
        val first=EditClip(fileName="a.mp4",start=2.0,end=8.0,sourceDuration=10.0)
        val other=EditClip(fileName="b.mp4",start=0.0,end=12.0,sourceDuration=12.0,
            appearance=ClipAppearance(videoEffects=AndroidVideoEffects.toggle(emptyList(),"vhs",0.0,12.0)))
        val project=EditProject(createdAt="2026-12-20",clips=listOf(first,other))
        val item=AndroidClipEffect(kind="camcorder_vhs",sourceStart=3.0,sourceEnd=5.0,camcorder=AndroidCamcorderSettings.sample)
        val result=project.applyVideoEffects(first,first.appearance.copy(videoEffects=listOf(item)),true)
        assertTrue(project.clips.first().appearance.videoEffects.isEmpty())
        assertEquals(listOf("vhs","camcorder_vhs"),result.clips[1].appearance.videoEffects.map { it.kind })
        assertEquals(2.0,result.clips[1].appearance.videoEffects.last().sourceStart,.00001)
        val reversed=result.clips.first().reversed("rev.mp4",6.0)
        assertEquals(3.0,reversed.appearance.videoEffects.first().sourceStart,.00001)
        assertEquals(5.0,reversed.appearance.videoEffects.first().sourceEnd,.00001)
    }
    @Test fun compressionProfiles() {
        val base=ExportOptions(codec="hevc")
        assertTrue(base.qualityPreset("small").bitrateMbps<base.qualityPreset("balanced").bitrateMbps)
        assertTrue(base.qualityPreset("high").bitrateMbps>base.qualityPreset("balanced").bitrateMbps)
        assertEquals("hevc",base.qualityPreset("small").codec)
    }
}
