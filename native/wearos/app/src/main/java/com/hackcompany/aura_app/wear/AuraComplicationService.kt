package com.hackcompany.aura_app.wear

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService

/**
 * Aura on any watch face (the system ones too): her last sentence, or
 * "Aura" when there is nothing new. Tapping it opens Aura to talk.
 */
class AuraComplicationService : SuspendingComplicationDataSourceService() {

    override fun getPreviewData(type: ComplicationType): ComplicationData? =
        build(type, "Tra 20 minuti riunione con Marco")

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? =
        build(request.complicationType, last(this))

    private fun build(type: ComplicationType, text: String): ComplicationData? {
        val tap = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val desc = PlainComplicationText.Builder("Aura").build()
        return when (type) {
            ComplicationType.LONG_TEXT -> LongTextComplicationData.Builder(
                PlainComplicationText.Builder(text).build(), desc,
            ).setTapAction(tap).build()
            ComplicationType.SHORT_TEXT -> ShortTextComplicationData.Builder(
                PlainComplicationText.Builder(if (text.length <= 7) text else "Aura").build(), desc,
            ).setTapAction(tap).build()
            else -> null
        }
    }

    companion object {
        private const val PREFS = "aura_complication"

        fun last(context: Context): String =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString("text", null) ?: "Tocca per parlare con Aura"

        /** A new sentence from Aura: saved and pushed to the faces. */
        fun update(context: Context, text: String) {
            if (text.isBlank()) return
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString("text", text.take(120)).apply()
            ComplicationDataSourceUpdateRequester.create(
                context, ComponentName(context, AuraComplicationService::class.java),
            ).requestUpdateAll()
        }
    }
}
