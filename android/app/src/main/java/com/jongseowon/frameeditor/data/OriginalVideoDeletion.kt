package com.jongseowon.frameeditor.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.OriginalVideoSource
import org.json.JSONObject

internal data class OriginalVideoDeletionRequest(
    val projectId: String,
    val sources: List<OriginalVideoSource>,
    val includeCurrentProject: Boolean = false,
    val outputUri: String? = null,
)

/** Keep the app's imported copy. Only an identified, unchanged local gallery video can be deleted. */
internal object OriginalVideoDeletion {
    const val PREFERENCE_KEY = "editor.deletePhotoOriginalByDefault"
    private const val MEDIA_DOCUMENTS = "com.android.providers.media.documents"
    private const val EXTERNAL_DOCUMENTS = "com.android.externalstorage.documents"

    fun encode(source: OriginalVideoSource) = JSONObject().apply {
        put("uri", source.uri); source.mediaUri?.let { put("mediaUri",it) }
        put("device",source.device); put("size",source.size); put("modified",source.modified); put("name",source.name)
    }
    fun decode(value: JSONObject): OriginalVideoSource? = runCatching {
        OriginalVideoSource(value.getString("uri"),value.optString("mediaUri").takeIf { it.isNotBlank() && it!="null" },
            value.getString("device"),value.getLong("size"),value.getLong("modified"),value.getString("name"))
    }.getOrNull()?.takeIf { it.size>0 && it.modified>0 && it.device.isNotBlank() }

    private fun device(context: Context): String? =
        Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)?.takeIf { it.isNotBlank() }

    private fun mediaUri(context:Context,uri:Uri):Uri? {
        if(Build.VERSION.SDK_INT<29)return null
        return runCatching { MediaStore.getMediaUri(context,uri) }.getOrNull()?.takeIf {
            it.authority=="media" && it.pathSegments.size>=4 &&
                it.pathSegments[it.pathSegments.size-3]=="video" &&
                it.pathSegments[it.pathSegments.size-2]=="media" && it.lastPathSegment?.toLongOrNull()!=null
        }
    }
    private data class Metadata(val source:OriginalVideoSource,val flags:Int)
    private fun metadata(context:Context,uri:Uri):Metadata? {
        return runCatching {
        if(!DocumentsContract.isDocumentUri(context,uri))return null
        if(uri.authority!=MEDIA_DOCUMENTS && uri.authority!=EXTERNAL_DOCUMENTS)return null
        if(uri.authority==MEDIA_DOCUMENTS && !DocumentsContract.getDocumentId(uri).startsWith("video:"))return null
        val media=mediaUri(context,uri)
        if(uri.authority==EXTERNAL_DOCUMENTS && media==null)return null
        val id=device(context)?:return null
        val columns=arrayOf(DocumentsContract.Document.COLUMN_MIME_TYPE,DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_FLAGS)
        context.contentResolver.query(uri,columns,null,null,null)?.use { c ->
            if(!c.moveToFirst() || c.getString(0)?.startsWith("video/")!=true || c.isNull(1) || c.isNull(2))return null
            val size=c.getLong(1);val modified=c.getLong(2);val name=c.getString(3)?:return null
            if(size<=0||modified<=0)return null
            Metadata(OriginalVideoSource(uri.toString(),media?.toString(),id,size,modified,name),c.getInt(4))
        }
        }.getOrNull()
    }

    fun capture(context:Context,uri:Uri):OriginalVideoSource? {
        val source=metadata(context,uri)?.source ?: return null
        val resolver=context.contentResolver
        val read=Intent.FLAG_GRANT_READ_URI_PERMISSION
        runCatching { resolver.takePersistableUriPermission(uri,read or Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
            .recoverCatching { resolver.takePersistableUriPermission(uri,read) }
        return source.takeIf { runCatching { resolver.persistedUriPermissions.any { it.uri==uri && it.isReadPermission } }.getOrDefault(false) }
    }

    fun exportSources(project:EditProject):List<OriginalVideoSource> =
        (project.clips+project.videoLayers.map { it.clip }).filterNot { it.isImage }.mapNotNull { it.originalVideoSource }
            .distinctBy { it.identity }

    private fun allSources(project:EditProject) =
        exportSources(project)+project.multicamGroups.flatMap { group -> group.angles.mapNotNull { it.clip.originalVideoSource } }

    private fun same(a:OriginalVideoSource,b:OriginalVideoSource) =
        a.device==b.device && (a.uri==b.uri || a.identity==b.identity)

    fun eligible(context:Context,repository:ProjectRepository,request:OriginalVideoDeletionRequest):List<OriginalVideoSource> {
        // If the project index cannot be read, deletion is not safe.
        val protected=repository.projects().filter { request.includeCurrentProject || it.id!=request.projectId }.flatMap(::allSources)
        val output=request.outputUri?.let(Uri::parse)
        val outputMedia=output?.let { mediaUri(context,it)?.toString() }
        return request.sources.distinctBy { it.identity }.filter { source ->
            source.device==device(context) && source.uri!=request.outputUri &&
                (outputMedia==null || source.mediaUri!=outputMedia) && protected.none { same(it,source) } &&
                metadata(context,Uri.parse(source.uri))?.source==source
        }
    }

    fun systemDeleteIntent(context:Context,sources:List<OriginalVideoSource>):android.app.PendingIntent? {
        if(Build.VERSION.SDK_INT<30 || sources.isEmpty())return null
        val uris=sources.map { it.mediaUri?.let(Uri::parse) ?: return null }
        return runCatching { MediaStore.createDeleteRequest(context.contentResolver,uris) }.getOrNull()
    }

    /** Android 8–10 / a provider without a canonical MediaStore URI: only an explicitly confirmed writable SAF document. */
    fun deleteDocuments(context:Context,sources:List<OriginalVideoSource>):Boolean {
        if(sources.isEmpty())return false
        val resolver=context.contentResolver
        // Validate every target and all write grants before deleting anything.
        if(sources.any { source ->
            val uri=Uri.parse(source.uri)
            val current=metadata(context,uri)
            current==null || current.source!=source || (current.flags and DocumentsContract.Document.FLAG_SUPPORTS_DELETE)==0 ||
                resolver.persistedUriPermissions.none { it.uri==uri && it.isWritePermission }
        })return false
        return sources.map { source ->
            val uri=Uri.parse(source.uri)
            if(metadata(context,uri)?.source!=source)false
            else runCatching { DocumentsContract.deleteDocument(resolver,uri) }.getOrDefault(false)
        }.all { it }
    }
}
