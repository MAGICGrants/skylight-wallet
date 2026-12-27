allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Pin every subproject (incl. plugins like screen_protector) to a single
    // JVM target so Java (17) and Kotlin don't disagree and fail the build.
    afterEvaluate {
        (extensions.findByName("android") as? com.android.build.gradle.BaseExtension)?.apply {
            // Android 15+ can use 16 KB memory pages, and Play rejects bundles
            // whose native libraries are linked for 4 KB ("Your app does not
            // support 16 KB memory page sizes"). Under NDK r27 that alignment
            // is opt-in per module, and plugin modules do not inherit the app
            // module's settings -- each plugin compiles against the NDK it pins or
            // else AGP's default (28.2 under AGP 9.5, for flutter_zxing), not the
            // 28.1 that app/build.gradle.kts pins.
            //
            // flutter_zxing opts in for itself and comes out correct; setting
            // this for every subproject keeps a source-built plugin that does
            // not from introducing a misaligned library.
            defaultConfig {
                externalNativeBuild {
                    cmake {
                        arguments += "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON"
                    }
                }
            }

            compileOptions {
                sourceCompatibility = JavaVersion.VERSION_17
                targetCompatibility = JavaVersion.VERSION_17
            }
        }
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions {
                jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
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
