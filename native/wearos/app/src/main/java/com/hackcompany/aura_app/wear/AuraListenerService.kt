package com.hackcompany.aura_app.wear

import android.os.VibrationEffect
import android.os.VibratorManager
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/** Receives Aura's messages even when the watch app is closed. */
class AuraListenerService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        val proactive = AuraLink.onMessage(event.path, event.data)
        if (proactive) {
            // A discreet double tap on the wrist: Aura has something for you.
            val vibrator = getSystemService(VibratorManager::class.java).defaultVibrator
            vibrator.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 60, 80, 60), -1))
        }
    }
}
