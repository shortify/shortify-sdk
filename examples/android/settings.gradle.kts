pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositories {
        maven {
            url = uri("../../kotlin/build/repository")
            content { includeGroup("com.shortify") }
        }
        google()
        mavenCentral()
    }
}
rootProject.name = "shortify-example"
