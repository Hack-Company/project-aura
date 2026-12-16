plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.hackcompany.aura_app"
    compileSdk = 37 // health / Health Connect client require 37+
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.hackcompany.aura_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26 // Health Connect
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // One fixed test key for every CI build: a new APK installs over the old
    // one as an update, so downloaded models and settings stay. Test-only
    // key; the Play Store release will use its own upload key.
    signingConfigs {
        getByName("debug") {
            storeFile = file("aura-test.keystore")
            storePassword = "auratest"
            keyAlias = "aura-test"
            keyPassword = "auratest"
        }
    }

    // Store builds: the upload key comes from CI secrets (docs/FIRMA.md),
    // never from the repository. Without it, the fixed test key above.
    val uploadStore = System.getenv("AURA_UPLOAD_KEYSTORE")
        ?.let { file(it) }
        ?.takeIf { it.exists() }
    if (uploadStore != null) {
        signingConfigs.create("upload") {
            storeFile = uploadStore
            storePassword = System.getenv("AURA_UPLOAD_STORE_PASSWORD")
            keyAlias = System.getenv("AURA_UPLOAD_KEY_ALIAS")
            keyPassword = System.getenv("AURA_UPLOAD_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(
                if (uploadStore != null) "upload" else "debug",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Wear OS Data Layer bridge (MainActivity). Version pinned.
    implementation("com.google.android.gms:play-services-wearable:20.0.1")
    // FileProvider for installing a downloaded update (test builds only).
    implementation("androidx.core:core:1.13.1")
}
