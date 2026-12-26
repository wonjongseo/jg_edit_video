package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
class PhotoDurationTest {
    @Test fun photoDurationPreservesSourceAndShiftsFollowingOverlays(){
        val photo=EditClip(id="photo",fileName="image.jpg",end=3.0,sourceDuration=3.0,isImage=true)
        val video=EditClip(id="video",fileName="video.mp4",end=4.0,sourceDuration=4.0)
        val item=TextOverlay(text="A",start=3.5,end=5.0,keyframes=listOf(TextKeyframe(4.0,TextPose(.5f,.5f))))
        val p=EditProject(createdAt="2026-12-26",clips=listOf(photo,video),overlays=listOf(item))
        val next=p.withPhotoDuration("photo",6.0)!!
        assertEquals(6.0,next.clips.first().duration,1e-6)
        assertEquals(photo.fileName,next.clips.first().fileName)
        assertEquals(video,next.clips.last())
        assertEquals(6.5,next.overlays.single().start,1e-6)
        assertEquals(7.0,next.overlays.single().keyframes.single().time,1e-6)
        assertEquals(p,ProjectSnapshot.of(p).applyTo(next))
        assertNull(p.withPhotoDuration("video",5.0))
        assertNull(p.withPhotoDuration("photo",Double.NaN))
        assertNull(p.updateTrack("main",TrackState(locked=true)).withPhotoDuration("photo",5.0))
    }
    @Test fun speedIsPreservedAndShorteningWorks(){
        val photo=EditClip(fileName="image.jpg",end=3.0,sourceDuration=3.0,isImage=true,speed=2.0)
        val changed=photo.resizedPhoto(.8)!!
        assertEquals(2.0,changed.speed,0.0)
        assertEquals(.8,changed.duration,1e-6)
        assertEquals(3.0,changed.sourceDuration,0.0)
    }
}
