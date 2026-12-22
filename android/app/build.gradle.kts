import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// A release build must be signed with the real upload key. Without it Gradle used
// to fall back to the debug key, which Google Play rejects and which anyone can forge.
val isReleaseSigningConfigured = keystorePropertiesFile.exists() || System.getenv("STORE_FILE") != null

gradle.taskGraph.whenReady {
    val releaseRequested = allTasks.any { t ->
        t.name.contains("Release", ignoreCase = true) &&
            (t.name.startsWith("assemble") || t.name.startsWith("bundle") || t.name.startsWith("package"))
    }
    if (releaseRequested && !isReleaseSigningConfigured &&
        System.getenv("ALLOW_DEBUG_SIGNED_RELEASE") != "1") {
        throw GradleException(
            "Release signing is not configured (no android/key.properties or STORE_FILE). " +
                "Refusing to sign a release with the debug key. For a local smoke test only, " +
                "set ALLOW_DEBUG_SIGNED_RELEASE=1."
        )
    }
}

android {
    namespace = "com.caldim.budgettracker"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by flutter_local_notifications (java.time on older Android).
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.caldim.budgettracker"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (isReleaseSigningConfigured) {
            create("release") {
                val keyAliasProp = keystoreProperties.getProperty("keyAlias") ?: System.getenv("KEY_ALIAS")
                val keyPasswordProp = keystoreProperties.getProperty("keyPassword") ?: System.getenv("KEY_PASSWORD")
                val storeFileProp = keystoreProperties.getProperty("storeFile") ?: System.getenv("STORE_FILE")
                val storePasswordProp = keystoreProperties.getProperty("storePassword") ?: System.getenv("STORE_PASSWORD")

                if (storeFileProp != null) {
                    val resolvedStoreFile = rootProject.file(storeFileProp)
                    if (resolvedStoreFile.exists()) {
                        keyAlias = keyAliasProp
                        keyPassword = keyPasswordProp
                        storeFile = resolvedStoreFile
                        storePassword = storePasswordProp
                    } else {
                        throw GradleException("Production release keystore not found at: ${resolvedStoreFile.absolutePath}")
                    }
                }
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (isReleaseSigningConfigured) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
