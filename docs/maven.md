# Shortify for Gradle and Maven

Kotlin Multiplatform, Android, JVM and Java packages are available from `https://maven.shortify.com`. Downloads are public. No token, GitHub account or Shortify API key is needed to install them.

## Gradle

In `settings.gradle.kts`, add the repository inside `dependencyResolutionManagement.repositories`. Keep your existing repositories. The exclusive filter sends only `com.shortify` requests to Shortify and prevents a different repository from supplying those modules.

```kotlin
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        exclusiveContent {
            forRepository { maven { url = uri("https://maven.shortify.com") } }
            filter { includeGroup("com.shortify") }
        }
    }
}
```

Choose one dependency for the consumer module in `build.gradle.kts`.

### Kotlin Multiplatform

```kotlin
kotlin {
    sourceSets.commonMain.dependencies {
        implementation("com.shortify:shortify:0.2.0")
    }
}
```

Gradle selects the matching Android, JVM, iOS device or Apple silicon simulator variant using Gradle module metadata. Leave metadata enabled. See the [Kotlin guide](../kotlin/README.md) for compiler requirements and shared code.

### Android or Kotlin JVM

```kotlin
dependencies {
    implementation("com.shortify:shortify:0.2.0")
}
```

This works in Android apps written in Kotlin or Java. Start with the [Android sample](../examples/android/README.md). Use only client keys on mobile. The JVM variant also includes [ShortifyServer](../kotlin/README.md#kotlin-server).

### Java backend

```kotlin
dependencies {
    implementation("com.shortify:shortify-java:0.2.0")
}
```

The standalone [Java client](../java/README.md) requires Java 17 or newer.

## Apache Maven

In your backend's `pom.xml`, merge the repository and dependency into the corresponding sections of `<project>`.

```xml
<repositories>
  <repository>
    <id>shortify</id>
    <url>https://maven.shortify.com</url>
    <releases><checksumPolicy>fail</checksumPolicy></releases>
    <snapshots><enabled>false</enabled></snapshots>
  </repository>
</repositories>
<dependencies>
  <dependency>
    <groupId>com.shortify</groupId>
    <artifactId>shortify-java</artifactId>
    <version>0.2.0</version>
  </dependency>
</dependencies>
```

## Check your setup

- Run `./gradlew :app:assembleDebug` in an Android app or `mvn dependency:tree -Dincludes=com.shortify` in a Maven project.
- A missing dependency usually means the URL was added to plugin repositories or the build is using a company mirror. Check [Kotlin versions](https://maven.shortify.com/com/shortify/shortify/maven-metadata.xml) and [Java versions](https://maven.shortify.com/com/shortify/shortify-java/maven-metadata.xml). Allow the repository through your mirror if needed.
- Each artifact has an OpenPGP signature and checksum files. Verify signatures against the [public key](../ci/release-public.asc), primary fingerprint `C1611072D20B7B359A16B402F1BC3EAEB1DD80DB`.
- For development from a checkout, see [local Gradle builds](testing.md#gradle).
