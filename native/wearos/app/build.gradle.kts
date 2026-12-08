plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    // Same applicationId as the phone app: required by the Wearable Data Layer.
    namespace = "com.hackcompany.aura_app.wear"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        applicationId = "com.hackcompany.aura_app"
        minSdk = 30 // Wear OS 3+ (Galaxy Watch 4 and later)
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
    }

    buildFeatures { compose = true }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

// Stable releases only: "latest.release" alone also picks alphas.
configurations.all {
    resolutionStrategy.componentSelection.all {
        if (Regex("(?i)(alpha|beta|rc|dev)").containsMatchIn(candidate.version)) {
            reject("pre-release")
        }
    }
}

dependencies {
    // Resolved versions are printed by CI; pin them once stable.
    implementation(platform("androidx.compose:compose-bom:latest.release"))
    implementation("androidx.activity:activity-compose:latest.release")
    implementation("androidx.wear.compose:compose-material3:latest.release")
    implementation("com.google.android.gms:play-services-wearable:latest.release")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.11.0")
}
