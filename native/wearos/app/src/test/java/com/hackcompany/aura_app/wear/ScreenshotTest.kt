package com.hackcompany.aura_app.wear

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.wear.compose.material3.MaterialTheme
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Renders the watch screen on a round 1.4" display (Galaxy Watch size). */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w227dp-h227dp-round-xhdpi")
class ScreenshotTest {
    @get:Rule val compose = createComposeRule()

    private fun shot(name: String, text: String, phase: String) {
        // The orb breathes forever: freeze the clock so the UI can go idle.
        compose.mainClock.autoAdvance = false
        compose.setContent { MaterialTheme { AuraWatchScreen(text, phase) {} } }
        compose.mainClock.advanceTimeBy(1500)
        compose.onRoot().captureRoboImage("build/screenshots/orologio-$name.png")
    }

    @Test fun idle() = shot("1-attesa", "Tocca per parlare con Aura", "idle")
    @Test fun listening() = shot("2-ascolto", "Ti ascolto.", "listening")
    @Test fun speaking() =
        shot("3-risposta", "Tra 10 minuti hai la call. Ti conviene partire ora.", "speaking")
}
