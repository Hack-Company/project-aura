package com.hackcompany.aura_app

import com.google.android.gms.wearable.MessageClient
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.Wearable
import android.content.Context
import android.os.Build
import android.os.PowerManager
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges the Wear OS Data Layer to Dart (lib/src/adapters/watch_bridge.dart).
 * Protocol: aura_core/lib/src/watch_protocol.dart.
 */
class MainActivity : AudioServiceFragmentActivity(), MessageClient.OnMessageReceivedListener {
    private var events: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, "aura/watch/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) { events = sink }
            override fun onCancel(arguments: Any?) { events = null }
        })

        // Phone temperature (PowerManager thermal status, 0 = fine .. 6):
        // the on-device brain does less when the phone runs hot.
        MethodChannel(messenger, "aura/thermal").setMethodCallHandler { call, result ->
            if (call.method != "status") return@setMethodCallHandler result.notImplemented()
            val status = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                (getSystemService(Context.POWER_SERVICE) as PowerManager).currentThermalStatus
            else 0
            result.success(status)
        }

        MethodChannel(messenger, "aura/actions").setMethodCallHandler(AuraActions(this))

        // Screen-off listening for the wake word (AuraListenService).
        MethodChannel(messenger, "aura/listen").setMethodCallHandler { call, result ->
            val intent = android.content.Intent(this, AuraListenService::class.java)
            when (call.method) {
                "start" -> {
                    runCatching {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
                        else startService(intent)
                    }.onSuccess { result.success(true) }.onFailure { result.success(false) }
                }
                "stop" -> { stopService(intent); result.success(true) }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "aura/watch").setMethodCallHandler { call, result ->
            if (call.method != "send") return@setMethodCallHandler result.notImplemented()
            val path = call.argument<String>("path") ?: return@setMethodCallHandler result.error("args", "path", null)
            val data = (call.argument<String>("data") ?: "{}").toByteArray()
            Wearable.getNodeClient(this).connectedNodes
                .addOnSuccessListener { nodes ->
                    val client = Wearable.getMessageClient(this)
                    nodes.forEach { client.sendMessage(it.id, path, data) }
                    result.success(nodes.size)
                }
                .addOnFailureListener { result.success(0) } // no watch / no Play services
        }
    }

    override fun onResume() {
        super.onResume()
        runCatching { Wearable.getMessageClient(this).addListener(this) }
    }

    override fun onPause() {
        runCatching { Wearable.getMessageClient(this).removeListener(this) }
        super.onPause()
    }

    override fun onMessageReceived(event: MessageEvent) {
        runOnUiThread { events?.success(mapOf("path" to event.path, "data" to String(event.data))) }
    }
}
