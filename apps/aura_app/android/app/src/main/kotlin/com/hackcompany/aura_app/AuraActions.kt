package com.hackcompany.aura_app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Handler
import android.os.Looper
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.AlarmClock
import android.provider.ContactsContract
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * What Aura can do on the phone (lib/src/adapters/phone_actions.dart):
 * alarms, calls, messages, apps, navigation. Each answer is a short
 * Italian sentence for the model, never an exception.
 */
class AuraActions(private val activity: Activity) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val out = try {
            when (call.method) {
                "alarm" -> alarm(call.argument<Int>("hour") ?: 7, call.argument<Int>("minute") ?: 0,
                    call.argument<String>("label") ?: "")
                "call" -> phoneCall(call.argument<String>("who") ?: "")
                "message" -> message(call.argument<String>("who") ?: "", call.argument<String>("text") ?: "",
                    call.argument<String>("app") ?: "sms")
                "open" -> openApp(call.argument<String>("name") ?: "")
                "navigate" -> navigate(call.argument<String>("to") ?: "", call.argument<String>("mode") ?: "d")
                "installApk" -> installApk(call.argument<String>("path") ?: "")
                "ring" -> ring()
                "stopRing" -> stopRing()
                else -> return result.notImplemented()
            }
        } catch (e: Exception) {
            "non ci sono riuscita: ${e.message}"
        }
        result.success(out)
    }

    /** Opens the system installer on a downloaded update (asks the user). */
    private fun installApk(path: String): String {
        val f = File(path)
        if (!f.exists()) return "file dell'aggiornamento non trovato"
        val uri = FileProvider.getUriForFile(activity, activity.packageName + ".files", f)
        val i = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return if (start(i)) "installazione avviata" else "non riesco ad aprire l'installazione"
    }

    private fun start(intent: Intent): Boolean = try {
        activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: Exception) {
        false
    }

    private fun granted(p: String) =
        activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun alarm(hour: Int, minute: Int, label: String): String {
        val i = Intent(AlarmClock.ACTION_SET_ALARM)
            .putExtra(AlarmClock.EXTRA_HOUR, hour)
            .putExtra(AlarmClock.EXTRA_MINUTES, minute)
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        if (label.isNotBlank()) i.putExtra(AlarmClock.EXTRA_MESSAGE, label)
        return if (start(i)) "sveglia impostata alle %02d:%02d".format(hour, minute)
        else "nessuna app sveglia disponibile"
    }

    /** Number and display name for a name or a number the user said. */
    private fun resolve(who: String): Pair<String, String>? {
        val digits = who.filter { it.isDigit() || it == '+' }
        if (digits.count { it.isDigit() } >= 3) return digits to digits
        if (!granted(Manifest.permission.READ_CONTACTS)) return null
        activity.contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            arrayOf(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                ContactsContract.CommonDataKinds.Phone.NUMBER,
            ),
            "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?",
            arrayOf("%${who.trim()}%"),
            null,
        )?.use { c ->
            if (c.moveToFirst()) return c.getString(1) to c.getString(0)
        }
        return null
    }

    private fun phoneCall(who: String): String {
        val (number, name) = resolve(who)
            ?: return if (granted(Manifest.permission.READ_CONTACTS)) "contatto \"$who\" non trovato"
            else "non ho il permesso di leggere i contatti"
        val direct = granted(Manifest.permission.CALL_PHONE)
        val i = Intent(if (direct) Intent.ACTION_CALL else Intent.ACTION_DIAL, Uri.parse("tel:$number"))
        return if (!start(i)) "non riesco ad avviare la chiamata"
        else if (direct) "sto chiamando $name" else "numero di $name pronto, tocca chiama"
    }

    private fun message(who: String, text: String, app: String): String {
        val (number, name) = resolve(who)
            ?: return "contatto \"$who\" non trovato"
        val ok = if (app == "whatsapp") {
            var n = number.filter { it.isDigit() }
            if (!number.startsWith("+") && !n.startsWith("39")) n = "39$n"
            start(Intent(Intent.ACTION_VIEW, Uri.parse("https://wa.me/$n?text=${Uri.encode(text)}")))
        } else {
            start(Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$number")).putExtra("sms_body", text))
        }
        return if (ok) "messaggio per $name pronto, va solo inviato" else "non riesco ad aprire l'app dei messaggi"
    }

    private fun openApp(name: String): String {
        val pm = activity.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val wanted = name.trim().lowercase()
        val match = pm.queryIntentActivities(launcher, 0)
            .map { it to it.loadLabel(pm).toString() }
            .sortedBy { (_, label) -> if (label.lowercase() == wanted) 0 else 1 }
            .firstOrNull { (_, label) -> label.lowercase().contains(wanted) }
            ?: return "app \"$name\" non trovata"
        val i = pm.getLaunchIntentForPackage(match.first.activityInfo.packageName)
            ?: return "non riesco ad aprire ${match.second}"
        return if (start(i)) "apro ${match.second}" else "non riesco ad aprire ${match.second}"
    }

    /** [mode]: d car, w walking, b bike (Google Maps turn-by-turn, spoken
     *  in the earbuds when they are connected). */
    private fun navigate(to: String, mode: String): String {
        val m = if (mode in listOf("d", "w", "b")) mode else "d"
        val ok = start(Intent(Intent.ACTION_VIEW, Uri.parse("google.navigation:q=${Uri.encode(to)}&mode=$m"))) ||
            start(Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=${Uri.encode(to)}")))
        val how = when (m) { "w" -> "a piedi "; "b" -> "in bici "; else -> "" }
        return if (ok) "navigatore ${how}avviato verso $to: le indicazioni arrivano in cuffia" else "nessun navigatore disponibile"
    }

    private fun ring(): String = startRinging(activity)

    private fun stopRing(): String {
        stopRinging()
        return "fatto"
    }

    companion object {
        private var player: MediaPlayer? = null
        private var savedVolume: Int? = null
        private var audio: AudioManager? = null
        private val handler = Handler(Looper.getMainLooper())
        private val stopper = Runnable { stopRinging() }

        /**
         * "Find my phone": rings on the alarm stream at full volume (heard
         * even in silent mode), for a minute or until [stopRinging].
         */
        fun startRinging(context: Context): String {
            stopRinging()
            val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audio = am
            savedVolume = am.getStreamVolume(AudioManager.STREAM_ALARM)
            am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            player = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                setDataSource(context, uri)
                isLooping = true
                prepare()
                start()
            }
            handler.postDelayed(stopper, 60_000)
            return "il telefono sta suonando"
        }

        fun stopRinging() {
            handler.removeCallbacks(stopper)
            player?.let { runCatching { it.stop() }; it.release() }
            player = null
            val a = audio
            val v = savedVolume
            if (a != null && v != null) a.setStreamVolume(AudioManager.STREAM_ALARM, v, 0)
            savedVolume = null
        }
    }
}
