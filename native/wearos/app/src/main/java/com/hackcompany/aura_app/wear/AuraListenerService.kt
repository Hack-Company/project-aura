package com.hackcompany.aura_app.wear

import android.os.VibrationEffect
import android.os.VibratorManager
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/** Receives Aura's messages even when the watch app is closed. */
class AuraListenerService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        val kind = AuraLink.onMessage(event.path, event.data)
        if (event.path == AuraLink.SAY) AuraComplicationService.update(this, AuraLink.lastText.value)
        if (event.path == AuraLink.REPLY) QuickReply.show(this, event.data)
        if (kind == AuraLink.Tap.NONE) return
        val vibrator = getSystemService(VibratorManager::class.java).defaultVibrator
        if (kind == AuraLink.Tap.URGENT) {
            // Urgent: three strong pulses, felt even in a meeting.
            vibrator.vibrate(
                VibrationEffect.createWaveform(
                    longArrayOf(0, 220, 120, 220, 120, 400),
                    intArrayOf(0, 255, 0, 255, 0, 255),
                    -1,
                ),
            )
        } else {
            // A discreet double tap on the wrist: Aura has something for you.
            vibrator.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 60, 80, 60), -1))
        }
    }
}
