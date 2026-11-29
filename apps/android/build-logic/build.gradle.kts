plugins {
    `kotlin-dsl`
}

group = "md.vox.android.buildlogic"

dependencyLocking {
    lockAllConfigurations()
}

// The Kotlin Gradle plugin resolves BouncyCastle 1.80.x for its publishing validation tasks.
// Keep the whole BouncyCastle family on 1.85 (the first release with the current
// security fixes) so the artifacts stay aligned.
val bouncyCastleVersion = "1.85"
configurations.matching { it.name == "kotlinBouncyCastleConfiguration" }.configureEach {
    resolutionStrategy.eachDependency {
        if (requested.group == "org.bouncycastle" && requested.name.endsWith("-jdk18on")) {
            useVersion(bouncyCastleVersion)
            because("BouncyCastle 1.85 carries the current security fixes")
        }
    }
}

java {
    toolchain {
        languageVersion = JavaLanguageVersion.of(17)
    }
}

dependencies {
    compileOnly("com.android.tools.build:gradle:9.1.1")
}

gradlePlugin {
    plugins {
        register("androidApplication") {
            id = "vox.android.application"
            implementationClass = "AndroidApplicationConventionPlugin"
        }
        register("androidLibrary") {
            id = "vox.android.library"
            implementationClass = "AndroidLibraryConventionPlugin"
        }
        register("androidCompose") {
            id = "vox.android.compose"
            implementationClass = "AndroidComposeConventionPlugin"
        }
        register("androidTest") {
            id = "vox.android.test"
            implementationClass = "AndroidTestConventionPlugin"
        }
    }
}
