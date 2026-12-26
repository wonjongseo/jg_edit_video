package com.jongseowon.frameeditor.model

/** 프로젝트 사진/영상마다 배경 스타일을 비파괴 저장한다. null은 이전 검정 배경 경로. */
data class CanvasBackdrop(val mode:String,val first:Long=0xFF000000L,val second:Long=0xFFFFFFFFL,
    val angle:Float=0f,val strength:Float=.5f,val pattern:String="grid",val imageFile:String?=null){
    fun normalized():CanvasBackdrop?{
        if(mode !in listOf("solid","gradient","blur","pattern","image"))return null
        val file=imageFile?.takeIf{it.matches(Regex("[A-Za-z0-9_-]+[.][A-Za-z0-9]{1,10}"))}
        if(mode=="image"&&file==null)return null
        return copy(first=first or 0xFF000000L,second=second or 0xFF000000L,
            angle=angle.takeIf{it.isFinite()}?.coerceIn(0f,360f)?:0f,
            strength=strength.takeIf{it.isFinite()}?.coerceIn(0f,1f)?:.5f,
            pattern=pattern.takeIf{it in patterns.keys}?:"grid",imageFile=file.takeIf{mode=="image"})
    }
    companion object{
        val patterns=linkedMapOf("grid" to (0xFFF3EEE7L to 0xFFD8CFC2L),"stripes" to (0xFFD8E5F2L to 0xFFB9CDE0L),
            "checker" to (0xFFE8D8CDL to 0xFFCBB4A3L),"dots" to (0xFFF4E8F5L to 0xFFC8AEDBL),
            "paper" to (0xFFF8EFD9L to 0xFFE9DCC0L),"darkgrid" to (0xFF252932L to 0xFF414652L))
        val solidColors=listOf(0xFF000000L,0xFFFFFFFFL,0xFFFFF0C9L,0xFFE2D0B6L,0xFFFF796BL,0xFFF0ADB9L,0xFFD4BBEDL,0xFFAECDEBL,
            0xFFAADBC0L,0xFFF4CF83L,0xFFB93B43L,0xFF253A56L,0xFF2B817DL,0xFF68754BL,0xFF777777L,0xFF25272BL,
            0xFF926C53L,0xFF701D39L,0xFF7045B8L,0xFF4773BDL,0xFFFFE1CDL,0xFFD6C3ABL,0xFFD9E9D0L,0xFFF0E8FFL)
        val gradients=listOf(0xFFFF7A5CL to 0xFF8542ADL,0xFF2961ADL to 0xFF40BFB8L,0xFFA1DEC2L to 0xFF5996C2L,
            0xFFBFAEF2L to 0xFFF7C4D9L,0xFFFFD3A5L to 0xFFFD6585L,0xFFF6D365L to 0xFFFDA085L,
            0xFF43C6ACL to 0xFF191654L,0xFF2193B0L to 0xFF6DD5EDL,0xFF232526L to 0xFF777777L,
            0xFFE04B75L to 0xFFF4C6BDL,0xFF1D604CL to 0xFFB9D6ABL,0xFFFAF0D7L to 0xFFD1B391L)
    }
}
