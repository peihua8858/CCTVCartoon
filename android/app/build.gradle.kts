import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

fun signingProperty(name: String): String? =
    (project.findProperty(name) as String?) ?: System.getenv(name)

val keystorePath = signingProperty("CCTV_KEYSTORE_PATH")
val keystorePassword = signingProperty("CCTV_KEYSTORE_PASSWORD")
val keyAliasName = signingProperty("CCTV_KEY_ALIAS")
val keyPasswordValue = signingProperty("CCTV_KEY_PASSWORD")
val hasReleaseSigning =
    listOf(keystorePath, keystorePassword, keyAliasName, keyPasswordValue)
        .all { it != null }

android {
    namespace = "cn.qorder.animation.cctv_animation"
    compileSdk = flutter.compileSdkVersion
    // Pin the NDK that is already installed locally; this project has no native code.
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "cn.qorder.animation.cctv_animation"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (hasReleaseSigning) {
                storeFile = rootProject.file(keystorePath!!)
                storePassword = keystorePassword
                keyAlias = keyAliasName
                keyPassword = keyPasswordValue
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasReleaseSigning) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
                }
        }
    }

    sourceSets {
        getByName("main") {
            // Stubs kept from the old manual embedding build. The Flutter Gradle
            // plugin now supplies the real Flutter and AndroidX classes.
            java.exclude("androidx/**", "com/getkeepsafe/**")
        }
    }
}

gradle.taskGraph.whenReady {
    if ((hasTask(":app:assembleRelease") || hasTask(":app:bundleRelease")) &&
        !hasReleaseSigning
    ) {
        throw GradleException(
            "Release signing requires CCTV_KEYSTORE_PATH, CCTV_KEYSTORE_PASSWORD, " +
                "CCTV_KEY_ALIAS and CCTV_KEY_PASSWORD (Gradle properties or environment variables).",
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}