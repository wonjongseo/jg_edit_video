package com.jongseowon.frameeditor.model

/** Apple TransitionCatalog의 저장 ID와 순서. 구형 black은 기존 프로젝트에서만 보존. */
internal object AndroidTransitionCatalog {
    val categories=linkedMapOf(
        "basic" to listOf("dissolve","fade_black","fade_white","fade_gray","flash","soft_flash"),
        "move" to listOf("slide_left","slide_right","slide_up","slide_down","slide_diagonal","cover_left","cover_right","cover_up","cover_down","reveal_left","reveal_right","reveal_up","reveal_down"),
        "wipe" to listOf("wipe","wipe_right","wipe_up","wipe_down","wipe_soft","wipe_diagonal","split_horizontal","split_vertical","blinds_vertical","blinds_horizontal","checker"),
        "shape" to listOf("iris_open","iris_close","diamond","box_open"),
        "zoom" to listOf("zoom","zoom_out","zoom_cross","spin","spin_reverse","spin_zoom"),
        "effects" to listOf("blur","motion_blur_x","motion_blur_y","pixel","glitch","shake","ripple","film_burn"))
    val ids=categories.values.flatten()
    val popular=listOf("dissolve","fade_black","slide_left","wipe_soft","zoom","blur","flash","iris_open","glitch","spin")
    fun normalized(id:String)=when(id){"black"->"fade_black";in ids->id;else->"none"}
}

internal data class AndroidTransitionTiming(val kind:String,val before:Double,val after:Double){
    val duration get()=before+after
}
internal fun resolvedTransitions(clips:List<EditClip>):List<AndroidTransitionTiming?> {
    fun safe(value:Double,max:Double)=if(value.isFinite()&&max.isFinite())value.coerceIn(0.0,max.coerceAtLeast(0.0))else 0.0
    val values=clips.zipWithNext().map{(left,right)->
        val a=left.appearance;val b=right.appearance
        val explicit=a.transition in AndroidTransitionCatalog.ids&&(a.transitionTarget==null||a.transitionTarget==right.id)
        val legacy=a.transitionTarget==null&&a.transitionBefore==null&&a.transitionAfter==null
        val fallback=safe(a.transitionSeconds,minOf(left.duration,right.duration))/2
        val before=if(explicit)safe(a.transitionBefore?:if(legacy&&a.transition=="dissolve")minOf(a.transitionSeconds,left.duration/2) else fallback,minOf(left.duration,right.duration))
            else if(a.animationOut=="fade")safe(a.animationSeconds,minOf(left.duration/2,right.duration))else 0.0
        val after=if(explicit)safe(a.transitionAfter?:if(legacy&&a.transition=="dissolve")0.0 else fallback,minOf(left.duration,right.duration))
            else if(b.animationIn=="fade")safe(b.animationSeconds,minOf(right.duration/2,left.duration))else 0.0
        AndroidTransitionTiming(if(explicit)a.transition else "dissolve",before,after).takeIf{it.duration>=.001}
    }.toMutableList()
    for(i in clips.indices){
        val incoming=values.getOrNull(i-1)?.after?:0.0
        val outgoing=values.getOrNull(i)?.before?:0.0
        val sum=incoming+outgoing
        if(sum>clips[i].duration&&sum>0){
            val scale=clips[i].duration/sum
            if(i>0)values[i-1]=values[i-1]?.copy(after=incoming*scale)
            if(i<values.size)values[i]=values[i]?.copy(before=outgoing*scale)
        }
    }
    return values.map{it?.takeIf{t->t.duration>=.001}}
}

/** 각 효과의 로컬 시간에서 경계 전체의 진행률을 계산. 오디오 및 메인 길이와 독립. */
internal data class TransitionWindow(val timing:AndroidTransitionTiming,val from:Double,val until:Double,
    val elapsedAtFrom:Double,val incoming:Boolean,val overlay:Boolean){
    fun progress(time:Double)=((time-from+elapsedAtFrom)/timing.duration).coerceIn(0.0,1.0)
    fun active(time:Double)=time>=from-.000001&&time<until
    /** Media3 1.11.1 VideoEncoderGraphInput adds the media-item offset before GlEffect. */
    fun shifted(offset:Double)=copy(from=from+offset,until=until+offset)
}

/** 선택 경계만 또는 전체 경계에 전환을 확정한다. 영상/오디오 길이 및 다른 속성은 보존. */
internal fun EditProject.applyTransition(leftId:String,edited:ClipAppearance,all:Boolean):EditProject{
    val selected=clips.indexOfFirst{it.id==leftId}
    if(selected<0||selected>=clips.lastIndex)return this
    val kind=AndroidTransitionCatalog.normalized(edited.transition)
    return copy(clips=clips.mapIndexed{i,c->
        if(i==clips.lastIndex||!all&&i!=selected)c else {
            val right=clips[i+1]
            val cap=minOf(c.duration,right.duration).coerceAtLeast(0.0)
            val before=(edited.transitionBefore?:edited.transitionSeconds/2).takeIf{it.isFinite()}?.coerceIn(0.0,cap)?:0.0
            val after=(edited.transitionAfter?:edited.transitionSeconds/2).takeIf{it.isFinite()}?.coerceIn(0.0,cap)?:0.0
            val a=c.appearance
            c.copy(appearance=a.copy(transition=kind,transitionTarget=right.id,transitionBefore=if(kind=="none")null else before,
                transitionAfter=if(kind=="none")null else after,transitionSeconds=if(kind=="none") .5 else before+after))
        }
    })
}
