package com.jongseowon.frameeditor.model

/** Immutable RGB transforms used by Media3 preview and export. No LUT parity claim. */
object AndroidColorPresets {
    val ids=listOf("sepia","faded","vivid","noir","vintage","cinema","soft","blue","green","rose","gold","silver")
    fun matrix(id:String):FloatArray?=when(id) {
        "sepia" -> floatArrayOf(0.393f,0.349f,0.272f,0f,0.769f,0.686f,0.534f,0f,0.189f,0.168f,0.131f,0f,0f,0f,0f,1f)
        "faded" -> floatArrayOf(0.78f,0f,0f,0f,0f,0.78f,0f,0f,0f,0f,0.78f,0f,0.1f,0.1f,0.1f,1f)
        "vivid" -> floatArrayOf(1.15f,-0.04f,-0.04f,0f,-0.08f,1.12f,-0.08f,0f,-0.03f,-0.03f,1.14f,0f,0f,0f,0f,1f)
        "noir" -> floatArrayOf(0.3f,0.3f,0.3f,0f,0.62f,0.62f,0.62f,0f,0.1f,0.1f,0.1f,0f,-0.05f,-0.05f,-0.05f,1f)
        "vintage" -> floatArrayOf(1.02f,0f,0f,0f,0f,0.93f,0f,0f,0f,0f,0.74f,0f,0.035f,0.025f,0.02f,1f)
        "cinema" -> floatArrayOf(1.07f,0f,0f,0f,0f,0.96f,0f,0f,0f,0f,1.12f,0f,-0.04f,-0.035f,-0.015f,1f)
        "soft" -> floatArrayOf(0.91f,0f,0f,0f,0f,0.91f,0f,0f,0f,0f,0.91f,0f,0.06f,0.06f,0.06f,1f)
        "blue" -> floatArrayOf(0.89f,0f,0f,0f,0f,0.96f,0f,0f,0f,0f,1.18f,0f,0f,0.01f,0.02f,1f)
        "green" -> floatArrayOf(0.91f,0f,0f,0f,0f,1.1f,0f,0f,0f,0f,0.92f,0f,0.01f,0f,0f,1f)
        "rose" -> floatArrayOf(1.13f,0f,0f,0f,0f,0.91f,0f,0f,0f,0f,1.02f,0f,0.02f,0.01f,0.01f,1f)
        "gold" -> floatArrayOf(1.16f,0f,0f,0f,0f,1.02f,0f,0f,0f,0f,0.8f,0f,0.02f,0.01f,0f,1f)
        "silver" -> floatArrayOf(0.39f,0.32f,0.3f,0f,0.48f,0.58f,0.53f,0f,0.13f,0.1f,0.17f,0f,0.015f,0.025f,0.04f,1f)
        else -> null
    }
}
