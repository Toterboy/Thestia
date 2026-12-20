// Lokaler Fork (third_party/llama_flutter_android, Basis 0.2.6).
//
// WAS DER FORK AENDERT (28.11.2026) - und warum:
//
//   1. "id("kotlin-android")" ist weg. Der Flutter-Plugin-Loader wendet
//      das Kotlin-Plugin selbst an (android.builtInKotlin=false) - das
//      Plugin soll es nicht noch einmal anwenden (so machen es die
//      anderen Forks in diesem Projekt auch).
//
//   2. compileSdk = 37 (das Level der App). Mit 35 wuerde der
//      Root-Build das Level nachtraeglich auf 37 heben - und genau das
//      scheitert mit "It is too late to set compileSdk".
//
//   3. Java/Kotlin auf 17 (wie die App) und die Kotlin-Plugin-Version
//      auf die der App (2.3.20).
//
//   4. Die JNI-Bridge bleibt unveraendert, die llama.cpp-Version steht
//      in der CMakeLists (android/CMakeLists.txt) - dort ist sie mit
//      einem Blick zu sehen und zu aendern.
//
//   5. (20.12.2026) Die ProGuard-Regeln des Plugins liegen in
//      consumer-rules.pro und reisen per consumerProguardFiles MIT:
//      die JNI-Bruecke sucht Java-Seiten beim Namen, und die
//      Verkleinerung (R8) der App hat genau das kaputtgemacht (stiller
//      Absturz beim Modell-Laden, siehe Datei-Kopf dort).
//
// DIE LIZENZ BLEIBT: MIT (LICENSE im Verzeichnis).
group = "com.write4me.llama_flutter_android"
version = "1.0.0"

// Die Kotlin-Version des Projekts (die App nutzt 2.3.20).
extra["kotlinVersion"] = "2.3.20"

buildscript {
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        // Das AGP der App (9.1.1) - ein zweites AGP im Plugin waere
        // eine Versionskiste fuer nichts.
        classpath("com.android.tools.build:gradle:9.1.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.3.20")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

android {
    namespace = "com.write4me.llama_flutter_android"

    // Target Android 15 with 16KB page size support
    compileSdk = 37

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        minSdk = 26  // Android 8.0 (for SharedMemory support)

        // THESTIA-PATCH (20.12.2026): Die JNI-Brücke sucht Java-Seiten
        // beim Namen - die Regeln dagegen reisen MIT dem Plugin und
        // landen in jedem Release-Build, der es einbindet. Der Grund:
        // der stille Absturz beim Modell-Laden (R8 verkürzte
        // "invoke" des Fortschritts-Rückrufs, siehe consumer-rules.pro).
        consumerProguardFiles("consumer-rules.pro")

        ndk {
            // NUR ARM64 (28.11.2026): So baut das Original. Das spart
            // bei jedem Build drei native compilationen - und die
            // Inferenz laeuft auf den 64-Bit-Geraeten, die praktisch
            // alle Geraete sind. Auf einem 32-Bit-Geraet (armeabi-v7a)
            // laesst sich kein Modell laden; der Screen sagt das dann.
            abiFilters.addAll(listOf("arm64-v8a"))
        }

        externalNativeBuild {
            cmake {
                // Android 15 16KB page size compliance
                cppFlags += listOf(
                    "-std=c++17",
                    "-O3",
                    "-fvisibility=hidden",
                    "-Wl,-z,max-page-size=16384"
                )

                // ARM64 optimization flags
                arguments += listOf(
                    "-DANDROID_ARM_NEON=ON",
                    "-DGGML_CPU_AARCH64=ON",
                    "-DGGML_DOTPROD=ON"
                )
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("CMakeLists.txt")
            version = "3.22.1"
        }
    }

    dependencies {
        implementation("org.jetbrains.kotlin:kotlin-stdlib:2.3.20")
        implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.9.0")
        implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")

        testImplementation("org.jetbrains.kotlin:kotlin-test")
        testImplementation("org.mockito:mockito-core:5.0.0")
    }

    testOptions {
        unitTests.all {
            it.useJUnitPlatform()
        }
    }
}
