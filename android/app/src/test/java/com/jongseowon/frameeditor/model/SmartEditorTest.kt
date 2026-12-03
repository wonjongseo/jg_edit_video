package com.jongseowon.frameeditor.model

import com.jongseowon.frameeditor.media.AnalysisBin
import com.jongseowon.frameeditor.media.SmartEditor
import com.jongseowon.frameeditor.media.SmartMode
import com.jongseowon.frameeditor.media.EditSpan
import org.junit.Assert.*
import org.junit.Test

class SmartEditorTest {
    @Test fun feedbackDistinguishesMissingAudioAndNoChange() {
        val bins = listOf(AnalysisBin(0.0, 5.0, .2))
        val unchanged = listOf(EditSpan(0.0, 5.0))
        assertTrue(SmartEditor.noChangeReason(emptyList(), SmartMode.SILENCE, emptyList(), 0.0, 5.0)!!.contains("원본 오디오"))
        assertEquals(SmartMode.HIGHLIGHT.noCandidateMessage, SmartEditor.noChangeReason(emptyList(), SmartMode.HIGHLIGHT, emptyList(), 0.0, 5.0))
        for (mode in SmartMode.entries) {
            assertEquals(mode.noCandidateMessage, SmartEditor.noChangeReason(bins, mode, unchanged, 0.0, 5.0))
        }
        assertNull(SmartEditor.noChangeReason(bins, SmartMode.SOUND, listOf(EditSpan(0.0, 2.0), EditSpan(2.0, 5.0)), 0.0, 5.0))
        assertNull(SmartEditor.noChangeReason(bins, SmartMode.SILENCE, listOf(EditSpan(0.0, 3.0)), 0.0, 5.0))
    }
    @Test fun silenceProposalDoesNotDeleteAllWhenNoSpeech() {
        val mute = List(100) { i -> AnalysisBin(i * .05, (i + 1) * .05, 0.0) }
        assertTrue(SmartEditor.propose(mute, SmartMode.SILENCE, 0.0, 5.0).isEmpty())
        val speech = mute.mapIndexed { i, bin -> if (i in 20..39 || i in 60..79) bin.copy(rms = .2) else bin }
        val spans = SmartEditor.propose(speech, SmartMode.SILENCE, 0.0, 5.0)
        assertEquals(2, spans.size)
        assertTrue(spans.first().start < 1.0 && spans.first().end > 2.0)
        assertTrue(spans[1].start > 2.0 && spans[1].end <= 5.0)
    }
    @Test fun soundSplitCreatesOrderedCoverage() {
        val bins = List(100) { i -> AnalysisBin(i * .05, (i+1) * .05, if (i % 20 == 0) .8 else .005) }
        val spans = SmartEditor.propose(bins, SmartMode.SOUND, 0.0, 5.0)
        assertEquals(0.0, spans.first().start, 0.000001)
        assertEquals(5.0, spans.last().end, 0.000001)
        assertTrue(spans.zipWithNext().all { (a,b) -> a.end == b.start })
    }
    @Test fun replaceSelectedClipPreservesOriginAndOtherClips() {
        val clip = EditClip(fileName = "source.mp4", end = 10.0, sourceDuration = 10.0,
            appearance = ClipAppearance(transition = "dissolve").withKey(3.0, ClipPose(scale = 2f)))
        val next = EditClip(fileName = "next.mp4", end = 5.0, sourceDuration = 5.0)
        val project = EditProject(createdAt = "test", clips = listOf(clip,next))
        val result = SmartEditor.apply(project, clip, listOf(EditSpan(1.0, 4.0), EditSpan(6.0, 8.0)))
        assertEquals(3, result.clips.size)
        assertEquals(clip.id,result.clips.first().id)
        assertEquals(next, result.clips.last())
        assertEquals("none",result.clips[0].appearance.transition)
        assertEquals("dissolve", result.clips[1].appearance.transition)
        assertEquals(clip.appearance.keys,result.clips[0].appearance.keys)
        assertEquals(10.0,result.duration, 1e-8)
    }
}
