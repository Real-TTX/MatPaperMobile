import java.util.Properties

pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

// MatKit for Android (github.com/Real-TTX/MatKit, android/) is built along from its checkout beside this repository; elsewhere: matkit.dir in local.properties
// or MATKIT_DIR. The versions of all libraries are in its catalogue.
val local = Properties().apply { file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) } }
val matKit = file(local.getProperty("matkit.dir") ?: System.getenv("MATKIT_DIR") ?: "../../MatKit/android")
check(File(matKit, "matkit").isDirectory) { "MatKit is missing at $matKit: check out https://github.com/Real-TTX/MatKit beside this repository" }

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
    versionCatalogs { create("libs") { from(files(File(matKit, "gradle/libs.versions.toml"))) } }
}

rootProject.name = "MatPaper"
include(":app", ":matkit")
project(":matkit").projectDir = File(matKit, "matkit")
