import org.gradle.kotlin.dsl.withGroovyBuilder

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
subprojects {
    project.evaluationDependsOn(":app")
}

// The onnxruntime Flutter plugin (v1.4.1) hardcodes compileSdkVersion 33 in
// its own build.gradle, but the androidx artifacts it resolves (fragment
// 1.7.1, window 1.2.0, lifecycle 2.7.0, core 1.13.1, ...) declare AAR
// metadata requiring compile SDK 34+, which fails its own
// checkReleaseAarMetadata task. Override it after all projects are
// evaluated (still before AGP creates tasks).
subprojects {
    if (name == "onnxruntime") {
        afterEvaluate {
            withGroovyBuilder {
                "android" {
                    "compileSdkVersion"(36)
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
