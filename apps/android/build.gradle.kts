// AGP's own classpath (the plugins below) pins older guava, BouncyCastle, jose4j and jdom2
// releases. Raise them to the lowest versions with the current security fixes. Constraints
// only raise modules that are already on the classpath; they add nothing new.
buildscript {
    dependencies {
        constraints {
            listOf(
                "com.google.guava:guava:33.7.2-jre",
                "org.bouncycastle:bcprov-jdk18on:1.85",
                "org.bouncycastle:bcpkix-jdk18on:1.85",
                "org.bouncycastle:bcutil-jdk18on:1.85",
                "org.bitbucket.b_c:jose4j:0.9.6",
                "org.jdom:jdom2:2.0.6.1",
            ).forEach { floor -> classpath(floor) { because("security fix") } }
        }
    }
}

plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.android.library) apply false
    alias(libs.plugins.android.ai.pack) apply false
    alias(libs.plugins.android.legacy.kapt) apply false
    alias(libs.plugins.kotlin.compose) apply false
    alias(libs.plugins.kotlin.serialization) apply false
    alias(libs.plugins.hilt) apply false
}

fun isOlderVersion(version: String, minimum: String): Boolean {
    fun parts(value: String) = value.split('.', '-').map { it.toIntOrNull() ?: 0 }
    val (a, b) = parts(version) to parts(minimum)
    for (i in 0 until maxOf(a.size, b.size)) {
        val diff = a.getOrElse(i) { 0 } - b.getOrElse(i) { 0 }
        if (diff != 0) return diff < 0
    }
    return false
}

// AGP runs lint (also for its annotation extraction) from a detached configuration that
// dependency constraints and resolution strategies don't reach, and its Android tools modules
// pin older guava and BouncyCastle releases. Raise those dependencies in the tools modules'
// metadata instead, so every graph that pulls them in gets the fixed versions.
@CacheableRule
abstract class AndroidToolsSecurityFloors : ComponentMetadataRule {
    override fun execute(context: ComponentMetadataContext) {
        if (!context.details.id.group.startsWith("com.android.tools")) return
        context.details.allVariants {
            withDependencies {
                forEach { dependency ->
                    val minimum = minimumFor(dependency.group, dependency.name) ?: return@forEach
                    val current = dependency.versionConstraint.requiredVersion
                    if (current.isNotEmpty() && isOlder(current, minimum)) {
                        dependency.version { require(minimum) }
                        dependency.because("security fix")
                    }
                }
            }
        }
    }

    private fun minimumFor(group: String, name: String): String? = when {
        group == "com.google.guava" && name == "guava" -> "33.7.2-jre"
        group == "org.bouncycastle" && name.endsWith("-jdk18on") -> "1.85"
        group == "org.bitbucket.b_c" && name == "jose4j" -> "0.9.6"
        group == "org.jdom" && name == "jdom2" -> "2.0.6.1"
        else -> null
    }

    private fun isOlder(version: String, minimum: String): Boolean {
        fun parts(value: String) = value.split('.', '-').map { it.toIntOrNull() ?: 0 }
        val (a, b) = parts(version) to parts(minimum)
        for (i in 0 until maxOf(a.size, b.size)) {
            val diff = a.getOrElse(i) { 0 } - b.getOrElse(i) { 0 }
            if (diff != 0) return diff < 0
        }
        return false
    }
}

allprojects {
    dependencies.components.all<AndroidToolsSecurityFloors>()

    dependencyLocking {
        lockAllConfigurations()
        // ScrawlKit is a debug-only development tool from ~/.m2, present on some machines only.
        ignoredDependencies.add("dev.kitlangton.scrawl:*")
    }

    // AGP resolves its Unified Test Platform (host-side test runner) from internal
    // configurations whose transitive pins lag behind security releases. Raise those
    // libraries to patched versions; nothing here ships in the app.
    configurations.matching { it.name.startsWith("_internal-unified-test-platform") }.configureEach {
        resolutionStrategy.eachDependency {
            val minimum = when {
                requested.group == "io.netty" && requested.version.orEmpty().startsWith("4.1.") -> "4.1.137.Final"
                requested.group == "com.google.guava" && requested.name == "guava" -> "33.7.2-jre"
                requested.group == "org.bouncycastle" && requested.name.endsWith("-jdk18on") -> "1.85"
                else -> null
            }
            val current = requested.version
            if (minimum != null && current != null && isOlderVersion(current, minimum)) {
                useVersion(minimum)
                because("security fixes in the Unified Test Platform's transitive dependencies")
            }
        }
    }

    // ML Kit (vision-internal-vkp) pulls okhttp 3.0.0 into the shipped app, and no 3.x release has
    // the security fix, so raise it to the lowest fixed version (4.9.2) and keep okio consistent.
    // Annotation processors (kapt) pull an older guava. A constraint only raises a module that
    // is already in a graph; it never adds one.
    val securityFloors = listOf(
        "com.squareup.okhttp3:okhttp:4.9.2",
        "com.squareup.okio:okio:3.9.1",
        "com.google.guava:guava:33.7.2-jre",
    )
    val projectDependencies = dependencies
    configurations.configureEach {
        if (isCanBeDeclared) {
            val configurationName = name
            securityFloors.forEach { floor ->
                projectDependencies.constraints.add(configurationName, floor) { because("security fix") }
            }
        }
    }
}

val repositoryRoot = projectDir.parentFile.parentFile
val androidSbom = repositoryRoot.resolve("artifacts/android-release/vox-android-sbom.cdx.json")
val visualParityManifest = repositoryRoot.resolve("artifacts/android-parity/visual-parity-manifest.json")
val sbomInputs = files(
    listOf("app", "capture-domain", "core-bridge", "data", "platform-services", "wear")
        .map { projectDir.resolve("$it/gradle.lockfile") } +
        repositoryRoot.resolve("Packages/vox-core-rust/Cargo.lock"),
)

tasks.register<Exec>("generateAndroidSbom") {
    group = "build setup"
    description = "Generates a deterministic CycloneDX inventory from release dependency locks."
    inputs.files(sbomInputs)
    inputs.file("scripts/generate-android-sbom.py")
    outputs.file(androidSbom)
    commandLine("python3", "scripts/generate-android-sbom.py")
}

tasks.register<Exec>("validateAndroidSbom") {
    group = "verification"
    description = "Fails when the committed Android CycloneDX inventory is missing or stale."
    inputs.files(sbomInputs)
    inputs.file("scripts/generate-android-sbom.py")
    inputs.file(androidSbom)
    commandLine("python3", "scripts/generate-android-sbom.py", "--check")
}

tasks.register<Exec>("validateVisualParityEvidence") {
    group = "verification"
    description = "Validates the captured, explicitly unreviewed Android visual-story evidence."
    inputs.file("scripts/validate-visual-parity.py")
    inputs.file(visualParityManifest)
    inputs.files(repositoryRoot.resolve("artifacts/android-parity").walkTopDown().filter { it.isFile() }.toList())
    inputs.files(
        listOf("01-quick-capture.png", "03-settings.png", "04-models.png", "05-capture-presets.png")
            .map { repositoryRoot.resolve("artifacts/app-store-raw-latest/$it") },
    ).withPropertyName("canonicalIosVisualReferences")
    commandLine("python3", "scripts/validate-visual-parity.py")
}

tasks.register("releaseReadiness") {
    group = "verification"
    description = "Builds and validates optimized phone/Wear bundles and the locked dependency inventory."
    dependsOn(
        ":app:validateReleaseBundle",
        ":wear:validateWearReleaseBundle",
        "validateAndroidSbom",
        "validateVisualParityEvidence",
        "validateLocalIntelligenceEvaluations",
        "validatePhysicalCaptureEvidence",
    )
}

tasks.register("signedReleaseReadiness") {
    group = "verification"
    description = "Builds and verifies production-signed phone and Wear release bundles."
    dependsOn("releaseReadiness", ":app:validateSignedReleaseBundle", ":wear:validateSignedWearReleaseBundle")
}

tasks.register<Exec>("connectedDebugAndroidTestReinstall") {
    group = "verification"
    description = "Proves the adjusted free-quota policy across a real app uninstall and reinstall."
    dependsOn(":data:assembleDebugAndroidTest")
    outputs.upToDateWhen { false }
    commandLine("python3", "scripts/validate-reinstall-quota.py")
}

tasks.register<Exec>("connectedDebugAndroidTestLocalSpeech") {
    group = "verification"
    description = "Runs exact-hash real-speech inference through the production client with connectivity disabled."
    dependsOn(":app:assembleDebug", ":app:assembleDebugAndroidTest")
    outputs.upToDateWhen { false }
    commandLine("python3", "scripts/validate-local-speech.py")
}

tasks.register<Exec>("connectedDebugAndroidTestNamedModel") {
    group = "verification"
    description = "Qualifies one integrity-pinned Whisper/Parakeet model with real offline inference."
    dependsOn(":app:assembleDebug", ":app:assembleDebugAndroidTest")
    inputs.files(
        "scripts/validate-named-speech-model.py",
        "app/src/androidTest/kotlin/md/vox/android/NamedModelInferenceInstrumentationTest.kt",
    )
    commandLine("python3", "scripts/validate-named-speech-model.py")
}

// Mandatory fixture gate: ordinary connected tests intentionally fail if model inputs
// are missing. This task runs the general suite plus all provisioned inference cases.
tasks.register<Exec>("connectedDebugAndroidTestLocalIntelligence") {
    group = "verification"
    description = "Runs the full phone suite, four required ASR model tests and shared intelligence benchmarks."
    dependsOn(":app:assembleDebug", ":app:assembleDebugAndroidTest")
    commandLine("python3", "scripts/validate-local-intelligence.py", "--download-fixtures", "--output",
        layout.buildDirectory.dir("reports/local-intelligence").get().asFile)
}

tasks.register<Exec>("validateLocalIntelligenceEvaluations") {
    group = "verification"
    description = "Validates shared corpus integrity and retained model-backed parity results."
    commandLine("python3", "scripts/validate-intelligence-evaluations.py")
}

tasks.register<Exec>("validatePhysicalCaptureEvidence") {
    group = "verification"
    description = "Checks physical campaign evidence integrity without relabeling unavailable hardware as passed."
    commandLine("python3", "scripts/validate-physical-capture.py")
}

tasks.register<Exec>("physicalCaptureReadiness") {
    group = "verification"
    description = "Requires the complete Pixel/Samsung and Drive/OneDrive hardware qualification matrix."
    commandLine("python3", "scripts/validate-physical-capture.py", "--require-complete")
}

// TEMP cache-fallback probe for PR #479; reverted before merge.
