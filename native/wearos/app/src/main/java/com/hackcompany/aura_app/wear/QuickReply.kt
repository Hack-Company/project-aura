package com.hackcompany.aura_app.wear

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Quick replies from the wrist: a chat message arrives on the phone, Aura
 * suggests an answer, and the watch shows it with "Invia" (send Aura's
 * sentence) and "Cambia" (dictate or pick another).
 */
object QuickReply {
    private const val CHANNEL = "aura_replies"
    const val KEY_TEXT = "aura_reply_text"
    const val EXTRA_ID = "id"
    const val EXTRA_TEXT = "text"
    const val EXTRA_NOTE = "note"

    fun show(context: Context, data: ByteArray) {
        val json = runCatching { JSONObject(String(data)) }.getOrNull() ?: return
        val id = json.optString("id")
        val from = json.optString("from")
        val suggestion = json.optString("suggestion")
        val note = id.hashCode()
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Risposte rapide", NotificationManager.IMPORTANCE_HIGH),
        )
        fun intent(code: Int, text: String?): PendingIntent {
            // Mutable only for "Cambia": the system fills in the answer.
            val mut = if (text == null) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE
            return PendingIntent.getBroadcast(
                context,
                note * 2 + code,
                Intent(context, ReplyReceiver::class.java)
                    .putExtra(EXTRA_ID, id)
                    .putExtra(EXTRA_NOTE, note)
                    .apply { if (text != null) putExtra(EXTRA_TEXT, text) },
                PendingIntent.FLAG_UPDATE_CURRENT or mut,
            )
        }
        val send = Notification.Action.Builder(null, "Invia", intent(0, suggestion)).build()
        val change = Notification.Action.Builder(null, "Cambia", intent(1, null))
            .addRemoteInput(
                RemoteInput.Builder(KEY_TEXT)
                    .setLabel("Risposta a $from")
                    .setChoices(arrayOf(suggestion, "Ti richiamo io", "Sto arrivando", "Ok!"))
                    .build(),
            )
            .build()
        val n = Notification.Builder(context, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("$from · ${json.optString("app")}")
            .setContentText(json.optString("text"))
            .setStyle(
                Notification.BigTextStyle()
                    .bigText("${json.optString("text")}\n\nAura propone: «$suggestion»"),
            )
            .addAction(send)
            .addAction(change)
            .setAutoCancel(true)
            .build()
        runCatching { nm.notify(note, n) } // no permission: nothing shown
    }
}

/** "Invia" / "Cambia" pressed: sends the answer to the phone. */
class ReplyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val typed = RemoteInput.getResultsFromIntent(intent)
            ?.getCharSequence(QuickReply.KEY_TEXT)?.toString()
        val text = typed ?: intent.getStringExtra(QuickReply.EXTRA_TEXT) ?: return
        val id = intent.getStringExtra(QuickReply.EXTRA_ID) ?: return
        context.getSystemService(android.app.NotificationManager::class.java)
            .cancel(intent.getIntExtra(QuickReply.EXTRA_NOTE, 0))
        val done = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            runCatching {
                AuraLink.send(
                    context.applicationContext,
                    AuraLink.REPLY_SEND,
                    JSONObject().put("id", id).put("text", text),
                )
            }
            done.finish()
        }
    }
}
