import org.gradle.api.publish.PublishingExtension
import org.gradle.api.publish.maven.MavenPublication

configure<PublishingExtension> {
    publications.withType<MavenPublication>().configureEach {
        pom {
            name.set(if (project.name == "shortify-java") "Shortify Java SDK" else "Shortify Kotlin Multiplatform SDK")
            description.set("Shortify SDK for short links, deep links, analytics and attribution")
            url.set("https://github.com/shortify/shortify-sdk")
            licenses {
                license {
                    name.set("Apache License, Version 2.0")
                    url.set("https://www.apache.org/licenses/LICENSE-2.0.txt")
                    distribution.set("repo")
                }
            }
            developers {
                developer {
                    id.set("shortify")
                    name.set("Shortify")
                    url.set("https://shortify.com")
                }
            }
            scm {
                url.set("https://github.com/shortify/shortify-sdk")
                connection.set("scm:git:https://github.com/shortify/shortify-sdk.git")
                developerConnection.set("scm:git:ssh://git@github.com/shortify/shortify-sdk.git")
            }
        }
    }
}
