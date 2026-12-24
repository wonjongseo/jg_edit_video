package com.jongseowon.frameeditor.media

import com.jongseowon.frameeditor.model.MosaicBox
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*
import kotlin.random.Random

class SubjectMatcherTest{
    @Test fun translatedTexturedSubjectAndOcclusion(){
        val w=200;val h=160;val rng=Random(22)
        val pixels=FloatArray(40*40){rng.nextFloat()}
        fun frame(cx:Int,cy:Int):GrayFrame{
            val data=FloatArray(w*h){.2f}
            for(y in 0 until 40)for(x in 0 until 40)data[(cy-20+y)*w+cx-20+x]=pixels[y*40+x]
            return GrayFrame(w,h,data)
        }
        val seed=MosaicBox(.4f,.5f,.2f,.25f)
        val template=requireNotNull(SubjectMatcher.template(frame(80,80),seed))
        val match=requireNotNull(SubjectMatcher.match(frame(86,86),seed,template))
        assertEquals(86f/w,match.x,.025f);assertEquals(86f/h,match.y,.025f)
        assertNull(SubjectMatcher.match(GrayFrame(w,h,FloatArray(w*h){.2f}),seed,template))
    }
}
