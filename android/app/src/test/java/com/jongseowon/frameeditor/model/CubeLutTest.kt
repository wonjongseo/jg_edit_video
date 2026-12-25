package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class CubeLutTest{
    private val identity=sequenceOf("TITLE \"Identity\"","LUT_3D_SIZE 2","DOMAIN_MIN 0 0 0","DOMAIN_MAX 1 1 1",
        "0 0 0","1 0 0","0 1 0","1 1 0","0 0 1","1 0 1","0 1 1","1 1 1")
    @Test fun validatesDomainAndRedFastestSampleOrder(){
        val lut=CubeLut.parse(identity)
        assertEquals(2,lut.size)
        assertArrayEquals(floatArrayOf(1f,0f,0f),lut.rgb.copyOfRange(3,6),0f)
        assertArrayEquals(floatArrayOf(0f,0f,1f),lut.rgb.copyOfRange(12,15),0f)
    }
    @Test fun rejectsTruncatedOversizedAndNonfiniteLuts(){
        val invalid=listOf(identity.take(11),sequenceOf("LUT_3D_SIZE 65"),
            identity.map{if(it=="1 0 1")"NaN 0 1" else it},identity.map{if(it=="DOMAIN_MAX 1 1 1")"DOMAIN_MAX 0 1 1" else it},
            identity+sequenceOf("0 0 0"))
        invalid.forEach{assertTrue(runCatching{CubeLut.parse(it)}.isFailure)}
    }
}
