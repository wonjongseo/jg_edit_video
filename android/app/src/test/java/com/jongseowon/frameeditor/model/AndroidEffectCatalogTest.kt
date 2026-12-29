package com.jongseowon.frameeditor.model

import com.jongseowon.frameeditor.media.CatalogEffectShader
import org.junit.Assert.*
import org.junit.Test

class AndroidEffectCatalogTest {
    @Test fun allIdsHaveRenderer() {
        val catalog=AndroidEffectCatalog.entries
        assertEquals(121,catalog.size)
        assertEquals(121,catalog.map{it.id}.toSet().size)
        assertEquals(10,AndroidEffectCatalog.categories.size)
        assertEquals(112,CatalogEffectShader.bodies.size)
        assertEquals(catalog.map{it.id}.toSet(),CatalogEffectShader.bodies.keys+AndroidVideoEffects.analogIds)
        for(id in CatalogEffectShader.bodies.keys){
            val shader=CatalogEffectShader.fragment(id)
            assertTrue(shader.contains(CatalogEffectShader.bodies.getValue(id)))
            assertTrue(shader.contains("mix(original.rgb"))
        }
    }
    @Test fun timedColorEntriesKeepLegacyIdsAndDoNotDuplicateNewBrowsing() {
        val all=AndroidEffectCatalog.entries
        val timed=all.filter{AndroidEffectCatalog.browsable(it,true)}
        val regular=all.filter{AndroidEffectCatalog.browsable(it,false)}
        assertEquals(AndroidEffectCatalog.timedColorIds,timed.map{it.id}.toSet())
        assertTrue(timed.map{it.id}.toSet().intersect(regular.map{it.id}.toSet()).isEmpty())
        assertEquals(all.size,timed.size+regular.size)
        assertTrue(timed.all{AndroidEffectCatalog.byId[it.id]!=null})
    }
}
