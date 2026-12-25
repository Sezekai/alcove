plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.sezekai.alcove"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.sezekai.alcove"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Releases are signed with Alcove's own key (kept as a GitHub secret), so each
    // new version installs over the last one and keeps the phone's library.
    // Without the key (a local build) the debug key is used.
    val ks = System.getenv("ALCOVE_KEYSTORE")
    signingConfigs {
        if (ks != null && file(ks).exists()) {
            create("alcove") {
                storeFile = file(ks)
                storePassword = System.getenv("ALCOVE_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ALCOVE_KEY_ALIAS") ?: "alcove"
                keyPassword = System.getenv("ALCOVE_KEY_PASSWORD") ?: System.getenv("ALCOVE_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (ks != null && file(ks).exists()) signingConfigs.getByName("alcove") else signingConfigs.getByName("debug")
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
    // FileProvider, for handing a downloaded update to Android's installer (app_updater.dart).
    implementation("androidx.core:core-ktx:1.13.1")
}
