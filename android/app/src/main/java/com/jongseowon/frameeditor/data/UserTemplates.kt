package com.jongseowon.frameeditor.data

import android.content.Context
import com.jongseowon.frameeditor.model.*
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Local user presets contain styling only, never project media or private content. */
internal class UserTemplates(context:Context){
    private val prefs=context.applicationContext.getSharedPreferences("frame_user_templates",Context.MODE_PRIVATE)
    fun list():List<FrameProjectTemplate> = runCatching{
        val a=JSONArray(prefs.getString("templates","[]"))
        (0 until minOf(a.length(),100)).mapNotNull{i->
            val j=a.optJSONObject(i)?:return@mapNotNull null
            val id=j.optString("id")
            if(!id.startsWith("user:"))return@mapNotNull null
            val style=EditorFeatureCodec.appearance(j.optJSONObject("style"))
            FrameProjectTemplate(id,j.optString("name").take(80),ProjectCanvasRatios.normalized(j.optString("ratio")),
                style.filter,style.transition,style.transitionSeconds,style.animationIn,"",style)
        }
    }.getOrDefault(emptyList())
    fun capture(project:EditProject,name:String):Boolean{
        val source=project.clips.firstOrNull()?.appearance?:return false
        val title=name.trim().take(80)
        if(title.isEmpty())return false
        val safe=ClipAppearance(filter=source.filter,brightness=source.brightness,contrast=source.contrast,blur=source.blur,
            transition=source.transition,transitionSeconds=source.transitionSeconds,animationIn=source.animationIn,
            animationOut=source.animationOut,animationLoop=source.animationLoop,animationSeconds=source.animationSeconds)
        val item=FrameProjectTemplate("user:"+UUID.randomUUID(),title,project.canvasRatio,safe.filter,safe.transition,safe.transitionSeconds,safe.animationIn,"",safe)
        val values=list();if(values.size>=100)return false
        return save(values+item)
    }
    fun remove(id:String)=save(list().filterNot{it.id==id})
    private fun save(items:List<FrameProjectTemplate>):Boolean{
        val a=JSONArray()
        items.forEach{item->a.put(JSONObject().put("id",item.id).put("name",item.title).put("ratio",item.ratio)
            .put("style",EditorFeatureCodec.appearance(item.savedStyle?:ClipAppearance())))}
        return prefs.edit().putString("templates",a.toString()).commit()
    }
}
