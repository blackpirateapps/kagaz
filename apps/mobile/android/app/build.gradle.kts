import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.blackpirate.kagaz"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.blackpirate.kagaz"
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val releaseKeys = rootProject.file("key.properties")
    val ciKeystore = providers.environmentVariable("KAGAZ_KEYSTORE_PATH").orNull
    if (ciKeystore != null || releaseKeys.isFile) {
        val localKeys = Properties()
        if (ciKeystore == null) {
            releaseKeys.inputStream().use(localKeys::load)
        }

        fun signingValue(property: String, environmentVariable: String): String =
            if (ciKeystore == null) {
                requireNotNull(localKeys.getProperty(property)) {
                    "Missing $property in android/key.properties"
                }
            } else {
                requireNotNull(providers.environmentVariable(environmentVariable).orNull) {
                    "Missing $environmentVariable for release signing"
                }
            }

        signingConfigs.create("release") {
            storeFile = rootProject.file(ciKeystore ?: signingValue("storeFile", "KAGAZ_KEYSTORE_PATH"))
            storePassword = signingValue("storePassword", "KAGAZ_KEYSTORE_PASSWORD")
            keyAlias = signingValue("keyAlias", "KAGAZ_KEY_ALIAS")
            keyPassword = signingValue("keyPassword", "KAGAZ_KEY_PASSWORD")
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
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
    implementation("androidx.work:work-runtime:2.11.0")
    implementation("net.java.dev.jna:jna:5.17.0@aar")
    testImplementation("junit:junit:4.13.2")
    testImplementation("net.java.dev.jna:jna:5.17.0@jar")
    testImplementation("org.json:json:20250107")
}
