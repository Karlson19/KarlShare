import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.karlshare.karlshare"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.karlshare.karlshare"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            // Populated from android/key.properties (gitignored). Until that
            // file exists, the release buildType falls back to debug signing so
            // local release builds still succeed.
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    // Packed, the app is about half the size. It is handed from phone to phone,
    // so that counts for more than the space it takes once it is installed.
    packaging { jniLibs { useLegacyPackaging = true } }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                // Good enough to try on your own phone. Android refuses to
                // update an app signed with one key by an APK signed with
                // another, so never hand this build to anyone.
                logger.warn("KarlShare: no android/key.properties, signing with the debug key.")
                signingConfigs.getByName("debug")
            }
        }
    }
}

// A library brings code for Intel phones and Chromebooks, and KarlShare is not
// built for those. They would take that as a sign, look for KarlShare there, and
// close. Without it they run the code for ARM.
androidComponents {
    onVariants(selector().withBuildType("release")) {
        it.packaging.jniLibs.excludes.addAll("lib/x86/*", "lib/x86_64/*")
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
    implementation("androidx.core:core-ktx:1.17.0")
}
