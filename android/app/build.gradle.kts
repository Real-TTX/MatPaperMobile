plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "info.schmoldt.matpaper"
    compileSdk { version = release(libs.versions.compileSdk.get().toInt()) { minorApiLevel = libs.versions.compileSdkMinor.get().toInt() } }

    defaultConfig {
        applicationId = "info.schmoldt.matpaper"
        minSdk = libs.versions.minSdk.get().toInt()
        targetSdk = libs.versions.targetSdk.get().toInt()
        versionCode = System.getenv("VERSION_CODE")?.toInt() ?: 1
        versionName = "0.1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    androidResources { localeFilters += listOf("en", "de") }

    // The release key never lies in the repository: its place comes from the environment. Without it a release is signed with the debug key (to try it only).
    val keyFile = System.getenv("ANDROID_KEYSTORE")
    if (keyFile != null) signingConfigs.create("release") {
        storeFile = file(keyFile)
        storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
        keyAlias = System.getenv("ANDROID_KEY_ALIAS")
        keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
    }

    buildTypes {
        debug { applicationIdSuffix = ".debug" }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    lint {
        // a text without its German counterpart ends the build
        error += "MissingTranslation"
        // texts read in an answer to a tap, never while a page is drawn: the first check cannot tell them apart
        disable += listOf("LocalContextGetResourceValueCall", "GradleDependency", "AndroidGradlePluginVersion", "NewerVersionAvailable")
    }
}

dependencies {
    implementation(project(":matkit"))
    implementation(libs.navigation.compose)
    implementation(libs.work.runtime)
    implementation(libs.exifinterface)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    implementation(libs.zoomable)
    implementation(libs.mlkit.document.scanner)
    implementation(libs.code.scanner)
    testImplementation(libs.junit)
    testImplementation(libs.mockwebserver)
    testImplementation(libs.coroutines.test)
    androidTestImplementation(libs.test.ext)
    androidTestImplementation(libs.test.runner)
    androidTestImplementation(libs.uiautomator)
}
