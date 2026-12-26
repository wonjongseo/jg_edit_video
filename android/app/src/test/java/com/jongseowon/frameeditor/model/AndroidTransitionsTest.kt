package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
class AndroidTransitionsTest{
    private fun clip(id:String,duration:Double=2.0)=EditClip(id=id,fileName="$id.mp4",end=duration,sourceDuration=duration)
    @Test fun catalogueTimingAndTargets(){
        assertEquals(48,AndroidTransitionCatalog.ids.size)
        assertEquals(48,AndroidTransitionCatalog.ids.toSet().size)
        val p=EditProject(createdAt="2026-12-26",clips=listOf(clip("a"),clip("b",.5),clip("c")))
        val a=p.clips.first().appearance.copy(transition="iris_open",transitionBefore=.4,transitionAfter=.4)
        val updated=p.applyTransition("a",a,true)
        assertEquals(p.duration,updated.duration,0.0)
        assertEquals("b",updated.clips[0].appearance.transitionTarget)
        assertEquals("c",updated.clips[1].appearance.transitionTarget)
        val t=resolvedTransitions(updated.clips)
        assertEquals(.4,t[0]!!.before,1e-6)
        assertEquals(.5,t[0]!!.after+t[1]!!.before,1e-6)
        assertNull(resolvedTransitions(listOf(updated.clips[0],updated.clips[2])).single())
        assertEquals(p.audio,updated.audio)
        assertEquals(p.clips,ProjectSnapshot.of(p).applyTo(updated).clips)
        val removed=updated.applyTransition("a",a.copy(transition="none"),false)
        assertNull(resolvedTransitions(removed.clips)[0])
        assertEquals("iris_open",removed.clips[1].appearance.transition)
    }
    @Test fun phaseContinuityAndLegacy(){
        val a=clip("a").let{it.copy(appearance=it.appearance.copy(transition="dissolve",transitionSeconds=.5))}
        val legacy=resolvedTransitions(listOf(a,clip("b"))).single()!!
        assertEquals(.5,legacy.before,0.0);assertEquals(0.0,legacy.after,0.0)
        val t=AndroidTransitionTiming("wipe",.2,.6)
        val before=TransitionWindow(t,1.8,2.0,0.0,false,false)
        val after=TransitionWindow(t,0.0,.6,.2,true,false)
        assertEquals(before.progress(2.0),after.progress(0.0),1e-6)
    }
}
