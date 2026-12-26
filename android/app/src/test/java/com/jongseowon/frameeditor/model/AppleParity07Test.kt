package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test
import android.media.MediaFormat
import android.media.MediaCodecInfo
import com.jongseowon.frameeditor.media.HdrExportPolicy

class AppleParity07Test {
    private fun clip(id:String)=EditClip(id=id,fileName="$id.mp4",end=6.0,sourceDuration=6.0)
    private fun project()=EditProject(createdAt="2026-12-25",clips=listOf(clip("a"),clip("b"),clip("c")))

    @Test fun compoundDraftReordersAndTrimsWithoutReplacingUnrelatedMedia(){
        val original=project().createCompound(listOf("a","b"),"Group")!!
        val group=original.validCompounds().single()
        val result=original.replaceCompoundMembers(group,listOf(original.clips[1].copy(start=1.0),original.clips[0]))!!
        assertEquals(listOf("b","a","c"),result.clips.map{it.id})
        assertEquals(listOf("b","a"),result.validCompounds().single().members)
        assertEquals(5.0,result.clips.first().duration,1e-8)
        assertEquals(original.clips.last(),result.clips.last())
        assertEquals(original,ProjectSnapshot.of(original).applyTo(result))
        assertNull(original.replaceCompoundMembers(group,listOf(original.clips[1].copy(fileName="foreign.mp4"),original.clips[0])))
        val locked=original.updateTrack("main",TrackState(locked=true))
        assertNull(locked.replaceCompoundMembers(group,listOf(original.clips[1],original.clips[0])))
    }

    @Test fun synchronizedMonitorUsesCommonWindowAndNeverMutatesRealCuts(){
        val p=project()
        val plan=MulticamGroup(angles=listOf(MulticamAngle(p.clips[0],0.0),MulticamAngle(p.clips[1],1.0),
            MulticamAngle(p.clips[2],-.5)),cuts=listOf(MulticamCut(time=0.0,angleId="a")),masterAngleId="b")
        val monitor=plan.monitorProject(p)!!
        assertEquals(4.5,monitor.duration,1e-6)
        assertEquals(3,monitor.videoLayers.size)
        assertTrue(monitor.videoLayers.all{kotlin.math.abs(it.clip.duration-monitor.duration)<.001})
        assertEquals("b.mp4",monitor.clips.single().fileName)
        assertTrue(monitor.tracks.states.getValue("main").hidden)
        assertTrue(monitor.multicamGroups.isEmpty())
        assertEquals(3,p.clips.size)
        val switched=plan.switch(2.0,"b")
        assertEquals(monitor,switched.monitorProject(p))
    }

    @Test fun hdrMetadataMustMatchTransferAndTenBitHevc(){
        val hlg=HdrExportPolicy.VideoColor(MediaFormat.MIMETYPE_VIDEO_HEVC,MediaFormat.COLOR_STANDARD_BT2020,
            MediaFormat.COLOR_TRANSFER_HLG,MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10)
        assertTrue(HdrExportPolicy.matchesOutput(hlg,"hlg"))
        assertFalse(HdrExportPolicy.matchesOutput(hlg,"pq"))
        assertFalse(HdrExportPolicy.matchesOutput(hlg.copy(profile=MediaCodecInfo.CodecProfileLevel.HEVCProfileMain),"hlg"))
        assertFalse(HdrExportPolicy.matchesOutput(hlg.copy(transfer=MediaFormat.COLOR_TRANSFER_SDR_VIDEO),"hlg"))
        assertFalse(HdrExportPolicy.matchesOutput(null,"hlg"))
    }

    @Test fun audioPitchFollowsOriginalOwnershipAndLock(){
        val c=clip("a").copy(originalAudioDetached=true)
        val layer=AudioLayer(id="audio",fileName=c.fileName,name="Original",sourceDuration=c.sourceDuration,
            originalClipId=c.id,pitchSemitones=5f)
        val p=project().copy(clips=listOf(c),audio=listOf(layer))
        val connected=p.reconnectOriginalAudio(layer.id)!!
        assertEquals(5f,connected.clips.single().appearance.pitchSemitones,0f)
        val locked=connected.updateTrack("original",TrackState(locked=true))
        assertFalse(locked.permitsTrackEdit(locked.copy(clips=locked.clips.map{it.copy(appearance=it.appearance.copy(pitchSemitones=2f))})))
        assertEquals(p,ProjectSnapshot.of(p).applyTo(connected))
    }
}
