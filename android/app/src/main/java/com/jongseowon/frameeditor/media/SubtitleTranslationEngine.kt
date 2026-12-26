package com.jongseowon.frameeditor.media

import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.*
import kotlinx.coroutines.tasks.await
import java.util.UUID

internal class UnknownSubtitleLanguage:IllegalArgumentException()
/** ML Kit 번역 세션은 요청마다 독립, 모델 및 식별기는 종료/취소 시 닫는다. */
internal object SubtitleTranslationEngine{
    suspend fun translate(project:EditProject,items:List<TextOverlay>,source:String,target:String,context:Boolean,
        onPreparing:()->Unit,onProgress:(Int)->Unit):Map<String,String>{
        val supported=TranslateLanguage.getAllLanguages().toSet()
        require(target in supported)
        val identifier=if(source=="auto")LanguageIdentification.getClient()else null
        val clients=linkedMapOf<String,Translator>()
        val languages=linkedMapOf<String,String>()
        val values=linkedMapOf<String,String>()
        try{
            for(item in items){
                currentCoroutineContext().ensureActive()
                val detected=if(identifier==null)source else {
                    val raw=withTimeout(15_000){identifier.identifyLanguage(item.text).await()}
                    TranslateLanguage.fromLanguageTag(raw)?:throw UnknownSubtitleLanguage()
                }
                if(detected !in supported)throw UnknownSubtitleLanguage()
                languages[item.id]=detected
            }
            for(batch in SubtitleTranslationBatch.plan(project,items,languages,context)){
                currentCoroutineContext().ensureActive()
                val lang=languages.getValue(batch.first().id)
                if(lang==target){batch.forEach{values[it.id]=it.text};onProgress(values.size);continue}
                val client=clients[lang]?:Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(lang).setTargetLanguage(target).build()).also{c->
                    clients[lang]=c;onPreparing();withTimeout(180_000){c.downloadModelIfNeeded().await()}
                }
                var decoded:List<String>?=null
                if(batch.size>1){
                    val nonce=UUID.randomUUID().toString().replace("-","").take(12)
                    val encoded=SubtitleTranslationBatch.encode(batch,nonce)
                    val translated=try{withTimeout(30_000){client.translate(encoded).await()}}
                        catch(e:TimeoutCancellationException){currentCoroutineContext().ensureActive();null}
                        catch(e:CancellationException){throw e}catch(_:Exception){null}
                    if(translated!=null)decoded=SubtitleTranslationBatch.decode(batch,nonce,translated)
                }
                if(decoded!=null){batch.zip(decoded).forEach{(item,text)->values[item.id]=text};onProgress(values.size)}
                else for(item in batch){
                    currentCoroutineContext().ensureActive()
                    values[item.id]=SubtitleLineLayout.translate(item.text){line->withTimeout(30_000){client.translate(line).await()}}
                    onProgress(values.size)
                }
            }
            require(values.size==items.size)
            return values
        }finally{clients.values.forEach{it.close()};identifier?.close()}
    }
}
