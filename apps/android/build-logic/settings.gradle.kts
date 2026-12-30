// Each group is looked up only where it lives. Unfiltered, Gradle asked Google and Maven Central for
// the Portal-only kotlin-dsl plugin before the Portal, and an error from either (not a clean 404)
// failed the build ("could not resolve plugin artifact"): the intermittent CI failure at
// "Resolve Gradle plugins". Dependency verification still checks every artifact.
pluginManagement {
    repositories {
        exclusiveContent {
            forRepository { gradlePluginPortal() }
            filter { includeGroupByRegex("org\\.gradle\\.kotlin.*") }
        }
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
    }
}

rootProject.name = "vox-android-build-logic"
