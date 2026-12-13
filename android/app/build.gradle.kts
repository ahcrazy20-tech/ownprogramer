plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ahcrazy.repopilot"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    // Lint's own parser crashes on a dependency (image_picker's ExifDataCopier)
    // under JDK 17; the vital check adds nothing for our CI build.
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ahcrazy.repopilot"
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

    // A STABLE signing key is what lets the in-app updater install new builds
    // over the old one. CI builds are signed with the keystore in this folder
    // unless REPOPILOT_KEYSTORE_* env vars point to a different one.
    signingConfigs {
        create("release") {
            val envPath = System.getenv("REPOPILOT_KEYSTORE_PATH")
            storeFile = if (envPath != null) file(envPath) else file("repopilot-release.keystore")
            storePassword = System.getenv("REPOPILOT_KEYSTORE_PASSWORD") ?: "repopilot-personal"
            keyAlias = System.getenv("REPOPILOT_KEY_ALIAS") ?: "repopilot"
            keyPassword = System.getenv("REPOPILOT_KEY_PASSWORD") ?: "repopilot-personal"
        }
    }

    buildTypes {
        release {
            // Falls back to the debug key when no release keystore is available
            // (then in-app updates over an older build will not install).
            val ks = signingConfigs.getByName("release").storeFile
            signingConfig = if (ks != null && ks.exists()) signingConfigs.getByName("release")
                            else signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
