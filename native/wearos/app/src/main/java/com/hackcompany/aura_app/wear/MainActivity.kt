package com.hackcompany.aura_app.wear

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.Text
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Quick replies arrive as notifications (Android 13+ asks once).
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        setContent { MaterialTheme { AuraWatchFace() } }
    }
}

private fun phaseColor(phase: String) = when (phase) {
    "listening" -> Color(0xFF29E0C0)
    "thinking" -> Color(0xFFB57BFF)
    "speaking" -> Color(0xFFFFB46C)
    else -> Color(0xFF6C7BFF)
}

@androidx.compose.runtime.Composable
private fun AuraWatchFace() {
    val text by AuraLink.lastText.collectAsState()
    val phase by AuraLink.phase.collectAsState()
    val scope = rememberCoroutineScope()
    val activity = androidx.compose.ui.platform.LocalContext.current
    var ringing by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    AuraWatchScreen(
        text = text,
        phase = phase,
        ringing = ringing,
        onFindPhone = {
            ringing = !ringing
            val path = if (ringing) AuraLink.FIND_PHONE else AuraLink.FIND_PHONE_STOP
            scope.launch { runCatching { AuraLink.send(activity, path, org.json.JSONObject()) } }
        },
    ) {
        scope.launch { runCatching { AuraLink.activate(activity) } }
    }
}

/** Stateless screen, also rendered by the screenshot test. */
@androidx.compose.runtime.Composable
internal fun AuraWatchScreen(
    text: String,
    phase: String,
    ringing: Boolean = false,
    onFindPhone: () -> Unit = {},
    onTap: () -> Unit,
) {
    Column(
        modifier = Modifier.fillMaxSize().background(Color(0xFF0B0D17)).padding(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Box(
            modifier = Modifier
                .size(96.dp)
                .clip(CircleShape)
                .clickable(onClick = onTap),
            contentAlignment = Alignment.Center,
        ) { AuraOrb(phase) }
        Text(
            text = text,
            textAlign = TextAlign.Center,
            maxLines = 3,
            modifier = Modifier.padding(top = 8.dp),
        )
        // "Find my phone": rings it loudly, even in silent mode.
        Text(
            text = if (ringing) "Ferma lo squillo" else "Trova il telefono",
            color = Color(0xFF9FB0FF),
            modifier = Modifier
                .padding(top = 6.dp)
                .clip(CircleShape)
                .clickable(onClick = onFindPhone)
                .padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
}

/** Same breathing light as the phone app: white core, phase colour, glow. */
@androidx.compose.runtime.Composable
internal fun AuraOrb(phase: String) {
    val color by animateColorAsState(phaseColor(phase), tween(400), label = "orb-color")
    val period = if (phase == "idle") 3000 else 1000
    val t by rememberInfiniteTransition(label = "orb").animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(period / 2, easing = LinearEasing), RepeatMode.Reverse),
        label = "orb-breath",
    )
    Canvas(modifier = Modifier.size(96.dp)) {
        val scale = 0.85f + 0.15f * t
        val r = size.minDimension / 2f * 0.72f * scale
        // Glow
        drawCircle(
            brush = Brush.radialGradient(
                0f to color.copy(alpha = 0.5f),
                1f to Color.Transparent,
                center = center,
                radius = r * 1.38f,
            ),
            radius = r * 1.38f,
        )
        // Orb
        drawCircle(
            brush = Brush.radialGradient(
                0f to Color.White.copy(alpha = 0.9f),
                0.45f to color,
                1f to color.copy(alpha = 0f),
                center = center,
                radius = r,
            ),
            radius = r,
        )
    }
}
