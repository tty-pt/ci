plugins {
    id("com.android.application") version "8.7.0"
    id("org.jetbrains.kotlin.android") version "2.0.21"
}

val resolvedAppId = System.getenv("APP_ID")?.takeIf { it.isNotBlank() } ?: "pt.tty.app"
val resolvedAppName = System.getenv("APP_NAME")?.takeIf { it.isNotBlank() } ?: "tty-pt"
val resolvedAssetsDir = System.getenv("APP_ASSETS_DIR")?.takeIf { it.isNotBlank() } ?: "../../build/assets"
val resolvedResDir = System.getenv("APP_RES_DIR")?.takeIf { it.isNotBlank() } ?: "../../build/android-res"
val appCaps = (System.getenv("APP_CAPABILITIES") ?: "")
    .split(Regex("[,;\\s]+"))
    .map { it.trim().lowercase() }
    .filter { it.isNotEmpty() }
    .toSet()
val capAudio = appCaps.contains("audio") || appCaps.contains("mic") || appCaps.contains("microphone")
val capCamera = appCaps.contains("camera") || appCaps.contains("video")
val hasLauncherIcon = file("$resolvedResDir/mipmap-xhdpi/ic_launcher.png").isFile

val generatedManifest = layout.buildDirectory.file("generated/mobile/AndroidManifest.xml").get().asFile
generatedManifest.parentFile.mkdirs()
run {
    var manifestXml = file("AndroidManifest.xml").readText()
    val extraPerms = buildString {
        if (capAudio) {
            appendLine("    <uses-permission android:name=\"android.permission.RECORD_AUDIO\" />")
            appendLine("    <uses-permission android:name=\"android.permission.MODIFY_AUDIO_SETTINGS\" />")
        }
        if (capCamera) {
            appendLine("    <uses-permission android:name=\"android.permission.CAMERA\" />")
            appendLine("    <uses-feature android:name=\"android.hardware.camera\" android:required=\"false\" />")
        }
    }
    if (extraPerms.isNotEmpty()) {
        manifestXml = manifestXml.replace("    <application", "$extraPerms\n    <application")
    }
    if (hasLauncherIcon && !manifestXml.contains("android:icon=")) {
        manifestXml = manifestXml.replace(
            "        android:label=\"\${appName}\"",
            "        android:icon=\"@mipmap/ic_launcher\"\n        android:label=\"\${appName}\""
        )
    }
    generatedManifest.writeText(manifestXml)
}

android {
    namespace = "pt.tty.axil"
    compileSdk = 35
    buildToolsVersion = "35.0.0"
    ndkVersion = System.getenv("ANDROID_NDK_VERSION") ?: "27.2.12479018"

    defaultConfig {
        applicationId = resolvedAppId
        minSdk = 24
        targetSdk = 35
        versionCode = (System.getenv("APP_VERSION_CODE")?.takeIf { it.isNotBlank() } ?: "1").toInt()
        versionName = System.getenv("APP_VERSION_NAME")?.takeIf { it.isNotBlank() } ?: "1.0.0"
        manifestPlaceholders["appName"] = resolvedAppName
        buildConfigField("boolean", "CAP_AUDIO", capAudio.toString())
        buildConfigField("boolean", "CAP_CAMERA", capCamera.toString())

        val abis = (System.getenv("ANDROID_ABIS")?.takeIf { it.isNotBlank() } ?: "arm64-v8a,x86_64")
            .split(Regex("[,\\s]+"))
            .map { it.trim() }
            .filter { it.isNotEmpty() }
        ndk {
            abiFilters += abis
        }

        externalNativeBuild {
            cmake {
                val ndkPrefix = System.getenv("APP_NDK_PREFIX")?.takeIf { it.isNotBlank() }
                    ?: System.getenv("SITE_NDK_PREFIX")?.takeIf { it.isNotBlank() }
                    ?: "${rootDir}/../../build/android-sysroot"
                arguments("-DAPP_NDK_PREFIX=$ndkPrefix")
            }
        }
    }

    val keystorePath = System.getenv("ANDROID_KEYSTORE_PATH")
    if (!keystorePath.isNullOrBlank()) {
        signingConfigs {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("ANDROID_STORE_PASS") ?: ""
                keyAlias = System.getenv("ANDROID_KEY_ALIAS") ?: ""
                keyPassword = System.getenv("ANDROID_KEY_PASS") ?: ""
            }
        }
    }

    buildTypes {
        getByName("release") {
            isMinifyEnabled = false
            if (!keystorePath.isNullOrBlank()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    buildFeatures {
        buildConfig = true
    }

    sourceSets {
        getByName("main") {
            manifest.srcFile(generatedManifest)
            kotlin.srcDirs("src/main/kotlin")
            res.srcDirs("res", resolvedResDir)
            assets.srcDirs(resolvedAssetsDir)
        }
    }

    externalNativeBuild {
        cmake {
            path = file("CMakeLists.txt")
            version = System.getenv("CMAKE_VERSION") ?: "3.22.1"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.activity:activity-ktx:1.9.3")
}
