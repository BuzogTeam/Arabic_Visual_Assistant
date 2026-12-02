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

    // إجبار جميع المكتبات الفرعية (مثل onesignal_flutter) على استخدام نسختي AGP و Kotlin المحفوظتين محلياً
    buildscript {
        configurations.all {
            resolutionStrategy.eachDependency {
                if (requested.group == "com.android.tools.build" && requested.name == "gradle") {
                    useVersion("8.11.1")
                }
                if (requested.group == "org.jetbrains.kotlin" && requested.name == "kotlin-gradle-plugin") {
                    useVersion("2.2.20")
                }
            }
        }
    }

    // استبدال مكتبات TensorFlow Lite بمكتبة LiteRT الرسمية (1.0.1) لحل تعارض Namespace مع AGP 9
    configurations.all {
        resolutionStrategy.dependencySubstitution {
            substitute(module("org.tensorflow:tensorflow-lite"))
                .using(module("com.google.ai.edge.litert:litert:1.0.1"))
            substitute(module("org.tensorflow:tensorflow-lite-api"))
                .using(module("com.google.ai.edge.litert:litert-api:1.0.1"))
            substitute(module("org.tensorflow:tensorflow-lite-gpu"))
                .using(module("com.google.ai.edge.litert:litert-gpu:1.0.1"))
            substitute(module("org.tensorflow:tensorflow-lite-gpu-api"))
                .using(module("com.google.ai.edge.litert:litert-gpu-api:1.0.1"))
        }
    }

    // توحيد إصدار Kotlin إلى JVM 17 لجميع المكتبات الفرعية (لمنع تعارض Java 17 مع Kotlin 1.8)
    tasks.configureEach {
        if (this.javaClass.name.contains("KotlinCompile")) {
            try {
                val compilerOptions = this.javaClass.getMethod("getCompilerOptions").invoke(this)
                val jvmTargetClass = Class.forName("org.jetbrains.kotlin.gradle.dsl.JvmTarget")
                val jvm17 = jvmTargetClass.getMethod("fromTarget", String::class.java).invoke(null, "17")
                val jvmTargetProp = compilerOptions.javaClass.getMethod("getJvmTarget").invoke(compilerOptions)
                jvmTargetProp.javaClass.getMethod("set", Any::class.java).invoke(jvmTargetProp, jvm17)
            } catch (_: Exception) {
                try {
                    val kotlinOptions = this.javaClass.getMethod("getKotlinOptions").invoke(this)
                    kotlinOptions.javaClass.getMethod("setJvmTarget", String::class.java).invoke(kotlinOptions, "17")
                } catch (_: Exception) {}
            }
        }
    }

    // إجبار جميع المكتبات والوحدات الفرعية على استخدام compileSdk و NDK و Build-Tools و Java 17
    afterEvaluate {
        extensions.findByName("android")?.let { androidExt ->
            try {
                androidExt.javaClass
                    .getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                    .invoke(androidExt, 36)
            } catch (_: Exception) {
                try {
                    androidExt.javaClass
                        .getMethod("setCompileSdk", Int::class.javaObjectType)
                        .invoke(androidExt, 36)
                } catch (_: Exception) {}
            }
            try {
                val compileOptions = androidExt.javaClass
                    .getMethod("getCompileOptions")
                    .invoke(androidExt)
                compileOptions.javaClass
                    .getMethod("setSourceCompatibility", JavaVersion::class.java)
                    .invoke(compileOptions, JavaVersion.VERSION_17)
                compileOptions.javaClass
                    .getMethod("setTargetCompatibility", JavaVersion::class.java)
                    .invoke(compileOptions, JavaVersion.VERSION_17)
            } catch (_: Exception) {}
            try {
                androidExt.javaClass
                    .getMethod("setNdkVersion", String::class.java)
                    .invoke(androidExt, "27.3.13750724")
            } catch (_: Exception) {}
            try {
                val localNdkDir = file("C:\\AppData\\Local\\Android\\sdk\\ndk\\27.3.13750724")
                if (localNdkDir.exists()) {
                    androidExt.javaClass
                        .getMethod("setNdkPath", String::class.java)
                        .invoke(androidExt, localNdkDir.absolutePath)
                }
            } catch (_: Exception) {}
            try {
                androidExt.javaClass
                    .getMethod("setBuildToolsVersion", String::class.java)
                    .invoke(androidExt, "36.1.0")
            } catch (_: Exception) {}
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
