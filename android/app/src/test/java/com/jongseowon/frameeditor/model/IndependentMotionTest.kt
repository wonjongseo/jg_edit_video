package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
class IndependentMotionTest {
    @Test fun separateChannelsDoNotCreateKeysOnOtherTracks(){
        val a=ClipAppearance().withChannel(0.0,ClipMotionChannel.X,0f).withChannel(4.0,ClipMotionChannel.X,1f).withChannel(2.0,ClipMotionChannel.SCALE,2f)
        assertEquals(listOf(0.0,4.0),a.channelKeys(ClipMotionChannel.X).map{it.sourceTime})
        assertEquals(.5f,a.poseAt(2.0).x,.0001f)
        assertEquals(2f,a.poseAt(2.0).scale,.0001f)
        assertEquals(1f,a.removeChannel(2.0,ClipMotionChannel.SCALE).poseAt(2.0).scale,.0001f)
    }
    @Test fun perChannelCurveAndLegacyPose(){
        val a=ClipAppearance().withKey(0.0,ClipPose()).withKey(4.0,ClipPose(x=1f,scale=3f)).withChannelCurve(0.0,ClipMotionChannel.X,"hold")
        assertEquals(0f,a.poseAt(2.0).x,.0001f)
        assertEquals(2f,a.poseAt(2.0).scale,.0001f)
    }
}
