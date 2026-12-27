plugins {
    `java-library`
    `maven-publish`
}

group = "com.shortify"
version = "0.2.0"

repositories { mavenCentral() }

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
    withSourcesJar()
    withJavadocJar()
}

tasks.withType<JavaCompile>().configureEach {
    options.release.set(17)
    options.encoding = "UTF-8"
}

dependencies {
    api("com.google.code.gson:gson:2.14.0")
    testImplementation("junit:junit:4.13.2")
}

tasks.test {
    inputs.property("shortifyMockUrl", providers.environmentVariable("SHORTIFY_MOCK_URL").orElse(""))
}

publishing {
    publications {
        create<MavenPublication>("java") { from(components["java"]) }
    }
    repositories {
        maven { name = "localBuild"; url = uri(layout.buildDirectory.dir("repository")) }
    }
}

// Both local testing and Central staging use the same publications.
apply(from = rootProject.file("../ci/pom.gradle.kts"))
