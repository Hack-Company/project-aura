plugins {
    id("com.android.application")
}

// Watch Face Format: a resource-only package, no code. Five approved looks
// in one face (style chosen in the watch face editor).
android {
    namespace = "com.hackcompany.aura_app.watchface"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }
    defaultConfig {
        applicationId = "com.hackcompany.aura_app.watchface"
        minSdk = 33 // Wear OS 4: Watch Face Format
        targetSdk = 36
        versionCode = 1
        versionName = "0.9.3"
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = false
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}
