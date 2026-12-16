package com.hackcompany.aura_app

import android.os.Handler
import android.os.Looper
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * Messages from the watch, received even when Aura is in the background.
 * "Find my phone" rings right here (no Flutter needed: the phone may be
 * locked under a cushion); the rest goes to Dart (aura/watch/events).
 */
class PhoneWatchService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        when (event.path) {
            "/aura/find-phone" -> runCatching { AuraActions.startRinging(applicationContext) }
            "/aura/find-phone/stop" -> AuraActions.stopRinging()
        }
        val msg = mapOf("path" to event.path, "data" to String(event.data))
        Handler(Looper.getMainLooper()).post { MainActivity.events?.success(msg) }
    }
}
