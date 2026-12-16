package com.hackcompany.aura_app.wear

import android.content.Context
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.tasks.await
import org.json.JSONObject

/**
 * Watch <-> phone protocol (mirrors aura_core/lib/src/watch_protocol.dart):
 *   watch -> phone  /aura/activate   {}                      tap = talk to Aura
 *   phone -> watch  /aura/say        {"text": "...", "proactive": bool, "urgent": bool}
 *   phone -> watch  /aura/phase      {"phase": "idle|listening|thinking|speaking"}
 *   phone -> watch  /aura/reply      {"id", "from", "app", "text", "suggestion"}
 *   watch -> phone  /aura/reply/send {"id", "text"}
 *   watch -> phone  /aura/find-phone and /aura/find-phone/stop  {}
 */
object AuraLink {
    const val ACTIVATE = "/aura/activate"
    const val SAY = "/aura/say"
    const val PHASE = "/aura/phase"
    const val REPLY = "/aura/reply"
    const val REPLY_SEND = "/aura/reply/send"
    const val FIND_PHONE = "/aura/find-phone"
    const val FIND_PHONE_STOP = "/aura/find-phone/stop"

    private val _lastText = MutableStateFlow("Tocca per parlare con Aura")
    val lastText: StateFlow<String> = _lastText
    private val _phase = MutableStateFlow("idle")
    val phase: StateFlow<String> = _phase

    enum class Tap { NONE, GENTLE, URGENT }

    /** Applies a message; says how the wrist should be tapped. */
    fun onMessage(path: String, data: ByteArray): Tap {
        val json = runCatching { JSONObject(String(data)) }.getOrNull() ?: return Tap.NONE
        return when (path) {
            SAY -> {
                _lastText.value = json.optString("text")
                when {
                    json.optBoolean("urgent") -> Tap.URGENT
                    json.optBoolean("proactive") -> Tap.GENTLE
                    else -> Tap.NONE
                }
            }
            REPLY -> Tap.GENTLE
            PHASE -> {
                _phase.value = json.optString("phase", "idle")
                Tap.NONE
            }
            else -> Tap.NONE
        }
    }

    suspend fun activate(context: Context) = send(context, ACTIVATE, JSONObject())

    /** Sends [data] to every connected phone; false if none got it. */
    suspend fun send(context: Context, path: String, data: JSONObject): Boolean {
        val nodes = Wearable.getNodeClient(context).connectedNodes.await()
        val client = Wearable.getMessageClient(context)
        for (node in nodes) {
            client.sendMessage(node.id, path, data.toString().toByteArray()).await()
        }
        return nodes.isNotEmpty()
    }
}
