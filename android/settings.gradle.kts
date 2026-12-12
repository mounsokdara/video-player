pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_PROJECT)
    repositories {
        google()
        // io.flutter:* engine artifacts (armeabi_v7a_release, arm64_v8a_release,
        // ...) only ever exist on Flutter's own storage bucket below, never on
        // Maven Central. Without this filter Gradle still tries Central first
        // for them, and on CI runners that regularly means a 429 from Central
        // (shared IP ranges get rate-limited) failing the whole build - no
        // amount of retrying helps, since Central was never going to have it.
        mavenCentral {
            content { excludeGroup("io.flutter") }
        }
        maven(url = "https://storage.googleapis.com/download.flutter.io") {
            content { includeGroup("io.flutter") }
        }
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")
