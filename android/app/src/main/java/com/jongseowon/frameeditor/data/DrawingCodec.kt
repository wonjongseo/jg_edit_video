package com.jongseowon.frameeditor.data

import com.jongseowon.frameeditor.model.*
import org.json.JSONArray
import org.json.JSONObject

internal object DrawingCodec {
    fun encode(doc:DrawingDocument)=JSONArray().apply { doc.strokes.forEach { stroke ->
        put(JSONObject().put("tool",stroke.tool).put("color",stroke.color).put("width",stroke.width).put("opacity",stroke.opacity)
            .put("points",JSONArray().apply { stroke.points.forEach { p -> put(JSONArray().put(p.x).put(p.y)) } }))
    } }
    fun decode(array:JSONArray):DrawingDocument {
        var doc=DrawingDocument()
        for(i in 0 until minOf(array.length(),256)) {
            val item=array.optJSONObject(i)?:continue
            val points=item.optJSONArray("points")?:continue
            val decoded=(0 until minOf(points.length(),2048,50000-doc.pointCount)).mapNotNull { j ->
                val p=points.optJSONArray(j)?:return@mapNotNull null
                val x=p.optDouble(0);val y=p.optDouble(1)
                if(!x.isFinite()||!y.isFinite())null else DrawingPoint(x.coerceIn(0.0,1.0).toFloat(),y.coerceIn(0.0,1.0).toFloat())
            }
            val width=item.optDouble("width",.01).takeIf { it.isFinite() }?.coerceIn(.001,.15)?.toFloat()?:.01f
            val opacity=item.optDouble("opacity",1.0).takeIf { it.isFinite() }?.coerceIn(0.0,1.0)?.toFloat()?:1f
            val tool=item.optString("tool","pen").takeIf { it in listOf("pen","brush","highlighter","neon") }?:"pen"
            doc=doc.append(DrawingStroke(tool,item.optLong("color",0xFFFFFFFF),width,opacity,decoded))
        }
        return doc
    }
}
