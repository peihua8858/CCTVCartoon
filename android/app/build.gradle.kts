plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val flutterRoot = rootProject.file("../../flutter-sdk/flutter")
val engineJars = listOf("android-arm", "android-arm64", "android-x64").map {
    flutterRoot.resolve("bin/cache/artifacts/engine/$it/flutter.jar")
}

android {
    namespace = "cn.qorder.animation.cctv_animation"
    compileSdk = 36
    buildToolsVersion = "35.0.0"

    defaultConfig {
        applicationId = "cn.qorder.animation.cctv_animation"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    buildTypes {
        debug {
            isMinifyEnabled = false
        }
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    sourceSets.getByName("main") {
        assets.srcDir(rootProject.file("../build/flutter_assets"))
        jniLibs.srcDir(layout.buildDirectory.dir("generated/flutterJni"))
    }

    packaging {
        jniLibs.useLegacyPackaging = true
    }
}

dependencies {
    compileOnly("androidx.annotation:annotation-jvm:1.9.1")
    implementation(files(layout.buildDirectory.file("generated/flutterEmbedding/flutter-embedding.jar")))
}

val flutterEmbeddingClassesJar by tasks.registering(Jar::class) {
    from(engineJars.first().let(::zipTree)) {
        include("**/*.class", "META-INF/**")
        exclude("lib/**")
    }
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
    archiveFileName.set("flutter-embedding.jar")
    destinationDirectory.set(layout.buildDirectory.dir("generated/flutterEmbedding"))
}

val extractFlutterJni by tasks.registering(Sync::class) {
    engineJars.forEach { engineJar ->
        from(zipTree(engineJar)) {
            include("lib/*/libflutter.so")
        }
    }
    into(layout.buildDirectory.dir("generated/flutterJni"))
}

tasks.named("preBuild") {
    dependsOn(flutterEmbeddingClassesJar, extractFlutterJni)
}
