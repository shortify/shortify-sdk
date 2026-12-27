plugins {
    id("com.android.application") version "9.5.3"
    // Supply the same compiler as the KMP library to AGP's built-in Kotlin.
    kotlin("android") version "2.5.0" apply false
}

android {
    namespace = "com.shortify.example"
    compileSdk = 37
    defaultConfig {
        applicationId = "com.shortify.example"
        minSdk = 24
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("androidx.lifecycle:lifecycle-process:2.10.0")
    implementation("com.shortify:shortify:0.1.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}
