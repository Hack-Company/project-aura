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
 *   phone -> watch  /aura/say        {"text": "...", "proactive": bool}
 *   phone -> watch  /aura/phase      {"phase": "idle|listening|thinking|speaking"}
 */
object AuraLink {
    const val ACTIVATE = "/aura/activate"
    const val SAY = "/aura/say"
    const val PHASE = "/aura/phase"

    private val _lastText = MutableStateFlow("Tocca per parlare con Aura")
    val lastText: StateFlow<String> = _lastText
    private val _phase = MutableStateFlow("idle")
    val phase: StateFlow<String> = _phase

    fun onMessage(path: String, data: ByteArray): Boolean {
        val json = runCatching { JSONObject(String(data)) }.getOrNull() ?: return false
        return when (path) {
            SAY -> {
                _lastText.value = json.optString("text")
                json.optBoolean("proactive")
            }
            PHASE -> {
                _phase.value = json.optString("phase", "idle")
                false
            }
            else -> false
        }
    }

    suspend fun activate(context: Context) {
        val nodes = Wearable.getNodeClient(context).connectedNodes.await()
        val client = Wearable.getMessageClient(context)
        for (node in nodes) {
            client.sendMessage(node.id, ACTIVATE, "{}".toByteArray()).await()
        }
    }
}
