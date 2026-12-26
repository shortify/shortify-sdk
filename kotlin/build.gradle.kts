import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    kotlin("multiplatform") version "2.5.0"
    kotlin("plugin.serialization") version "2.5.0"
    id("com.android.kotlin.multiplatform.library") version "9.5.3"
    id("org.jetbrains.dokka") version "2.2.0"
    `maven-publish`
}

group = "com.shortify"
version = "0.1.0"

kotlin {
    jvm { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }
    android {
        namespace = "com.shortify.sdk"
        compileSdk = 37
        minSdk = 24
        withHostTest {}
        compilerOptions { jvmTarget.set(JvmTarget.JVM_17) }
    }
    // The Intel CI simulator runs in a separate Gradle invocation. Never add
    // its test target to the published module metadata.
    if (providers.gradleProperty("shortifyIntelTest").isPresent) iosX64()
    listOf(iosArm64(), iosSimulatorArm64()).forEach { target ->
        // Keep developer machine paths out of distributed Kotlin/Native IR.
        target.compilerOptions {
            freeCompilerArgs.add("-Xklib-relative-path-base=${projectDir.absolutePath}")
        }
    }

    sourceSets {
        val ktor = "3.6.2"
        commonMain.dependencies {
            implementation("io.ktor:ktor-client-core:$ktor")
            api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.11.0")
        }
        jvmMain.dependencies { implementation("io.ktor:ktor-client-okhttp:$ktor") }
        androidMain.dependencies {
            implementation("io.ktor:ktor-client-okhttp:$ktor")
            implementation("com.android.installreferrer:installreferrer:2.2")
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
        }
        iosMain.dependencies { implementation("io.ktor:ktor-client-darwin:$ktor") }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation("io.ktor:ktor-client-mock:$ktor")
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
        }
    }
}

tasks.withType<Test>().configureEach {
    inputs.property("shortifyMockUrl", providers.environmentVariable("SHORTIFY_MOCK_URL").orElse(""))
}

dokka {
    dokkaPublications.configureEach {
        // Keep generated API documentation reproducible without external link lookups.
        offlineMode.set(true)
    }
}

val apiDocs by tasks.registering(Jar::class) {
    archiveClassifier.set("javadoc")
    from(tasks.named("dokkaGeneratePublicationHtml"))
    from("../LICENSE") { into("META-INF") }
}

publishing {
    publications.withType<MavenPublication>().configureEach {
        artifact(apiDocs)
    }
    repositories {
        maven { name = "localBuild"; url = uri(layout.buildDirectory.dir("repository")) }
    }
}

// Both local testing and Central staging use the same publications.
apply(from = rootProject.file("../ci/pom.gradle.kts"))
