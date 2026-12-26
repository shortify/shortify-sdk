pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositories {
        exclusiveContent {
            forRepository {
                maven {
                    url = if (providers.gradleProperty("shortifyLocal").isPresent)
                        uri("../../kotlin/build/repository") else uri("https://maven.shortify.com")
                }
            }
            filter { includeGroup("com.shortify") }
        }
        google()
        mavenCentral()
    }
}
rootProject.name = "shortify-example"
