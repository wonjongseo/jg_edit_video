package com.jongseowon.frameeditor.media
import org.junit.Assert.*
import org.junit.Test
class VoiceDuckingTest {
    @Test fun matchesAttackHoldReleaseAndSeeks(){
        val d=VoiceDucking(listOf(1.0 to 2.0,1.5 to 3.0,3.15 to 4.0))
        assertEquals(1.0,d.gainAt(.5),1e-6)
        assertEquals(.625,d.gainAt(.9),1e-6)
        assertEquals(.25,d.gainAt(2.5),1e-6)
        assertEquals(.25,d.gainAt(3.15),1e-6)
        assertEquals(.625,d.gainAt(4.15),1e-6)
        assertEquals(1.0,d.gainAt(4.4),1e-6)
        assertEquals(.25,d.gainAt(1.1),1e-6)
        assertEquals(1.0,VoiceDucking(emptyList()).gainAt(1.0),0.0)
    }
}
