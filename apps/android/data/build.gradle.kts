plugins {
    id("vox.android.library")
    id("vox.android.test")
    alias(libs.plugins.android.legacy.kapt)
}

android {
    namespace = "md.vox.android.data"
    defaultConfig {
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    // Cases the unit and instrumentation tests both run.
    listOf("test", "androidTest").forEach { sourceSets.getByName(it).kotlin.directories.add("src/sharedTest/kotlin") }
    sourceSets.getByName("androidTest").assets.srcDirs("$projectDir/schemas", rootProject.projectDir.parentFile.parentFile.resolve("Packages/contracts/fixtures"))
}

kapt {
    arguments {
        arg("room.schemaLocation", "$projectDir/schemas")
    }
}

dependencies {
    implementation(project(":capture-domain"))
    implementation(project(":core-bridge"))
    implementation(libs.serialization.json)
    implementation(libs.room.runtime)
    implementation(libs.room.ktx)
    implementation(libs.datastore.preferences)
    implementation(libs.coroutines.android)
    kapt(libs.room.compiler)
    compileOnly(libs.work.runtime.ktx)

    androidTestImplementation(libs.androidx.test.core)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.room.testing)
}
