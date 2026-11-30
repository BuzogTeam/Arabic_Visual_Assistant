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

gradle.projectsEvaluated {
    subprojects {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            val javaTarget = tasks.withType<JavaCompile>()
                .firstOrNull { it.name.contains("Debug") || it.name.contains("Release") }
                ?.targetCompatibility
                ?: tasks.withType<JavaCompile>().firstOrNull()?.targetCompatibility
                ?: "17"
            compilerOptions {
                jvmTarget.set(
                    when (javaTarget) {
                        "1.8", "8" -> org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_1_8
                        "11" -> org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11
                        "17" -> org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
                        "21" -> org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_21
                        else -> org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
                    }
                )
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
