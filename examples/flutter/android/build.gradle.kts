allprojects {
    repositories {
        if (project.hasProperty("shortifyLocal")) {
            maven {
                url = uri(rootProject.file("../../../kotlin/build/repository"))
                content { includeGroup("com.shortify") }
            }
        }
        maven {
            url = uri("https://maven.shortify.com")
            content { includeGroup("com.shortify") }
        }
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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
