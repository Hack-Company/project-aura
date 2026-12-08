package com.hackcompany.aura_app.wear

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.Text
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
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
    AuraWatchScreen(text, phase) {
        scope.launch { runCatching { AuraLink.activate(activity) } }
    }
}

/** Stateless screen, also rendered by the screenshot test. */
@androidx.compose.runtime.Composable
internal fun AuraWatchScreen(text: String, phase: String, onTap: () -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().background(Color(0xFF0B0D17)).padding(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Box(
            modifier = Modifier
                .size(72.dp)
                .clip(CircleShape)
                .background(phaseColor(phase))
                .clickable(onClick = onTap),
        )
        Text(
            text = text,
            textAlign = TextAlign.Center,
            maxLines = 3,
            modifier = Modifier.padding(top = 8.dp),
        )
    }
}
