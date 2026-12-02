plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.mightyx3n.korie"
    // 37: the map's and navigation's AndroidX libraries are built against it.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Navigation (Ferrostar) uses java.time, which Android only has from 8.0: desugared.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "io.github.mightyx3n.korie"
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
        // Only the processors Flutter is built for. The map and navigation libraries also bring
        // 32-bit x86, and Android would then pick x86 on such a device and find no Flutter there.
        ndk {
            abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86_64")
        }
    }

    // Korie's own key, the same one the earlier Korie releases used, so new
    // builds install over old ones. The key file is not in git; set
    // KORIE_KEYSTORE (path) or put it at android/korie.keystore.
    signingConfigs {
        create("korie") {
            storeFile = file(System.getenv("KORIE_KEYSTORE") ?: "../korie.keystore")
            storePassword = System.getenv("KORIE_KEYSTORE_PASS") ?: "android"
            keyAlias = System.getenv("KORIE_KEY_ALIAS") ?: "debug"
            keyPassword = System.getenv("KORIE_KEY_PASS") ?: "android"
        }
    }

    // Release builds otherwise run Android lint over every plugin too (MapLibre's is heavy and
    // stalled the release build); Korie's own checks are flutter analyze and the tests.
    lint {
        checkReleaseBuilds = false
    }
    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = if (file(System.getenv("KORIE_KEYSTORE") ?: "../korie.keystore").exists())
                signingConfigs.getByName("korie") else signingConfigs.getByName("debug")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Setup › Allow Everything: talks to the TV's own adb (Wireless or Network debugging).
    // libadb-android: Apache-2.0 (or GPL-3.0); its pairing uses spake2-java (LGPL-3.0).
    implementation("com.github.MuntashirAkon:libadb-android:3.1.1")
    // TLS 1.3 with exported keys, which adb pairing needs: Apache-2.0.
    implementation("org.conscrypt:conscrypt-android:2.5.3")
    // Korie's own adb certificate: Bouncy Castle (MIT-style), the same build libadb uses.
    implementation("org.bouncycastle:bcpkix-jdk15to18:1.81")
    // Korie in a car: turn-by-turn navigation. Ferrostar core: BSD-3-Clause (Stadia Maps);
    // routes from the public Valhalla server of FOSSGIS. Needs Android 7.1 (Korie checks).
    implementation("com.stadiamaps.ferrostar:core:0.60.0")
    // Ferrostar's web requests (Apache-2.0); the same version the map uses.
    implementation("com.squareup.okhttp3:okhttp:5.4.0")
    // Maps' result pictures: MapLibre's own snapshots (the map plugin's MapLibre, BSD-2-Clause).
    implementation("org.maplibre.gl:android-sdk-opengl:13.7.1")
}
