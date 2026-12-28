pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        // A parte Kotlin do `rustls-platform-verifier`. Só ela vem daqui.
        exclusiveContent {
            forRepository {
                maven(
                    "https://github.com/rustls/rustls-platform-verifier/raw/" +
                        "maven-archive/android-release-support/maven/",
                )
            }
            filter { includeGroup("org.rustls") }
        }
    }
}

rootProject.name = "popcorn-time-rs"
include(":app")
