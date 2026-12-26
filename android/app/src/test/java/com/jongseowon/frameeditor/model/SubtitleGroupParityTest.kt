package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class SubtitleGroupParityTest {
    private val a=TextOverlay(id="a",text="first",start=0.0,end=1.0,fontSize=35f)
    private val b=TextOverlay(id="b",text="second",start=1.0,end=2.0)
    private val project=EditProject(createdAt="now",clips=listOf(EditClip(fileName="video.mp4",end=10.0,sourceDuration=10.0)),overlays=listOf(a,b))
    private fun translated()=requireNotNull(project.applyTranslation(listOf(a,b),listOf("첫째","둘째"),"ko",true))
    @Test fun groupKeepsOriginalAndIndependentRowsAndRetranslatesById(){
        val next=translated()
        val group=next.subtitleGroups().single()
        assertEquals(listOf(a,b),next.overlays.take(2))
        assertEquals(listOf("a","b"),group.members.map{it.subtitleSourceId})
        assertEquals(next.trackId(group.members[0].id),next.trackId(group.members[1].id))
        assertNotEquals(next.trackId(a.id),next.trackId(group.members[0].id))
        val reversed=requireNotNull(next.applyTranslation(listOf(b,a),listOf("B","A"),"en",true,group))
        assertEquals(group.members.map{it.copy(text=if(it.subtitleSourceId=="a")"A" else "B",subtitleLanguage="en")},reversed.subtitleGroups().single().members)
        assertEquals(next.tracks,reversed.tracks)
        assertNull(next.applyTranslation(listOf(a.copy(text="changed"),b),listOf("A","B"),"en",true,group))
        val shifted=next.copy(overlays=next.overlays.map{if(it.id=="a")it.copy(end=.9)else it})
        assertNull(shifted.retranslationSources(group))
    }
    @Test fun groupActionsProtectSourcesAndLock(){
        val next=translated()
        val group=next.subtitleGroups().single()
        val hidden=requireNotNull(next.applySubtitleGroup(group,SubtitleGroupAction.HIDE))
        assertEquals(listOf(a,b).toSet(),hidden.visibleOverlays().toSet())
        val locked=requireNotNull(next.applySubtitleGroup(group,SubtitleGroupAction.LOCK))
        val lockedGroup=locked.subtitleGroups().single()
        assertNull(locked.applySubtitleGroup(lockedGroup,SubtitleGroupAction.DELETE))
        assertNull(locked.retranslationSources(lockedGroup))
        val unlocked=requireNotNull(locked.applySubtitleGroup(lockedGroup,SubtitleGroupAction.UNLOCK))
        assertEquals(group.members,unlocked.subtitleGroups().single().members)
        val removed=requireNotNull(unlocked.applySubtitleGroup(unlocked.subtitleGroups().single(),SubtitleGroupAction.DELETE))
        assertEquals(listOf(a,b),removed.overlays)
        val ungrouped=requireNotNull(next.applySubtitleGroup(group,SubtitleGroupAction.UNGROUP))
        assertTrue(ungrouped.subtitleGroups().isEmpty())
        assertEquals(4,ungrouped.overlays.size)
        assertEquals(project,ProjectSnapshot.of(project).applyTo(next))
    }
    @Test fun contextBoundariesAndMarkers(){
        val languages=mapOf("a" to "en","b" to "en")
        assertEquals(listOf(listOf(a,b)),SubtitleTranslationBatch.plan(project,listOf(a,b),languages,true))
        assertEquals(listOf(listOf(a),listOf(b)),SubtitleTranslationBatch.plan(project,listOf(a,b),languages+("b" to "ko"),true))
        val lines=listOf(a.copy(text="one\n\ntwo"),b)
        val encoded=SubtitleTranslationBatch.encode(lines,"test")
        assertEquals(lines.map{it.text},SubtitleTranslationBatch.decode(lines,"test",encoded))
        assertNull(SubtitleTranslationBatch.decode(lines,"test",encoded.replace("[[FRAME_test_1]]","lost")))
        assertNull(SubtitleTranslationBatch.decode(lines,"test",encoded.replace("\n\n","\n")))
        assertNull(SubtitleTranslationBatch.decode(lines,"test",encoded+"[[FRAME_test_1]]"))
    }
}
