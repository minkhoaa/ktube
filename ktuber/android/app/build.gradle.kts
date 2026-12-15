plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ktuber.ktuber"
    compileSdk = maxOf(flutter.compileSdkVersion, 35)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ktuber.ktuber"
        minSdk = 24
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Signing with debug keys so `flutter build apk --release --split-per-abi` works out-of-the-box.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // Note: ABI splits and abiFilters are managed by Flutter Gradle Plugin
    // so `flutter build apk --release --split-per-abi` and `flutter build appbundle`
    // both work without conflicting splits.abi / ndk.abiFilters configurations.
    packaging {
        resources {
            excludes += setOf(
                "META-INF/LICENSE*",
                "META-INF/NOTICE*",
                "META-INF/AL2.0",
                "META-INF/LGPL2.1",
                "**/*.kotlin_builtins",
                "DebugProbesKt.bin",
                "META-INF/androidx/**",
                "META-INF/**/*.txt",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(project(":media-engine"))
    implementation("androidx.core:core-ktx:1.15.0")
}

flutter {
    source = "../.."
}
