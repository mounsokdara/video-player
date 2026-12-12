allprojects {
    repositories {
        google()
        // io.flutter:* engine artifacts (armeabi_v7a_release, arm64_v8a_release,
        // ...) only ever exist on Flutter's own storage bucket below, never on
        // Maven Central. Without this filter Gradle still tries Central first
        // for them, and on CI runners that regularly means a 429 from Central
        // (shared IP ranges get rate-limited) failing the whole build - no
        // amount of retrying helps, since Central was never going to have it.
        // settings.gradle.kts has the same filter on its own repo block, but
        // repositoriesMode is PREFER_PROJECT, so this one - not that one - is
        // what actually resolves dependencies.
        mavenCentral {
            content { excludeGroup("io.flutter") }
        }
        maven {
            url = uri("https://storage.googleapis.com/download.flutter.io")
            content { includeGroup("io.flutter") }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
