package com.jongseowon.frameeditor.data

import com.jongseowon.frameeditor.model.*
import org.json.JSONArray
import org.json.JSONObject

internal object EditorFeatureCodec {
    private fun pose(value: ClipPose) = JSONObject().put("x", value.x).put("y", value.y)
        .put("scale", value.scale).put("rotation", value.rotation).put("anchorX", value.anchorX).put("anchorY", value.anchorY).put("scaleX",value.scaleX).put("scaleY",value.scaleY).put("opacity",value.opacity)
    private fun pose(json: JSONObject?) = ClipPose(json?.optDouble("x", 0.0)?.toFloat() ?: 0f,
        json?.optDouble("y", 0.0)?.toFloat() ?: 0f, json?.optDouble("scale", 1.0)?.toFloat() ?: 1f,
        json?.optDouble("rotation", 0.0)?.toFloat() ?: 0f,
        json?.optDouble("anchorX", .5)?.toFloat() ?: .5f, json?.optDouble("anchorY", .5)?.toFloat() ?: .5f,
        json?.optDouble("scaleX",1.0)?.toFloat()?:1f,json?.optDouble("scaleY",1.0)?.toFloat()?:1f,json?.optDouble("opacity",1.0)?.takeIf{it.isFinite()}?.toFloat()?.coerceIn(0f,1f)?:1f)
    private fun box(value: MosaicBox) = JSONObject().put("x",value.x).put("y",value.y).put("width",value.width).put("height",value.height)
    private fun box(value: JSONObject?) = MosaicBox(value?.optDouble("x",.5)?.toFloat()?:.5f,
        value?.optDouble("y",.5)?.toFloat()?:.5f,value?.optDouble("width",.4)?.toFloat()?:.4f,value?.optDouble("height",.4)?.toFloat()?:.4f).normalized()
    fun appearance(value: ClipAppearance) = JSONObject().apply {
        put("pose", pose(value.pose))
        put("keys", JSONArray().apply { value.keys.forEach { put(JSONObject().put("time", it.sourceTime).put("pose", pose(it.pose)).put("easing",it.easing)
            .put("channels",JSONArray(it.channels.map{c->c.name}))
            .put("channelCurves",JSONObject().apply{it.channelCurves.forEach{(c,v)->put(c.name,v)}})) } })
        value.panZoomStart?.let { put("panZoomStart", it) }; value.panZoomEnd?.let { put("panZoomEnd", it) }
        put("fillCanvas",value.fillCanvas)
        value.backdrop?.let{b->put("backdrop",JSONObject().put("mode",b.mode).put("first",b.first).put("second",b.second).put("angle",b.angle).put("strength",b.strength).put("pattern",b.pattern).apply{b.imageFile?.let{put("imageFile",it)}})}
        value.personCutout?.let{put("personCutout",JSONObject().put("threshold",it.threshold).put("feather",it.feather))}
        value.chroma?.let{put("chroma",JSONObject().put("color",it.color).put("tolerance",it.tolerance).put("softness",it.softness).put("spill",it.spill))}
        value.stabilization?.let{st->put("stabilization",JSONObject().put("strength",st.strength).put("zoom",st.zoom).put("points",JSONArray().apply{st.points.forEach{put(JSONObject().put("time",it.sourceTime).put("x",it.x).put("y",it.y))}}))}
        if(value.crop!=ClipCrop())put("crop",JSONObject().put("left",value.crop.left).put("top",value.crop.top).put("right",value.crop.right).put("bottom",value.crop.bottom))
        put("filter", value.filter); put("brightness", value.brightness); put("contrast", value.contrast)
        value.lutFile?.let{put("lutFile",it)};put("lutIntensity",value.lutIntensity)
        put("blur", value.blur); put("mosaic", value.mosaic);
        put("mosaicRegions",JSONArray().apply { value.mosaicRegions.forEach { region -> put(JSONObject()
            .put("id",region.id).put("start",region.start).put("end",region.end).put("box",box(region.box))
            .put("strength",region.strength).put("ellipse",region.ellipse)
            .put("keys",JSONArray().apply { region.keys.forEach { key -> put(JSONObject().put("time",key.time).put("box",box(key.box))) } })) } })
        put("mirror", value.mirror); put("mask", value.mask)
        put("animationIn", value.animationIn); put("animationOut", value.animationOut); put("animationSeconds", value.animationSeconds); put("animationLoop", value.animationLoop)
        put("transition", value.transition); put("transitionSeconds", value.transitionSeconds)
        value.transitionTarget?.let{put("transitionTarget",it)};value.transitionBefore?.let{put("transitionBefore",it)};value.transitionAfter?.let{put("transitionAfter",it)}
        put("volume", value.volume); put("fadeIn", value.fadeIn); put("fadeOut", value.fadeOut);put("noiseThreshold",value.noiseThreshold);put("pitchSemitones",value.pitchSemitones)
        put("originalGainKeys",JSONArray().apply{value.originalGainKeys.forEach{put(JSONObject().put("time",it.sourceTime).put("gain",it.gain))}})
        put("videoEffects", JSONArray().apply { value.videoEffects.forEach { item ->
            put(JSONObject().put("id", item.id).put("kind", item.kind).put("start", item.sourceStart)
                .put("end", item.sourceEnd).put("intensity", item.intensity).apply {
                    item.camcorder?.let { c -> put("camcorder", JSONObject().put("rec", c.showREC)
                        .put("date", c.showDate).put("time", c.showTime).put("frame", c.showFrame)
                        .put("noise", c.noiseAmount).put("timestamp", c.timestampMillis).put("zone", c.zoneId)) }
                })
        } })
    }
    fun appearance(json: JSONObject?): ClipAppearance {
        if (json == null) return ClipAppearance()
        return ClipAppearance(pose = pose(json.optJSONObject("pose")), keys = json.optJSONArray("keys")?.objects()?.map {
            ClipMotionKey(it.getDouble("time"), pose(it.optJSONObject("pose")), it.optString("easing","linear"),
                it.optJSONArray("channels")?.let{arr->(0 until arr.length()).mapNotNull{idx->ClipMotionChannel.entries.firstOrNull{c->c.name==arr.optString(idx)}}.toSet()}?:ClipMotionChannel.entries.filter{c->c!=ClipMotionChannel.OPACITY||it.optJSONObject("pose")?.has("opacity")==true}.toSet(),
                it.optJSONObject("channelCurves")?.let{obj->ClipMotionChannel.entries.mapNotNull{c->obj.optString(c.name).takeIf{v->v.isNotBlank()}?.let{v->c to v}}.toMap()}?:emptyMap()) } ?: emptyList(),
            panZoomStart = json.optDouble("panZoomStart").takeIf { it.isFinite() },
            panZoomEnd = json.optDouble("panZoomEnd").takeIf { it.isFinite() },
            lutFile=json.optString("lutFile").takeIf{it.matches(Regex("[A-Za-z0-9_-]+[.]cube"))},
            lutIntensity=json.optDouble("lutIntensity",1.0).takeIf{it.isFinite()}?.toFloat()?.coerceIn(0f,1f)?:1f,
            filter = json.optString("filter", "none"), brightness = json.optDouble("brightness", 0.0).toFloat(),
            contrast = json.optDouble("contrast", 0.0).toFloat(), blur = json.optDouble("blur", 0.0).toFloat(), mosaic = json.optDouble("mosaic", 0.0).toFloat(),
            mirror = json.optBoolean("mirror"), mask = json.optString("mask", "none"),
            animationIn = json.optString("animationIn", "none"), animationOut = json.optString("animationOut", "none"),
            animationSeconds = json.optDouble("animationSeconds", 0.5),
            transition = json.optString("transition", "none"), transitionSeconds = json.optDouble("transitionSeconds", 0.5),
            transitionTarget=json.optString("transitionTarget").takeIf{it.isNotBlank()&&it!="null"},
            transitionBefore=json.optDouble("transitionBefore").takeIf{it.isFinite()&&it>=0.0},transitionAfter=json.optDouble("transitionAfter").takeIf{it.isFinite()&&it>=0.0},
            pitchSemitones=json.optDouble("pitchSemitones",0.0).takeIf{it.isFinite()}?.toFloat()?.coerceIn(-12f,12f)?:0f,
            noiseThreshold=json.optDouble("noiseThreshold",0.0).takeIf{it.isFinite()}?.toFloat()?.coerceIn(0f,.15f)?:0f,
            volume = json.optDouble("volume", 1.0).toFloat(), fadeIn = json.optDouble("fadeIn", 0.0), fadeOut = json.optDouble("fadeOut", 0.0),
            originalGainKeys=json.optJSONArray("originalGainKeys")?.objects()?.mapNotNull{key->
                val time=key.optDouble("time");val gain=key.optDouble("gain");if(time.isFinite()&&gain.isFinite())AudioGainKey(time,gain.coerceIn(0.0,2.0).toFloat())else null
            }?:emptyList(),
            animationLoop = json.optString("animationLoop","none"),
            fillCanvas = json.optBoolean("fillCanvas"),
            backdrop=json.optJSONObject("backdrop")?.let{b->CanvasBackdrop(b.optString("mode"),b.optLong("first",0xFF000000L),b.optLong("second",0xFFFFFFFFL),b.optDouble("angle",0.0).toFloat(),b.optDouble("strength",.5).toFloat(),b.optString("pattern","grid"),b.optString("imageFile").takeIf{it.isNotBlank()&&it!="null"}).normalized()},
            personCutout=json.optJSONObject("personCutout")?.let{PersonCutout(it.optDouble("threshold",.5).takeIf{v->v.isFinite()}?.toFloat()?.coerceIn(.05f,.95f)?:.5f,it.optDouble("feather",.12).takeIf{v->v.isFinite()}?.toFloat()?.coerceIn(.001f,.45f)?:.12f)},
            chroma=json.optJSONObject("chroma")?.let{ChromaSettings(it.optLong("color",0xFF00FF00L),it.optDouble("tolerance",.28).toFloat(),it.optDouble("softness",.12).toFloat(),it.optDouble("spill",.5).toFloat()).normalized()},
            stabilization=json.optJSONObject("stabilization")?.let{st->
                val points=st.optJSONArray("points")?.objects()?.take(4096)?.mapNotNull{p->val t=p.optDouble("time");val x=p.optDouble("x");val y=p.optDouble("y");if(t.isFinite()&&x.isFinite()&&y.isFinite())StabilizationPoint(t,x.toFloat().coerceIn(-.25f,.25f),y.toFloat().coerceIn(-.25f,.25f))else null}?.sortedBy{it.sourceTime}?.distinctBy{it.sourceTime}.orEmpty()
                if(points.isEmpty())null else StabilizationSettings(points,st.optDouble("strength",1.0).toFloat().coerceIn(0f,1f),st.optDouble("zoom",1.12).toFloat().coerceIn(1f,1.3f))
            },
            crop=json.optJSONObject("crop")?.let{ClipCrop(it.optDouble("left",0.0).toFloat(),it.optDouble("top",0.0).toFloat(),it.optDouble("right",1.0).toFloat(),it.optDouble("bottom",1.0).toFloat()).normalized()}?:ClipCrop(),
            mosaicRegions = json.optJSONArray("mosaicRegions")?.objects()?.take(8)?.mapNotNull { region ->
                val start=region.optDouble("start");val end=region.optDouble("end")
                if(!start.isFinite()||!end.isFinite()||end<=start) null else MosaicRegion(
                    id=region.optString("id").ifBlank { java.util.UUID.randomUUID().toString() }, start=start,end=end,
                    box=box(region.optJSONObject("box")), strength=region.optDouble("strength",.9).takeIf { it.isFinite() }?.coerceIn(0.0,1.0)?.toFloat()?:.9f,
                    ellipse=region.optBoolean("ellipse",true), keys=region.optJSONArray("keys")?.objects()?.take(4096)?.mapNotNull { key ->
                        val time=key.optDouble("time")
                        if(time.isFinite()&&time in start..end) MosaicRegionKey(time,box(key.optJSONObject("box"))) else null
                    }?.sortedBy { it.time }?:emptyList())
            }?:emptyList(),
            videoEffects = json.optJSONArray("videoEffects")?.objects()?.mapNotNull { e ->
                val start = e.optDouble("start")
                val end = e.optDouble("end")
                if (!start.isFinite() || !end.isFinite() || end <= start) null else AndroidClipEffect(
                    id = e.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                    kind = e.optString("kind"), sourceStart = start, sourceEnd = end,
                    intensity = e.optDouble("intensity", 1.0).takeIf { it.isFinite() }?.coerceIn(0.0, 1.0)?.toFloat() ?: 1f,
                    camcorder = e.optJSONObject("camcorder")?.let { c ->
                        AndroidCamcorderSettings(c.optBoolean("rec", true), c.optBoolean("date", true),
                            c.optBoolean("time", true), c.optBoolean("frame", true), c.optDouble("noise", .65).toFloat(),
                            c.optLong("timestamp", AndroidCamcorderSettings.sample.timestampMillis), c.optString("zone", "UTC"))
                    })
            } ?: emptyList())
    }
    fun audio(items: List<AudioLayer>) = JSONArray().apply { items.forEach { item ->
        put(JSONObject().put("id", item.id).put("fileName", item.fileName).put("name", item.name)
            .put("sourceDuration", item.sourceDuration).put("sourceStart", item.sourceStart).put("sourceEnd", item.sourceEnd)
            .put("start", item.start).put("speed", item.playbackSpeed).put("volume", item.volume).put("noiseThreshold",item.noiseThreshold).put("pitchSemitones",item.pitchSemitones).put("fadeIn", item.fadeIn).put("fadeOut", item.fadeOut)
            .put("voice",item.voice).put("duckUnderVoice",item.duckUnderVoice)
            .put("gainKeys",JSONArray().apply { item.gainKeys.forEach { key -> put(JSONObject().put("time",key.sourceTime).put("gain",key.gain)) } }).apply{item.originalClipId?.let{put("originalClipId",it)}})
    } }
    fun audio(json: JSONArray) = json.objects().map {
        AudioLayer(it.getString("id"), it.getString("fileName"), it.getString("name"), it.getDouble("sourceDuration"),
            it.optDouble("sourceStart", 0.0), it.optDouble("sourceEnd", it.getDouble("sourceDuration")),
            it.optDouble("start", 0.0), it.optDouble("volume", 1.0).toFloat(), it.optDouble("fadeIn", 0.0), it.optDouble("fadeOut", 0.0),
            gainKeys=it.optJSONArray("gainKeys")?.objects()?.mapNotNull { key ->
                val time=key.optDouble("time");val gain=key.optDouble("gain")
                if(time.isFinite()&&gain.isFinite())AudioGainKey(time,gain.coerceIn(0.0,2.0).toFloat()) else null
            } ?: emptyList(), speed=it.optDouble("speed",1.0).takeIf { value -> value.isFinite() }?.coerceIn(.25,4.0) ?: 1.0,
            originalClipId=it.optString("originalClipId").takeIf{v->v.isNotBlank()&&v!="null"},noiseThreshold=it.optDouble("noiseThreshold",0.0).takeIf{v->v.isFinite()}?.toFloat()?.coerceIn(0f,.15f)?:0f,
            pitchSemitones=it.optDouble("pitchSemitones",0.0).takeIf{v->v.isFinite()}?.toFloat()?.coerceIn(-12f,12f)?:0f,
            voice=it.optBoolean("voice"),duckUnderVoice=it.optBoolean("duckUnderVoice"))
    }
    fun videos(items: List<VideoLayer>, encodeClip: (EditClip) -> JSONObject) = JSONArray().apply {
        items.forEach { item -> put(JSONObject().put("id", item.id).put("clip", encodeClip(item.clip)).put("start", item.start)
            .put("x", item.x).put("y", item.y).put("scale", item.scale).put("opacity", item.opacity).put("sourceAudioEnabled",item.sourceAudioEnabled).apply {
                item.layout?.let { put("layout", JSONObject().put("x", it.x).put("y", it.y).put("width", it.width).put("height", it.height).put("fill", it.fill)) }
                if(item.placementKeys.isNotEmpty())put("placementKeys",appearance(ClipAppearance(keys=item.placementKeys)).getJSONArray("keys"))
            }) }
    }
    fun videos(json: JSONArray, decodeClip: (JSONObject) -> EditClip) = json.objects().map {
        VideoLayer(it.getString("id"), decodeClip(it.getJSONObject("clip")), it.getDouble("start"),
            it.optDouble("x", 0.65).toFloat(), it.optDouble("y", 0.65).toFloat(), it.optDouble("scale", 0.35).toFloat(), it.optDouble("opacity", 1.0).toFloat(),
            it.optJSONObject("layout")?.let { cell -> LayoutCell(cell.getDouble("x"), cell.getDouble("y"), cell.getDouble("width"), cell.getDouble("height"), cell.optBoolean("fill")) },it.optBoolean("sourceAudioEnabled",false),it.optJSONArray("placementKeys")?.let{keys->appearance(JSONObject().put("keys",keys)).keys}?.filter{key->key.sourceTime.isFinite()&&key.channels.isNotEmpty()&&key.channels.all{c->c in pipPlacementChannels&&c.get(key.pose).isFinite()}}?:emptyList())
    }
    fun export(value: ExportOptions) = JSONObject().put("height", value.height).put("fpsLimit", value.fpsLimit).put("bitrateMbps", value.bitrateMbps).put("codec", value.codec).put("colorMode",value.colorMode)
    fun export(json: JSONObject) = ExportOptions(json.optInt("height", 1080), json.optInt("fpsLimit", 0), json.optInt("bitrateMbps", 12),
        json.optString("codec", "h264").takeIf { it == "hevc" } ?: "h264",
        json.optString("colorMode","sdr").takeIf{it in listOf("sdr","hlg","pq")} ?: "sdr")
    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
}
