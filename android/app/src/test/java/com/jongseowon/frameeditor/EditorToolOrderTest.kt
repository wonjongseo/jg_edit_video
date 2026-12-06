package com.jongseowon.frameeditor

import org.junit.Assert.*
import org.junit.Test

class EditorToolOrderTest {
    @Test fun defaultsAndIndependentGroups() {
        val defaults = AndroidToolOrder()
        assertEquals(4, AndroidToolOrderGroup.entries.size)
        AndroidToolOrderGroup.entries.forEach { group ->
            assertEquals(group.defaults, defaults.items(group))
            assertEquals(group.defaults.size, group.defaults.distinct().size)
        }
        val global = defaults.items(AndroidToolOrderGroup.GLOBAL).reversed()
        val video = defaults.items(AndroidToolOrderGroup.VIDEO).reversed()
        val edited = defaults.replacing(AndroidToolOrderGroup.GLOBAL, global)
            .replacing(AndroidToolOrderGroup.VIDEO, video)
        assertEquals(global, edited.items(AndroidToolOrderGroup.GLOBAL))
        assertEquals(video, edited.items(AndroidToolOrderGroup.VIDEO))
        assertEquals(defaults.items(AndroidToolOrderGroup.TEXT), edited.items(AndroidToolOrderGroup.TEXT))
        val reset = edited.replacing(AndroidToolOrderGroup.GLOBAL, null)
        assertEquals(defaults.items(AndroidToolOrderGroup.GLOBAL), reset.items(AndroidToolOrderGroup.GLOBAL))
        assertEquals(video, reset.items(AndroidToolOrderGroup.VIDEO))
    }

    @Test fun invalidAndDuplicateIDsAreRemovedAndNewToolsAppended() {
        val catalog = AndroidToolOrderGroup.GLOBAL.defaults
        val last = catalog.last()
        assertEquals(listOf(last) + catalog.dropLast(1),
            AndroidToolOrder.normalize(listOf("obsolete", last.name, last.name), catalog))
        val previous = catalog.dropLast(1).reversed()
        assertEquals(previous + last, AndroidToolOrder.normalize(previous.map { it.name }, catalog))
    }
}
