package com.jongseowon.frameeditor.model

/** Apple catalogue IDs; transitions are bound to adjacent clip identities.
 * Template application does not replace media, timing, audio, drawings or existing overlays. */
internal data class FrameProjectTemplate(val id:String,val title:String,val ratio:String,val filter:String,val transition:String,val seconds:Double,val motion:String,val intro:String,val savedStyle:ClipAppearance?=null) {
    fun apply(project:EditProject,addTitle:Boolean):EditProject {
        val updated=project.copy(canvasRatio=ratio,recentTemplateId=id,clips=project.clips.mapIndexed{i,c->
            val length=minOf(.75,c.duration/2).coerceAtLeast(.001)
            val a=c.appearance.copy(filter=filter,keys=emptyList(),panZoomStart=null,panZoomEnd=null,
                animationIn=motion,animationOut="none",animationLoop="none",animationSeconds=length,
                transition=if(i<project.clips.lastIndex)AndroidTransitionCatalog.normalized(transition) else "none",
                transitionTarget=project.clips.getOrNull(i+1)?.id,transitionBefore=null,transitionAfter=null,
                transitionSeconds=if(i<project.clips.lastIndex)minOf(seconds,minOf(c.duration,project.clips[i+1].duration)*.45)else .5)
            val saved=savedStyle
            c.copy(appearance=if(saved==null)a else a.copy(brightness=saved.brightness,contrast=saved.contrast,blur=saved.blur,
                animationOut=saved.animationOut,animationLoop=saved.animationLoop,animationSeconds=minOf(saved.animationSeconds,c.duration/2).coerceAtLeast(.001)))
        })
        return if(addTitle&&intro.isNotEmpty()&&project.duration>0)updated.copy(overlays=updated.overlays+
            TextOverlay(text=intro,x=.5f,y=.22f,start=0.0,end=minOf(3.0,project.duration),style="clean",fontSize=36f))else updated
    }
    companion object {
        val catalog=listOf(
            FrameProjectTemplate("basic","Basic","source","none","none",0.0,"none",""),
            FrameProjectTemplate("vlog","Daily vlog","16:9","grade_sunlit","dissolve",.4,"fade","MY DAILY VLOG"),
            FrameProjectTemplate("reels","Short-form highlights","9:16","grade_crisp","dissolve",.2,"pop","HIGHLIGHTS"),
            FrameProjectTemplate("travel","Travel diary","16:9","grade_fresh","dissolve",.35,"zoom","TRAVEL DIARY"),
            FrameProjectTemplate("film","Vintage film","4:3","faded","black",.5,"fade","MEMORIES"),
            FrameProjectTemplate("food","Food reels","9:16","warm","dissolve",.25,"zoom","TODAY'S MENU"),
            FrameProjectTemplate("cinema","Cinematic","21:9","noir","black",.55,"fade","A SHORT FILM"),
            FrameProjectTemplate("photo","Photo diary","1:1","vintage","dissolve",.55,"zoom","PHOTO DIARY"),
            FrameProjectTemplate("night","Night","16:9","cool","dissolve",.35,"up","NIGHT WALK"),
            FrameProjectTemplate("beauty","Beauty","9:16","grade_airy","dissolve",.3,"fade","GET READY"),
            FrameProjectTemplate("review","Product review","9:16","grade_clean","dissolve",.25,"pop","REVIEW"),
            FrameProjectTemplate("memory","Celebrations","16:9","grade_soft_day","dissolve",.6,"zoom","SPECIAL DAY"),
            FrameProjectTemplate("minimal","Minimal","1:1","grade_natural","dissolve",.3,"fade","MOMENTS")
        )
    }
}
