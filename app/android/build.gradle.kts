allprojects {
    repositories {
        google()
        mavenCentral()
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
// AGP 9 / compileSdk alignment: some pub plugins (e.g. app_settings 5.2.0)
// hardcode compileSdkVersion 33, but their androidx dependencies declare
// minCompileSdk >= 34. Bump every Android library subproject to the Flutter
// compile SDK instead of patching plugin sources in ~/.pub-cache.
// NOTE: must be registered BEFORE `evaluationDependsOn(":app")` below — that
// line evaluates :app immediately, and afterEvaluate() throws on projects
// that are already evaluated.
subprojects {
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                if (compileSdk == null || compileSdk!! < 36) {
                    compileSdk = 36
                }
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
