package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test
import kotlin.random.Random

class AdvancedEditingTest {
    private val curve=ClipSpeedCurve(listOf(SpeedPoint(0.0,.5),SpeedPoint(3.0,2.0),SpeedPoint(6.0,1.0)),"smooth")
    @Test fun curveTimeMapRoundTripAndTrimPreserveDuration(){
        val c=EditClip(fileName="a.mp4",start=.6,end=5.6,sourceDuration=6.0,speedCurve=curve)
        for(i in 0..100){
            val source=c.start+(c.end-c.start)*i/100
            assertEquals(source,c.timeMap.sourceAt(c.timeMap.localAt(source)),1e-7)
        }
        val at=2.718
        val left=c.copy(end=at);val right=c.copy(start=at)
        assertEquals(c.duration,left.duration+right.duration,1e-7)
        assertEquals(c.timeMap.rateAt(3.1),right.timeMap.rateAt(3.1),1e-7)
        val index=MainClipIndex(listOf(c))
        assertEquals(at,index.locate(index.global(c.id,at)!!)!!.source,1e-7)
    }
    @Test fun multicamOffsetsAndReeditingAreNonDestructive(){
        val a=EditClip(fileName="a.mp4",end=6.0,sourceDuration=6.0)
        val b=EditClip(fileName="b.mp4",end=5.0,sourceDuration=5.0)
        val base=EditProject(createdAt="test",clips=listOf(a,b))
        val plan=MulticamGroup(angles=listOf(MulticamAngle(a),MulticamAngle(b,1.0)),cuts=listOf(MulticamCut(time=0.0,angleId=a.id)))
            .switch(2.0,b.id)
        assertTrue(plan.valid);assertEquals(5.0,plan.duration,1e-7)
        val rendered=plan.render()
        assertEquals(1.0,rendered[0].start,1e-7);assertEquals(3.0,rendered[0].end,1e-7)
        assertEquals(2.0,rendered[1].start,1e-7);assertEquals(5.0,rendered[1].end,1e-7)
        val applied=requireNotNull(plan.replace(base,listOf(a.id,b.id)))
        assertEquals(plan,applied.multicamGroups.single())
        assertEquals(base,ProjectSnapshot.of(base).applyTo(applied))
        val changed=applied.copy(clips=applied.clips.map{it.copy(speed=2.0)})
        val newPlan=plan.switch(1.0,b.id)
        assertNull(newPlan.replace(changed,plan.cuts.map{it.id},plan))
    }
    @Test fun audioAlignmentKnownOffsetAndSilentRejection(){
        val random=Random(8);val a=List(400){random.nextDouble(.001,.3)}
        val b=a.drop(32)
        assertEquals(1.6,MulticamAudioAlignment.estimate(a,b)!!,.001)
        assertNull(MulticamAudioAlignment.estimate(List(400){0.0},List(400){0.0}))
    }
    @Test fun freezeKeepsOriginalAndAddsDuration(){
        val clip=EditClip(fileName="a.mp4",end=6.0,sourceDuration=6.0,speedCurve=curve,
            appearance=ClipAppearance(mosaicRegions=listOf(MosaicRegion(start=1.0,end=5.0))))
        val p=EditProject(createdAt="test",clips=listOf(clip))
        val next=requireNotNull(p.insertFreeze(clip.id,3.0,"freeze.png",2.0))
        assertEquals(p.duration+2.0,next.duration,1e-6)
        assertEquals(listOf("a.mp4","freeze.png","a.mp4"),next.clips.map{it.fileName})
        assertTrue(next.clips[1].isImage);assertEquals(2.0,next.clips[1].appearance.mosaicRegions.single().end,1e-7)
        assertEquals(curve,next.clips[0].speedCurve);assertEquals(curve,next.clips[2].speedCurve)
    }
}
