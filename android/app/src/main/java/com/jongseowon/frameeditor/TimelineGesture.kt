package com.jongseowon.frameeditor

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import com.jongseowon.frameeditor.model.TimelineGestureIntent
import com.jongseowon.frameeditor.model.timelineGestureIntent

internal data class TimelineGestureCallbacks(
    val tap:(Float)->Unit = {},
    val begin:()->Unit = {},
    val pan:(Float,Float)->Unit = {_,_->},
    val zoom:(Float)->Unit = {},
    val canHold:(Float)->Boolean = {false},
    val holdStart:(Float)->Unit = {},
    val holdMove:(Float)->Unit = {},
    val holdEnd:(Boolean)->Unit = {},
    val tapPosition:((Offset)->Unit)? = null,
    val holdMovePosition:((Offset)->Unit)? = null,
)

/** Resolve tap, pan, vertical scroll, pinch, and hold before consuming movement. */
internal fun Modifier.timelineGesture(key:Any, latest:()->TimelineGestureCallbacks):Modifier =
    pointerInput(key) {
        awaitEachGesture {
            val down=awaitFirstDown(requireUnconsumed=false)
            val origin=down.position
            var last=origin
            var lastTime=down.uptimeMillis
            var mode=TimelineGestureIntent.PENDING
            var completed=false
            try {
                while(true) {
                    val event=awaitPointerEvent()
                    val active=event.changes.filter{it.pressed}
                    val change=event.changes.firstOrNull{it.id==down.id}
                    if(active.isEmpty()){
                        if(mode==TimelineGestureIntent.PENDING && change?.isConsumed!=true &&
                            (change?.uptimeMillis ?: lastTime)-down.uptimeMillis < viewConfiguration.longPressTimeoutMillis)
                            latest().let { callbacks -> callbacks.tapPosition?.invoke(origin) ?: callbacks.tap(origin.x) }
                        completed=true
                        break
                    }
                    if(active.size>=2 && mode!=TimelineGestureIntent.HOLD && mode!=TimelineGestureIntent.VERTICAL) {
                        if(mode!=TimelineGestureIntent.PINCH){latest().begin();mode=TimelineGestureIntent.PINCH}
                        val scale=event.calculateZoom()
                        if(scale.isFinite() && scale>0f && scale!=1f)latest().zoom(scale)
                        event.changes.forEach{it.consume()}
                        continue
                    }
                    if(mode==TimelineGestureIntent.PINCH){
                        event.changes.forEach{it.consume()}
                        continue
                    }
                    if(change==null || !change.pressed)break
                    if(change.isConsumed)break
                    if(mode==TimelineGestureIntent.PENDING){
                        val delta=change.position-origin
                        mode=timelineGestureIntent(delta.x,delta.y,viewConfiguration.touchSlop,
                            change.uptimeMillis-down.uptimeMillis,viewConfiguration.longPressTimeoutMillis,latest().canHold(origin.x))
                        when(mode){
                            TimelineGestureIntent.PAN->latest().begin()
                            TimelineGestureIntent.HOLD->{latest().begin();latest().holdStart(origin.x)}
                            TimelineGestureIntent.VERTICAL->break
                            else->Unit
                        }
                    }
                    if(mode==TimelineGestureIntent.PAN){
                        val amount=change.position.x-last.x
                        latest().pan(amount,amount*1000f/(change.uptimeMillis-lastTime).coerceAtLeast(1))
                        change.consume()
                    }else if(mode==TimelineGestureIntent.HOLD){
                        latest().let{callbacks->if(callbacks.holdMovePosition!=null)callbacks.holdMovePosition.invoke(change.position)else callbacks.holdMove(change.position.x)}
                        change.consume()
                    }
                    if(mode!=TimelineGestureIntent.PENDING){last=change.position;lastTime=change.uptimeMillis}
                }
            } finally {
                if(mode==TimelineGestureIntent.HOLD)latest().holdEnd(!completed)
            }
        }
    }
