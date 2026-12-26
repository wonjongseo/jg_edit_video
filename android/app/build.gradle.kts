plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// One source of truth for the licensed audio assets: no duplicate binary files in Git.
val sharedAudioDir = layout.buildDirectory.dir("generated/frameAudio")
val syncFrameAudio by tasks.registering(Sync::class) {
    from(rootProject.file("../ios/VideoEditApp/BuiltInMusic")) { into("music"); include("catalog.json", "full_m4a/*.m4a", "*.md") }
    from(rootProject.file("../ios/VideoEditApp/BuiltInSounds")) { into("effects"); include("catalog.json", "full_m4a/*.m4a", "*.md") }
    from(rootProject.file("../ios/VideoEditApp/StickerPack.json")) { into("stickers") }
    into(sharedAudioDir)
    doFirst {
        require(rootProject.file("../ios/VideoEditApp/StickerPack.json").isFile)
        require(rootProject.file("../ios/VideoEditApp/BuiltInMusic/catalog.json").isFile)
        require(rootProject.file("../ios/VideoEditApp/BuiltInSounds/catalog.json").isFile)
    }
}
// Optional upload key, supplied locally via environment variables. Never store credentials in Git.
val signingVariables = listOf("FRAME_UPLOAD_KEYSTORE", "FRAME_UPLOAD_STORE_PASSWORD", "FRAME_UPLOAD_KEY_ALIAS", "FRAME_UPLOAD_KEY_PASSWORD")
val signingValues = signingVariables.associateWith { providers.environmentVariable(it).orNull }
val hasUploadKey = signingValues.values.all { !it.isNullOrBlank() }
require(hasUploadKey || signingValues.values.all { it.isNullOrBlank() }) { "Incomplete FRAME upload signing configuration" }
android {
    if (hasUploadKey) {
        signingConfigs.create("frameUpload") {
            storeFile = file(requireNotNull(signingValues["FRAME_UPLOAD_KEYSTORE"]))
            require(storeFile?.isFile == true) { "FRAME upload keystore is missing" }
            storePassword = signingValues["FRAME_UPLOAD_STORE_PASSWORD"]
            keyAlias = signingValues["FRAME_UPLOAD_KEY_ALIAS"]
            keyPassword = signingValues["FRAME_UPLOAD_KEY_PASSWORD"]
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("frameUpload")
    }
    sourceSets.getByName("main").assets.srcDir(sharedAudioDir)
    androidResources { noCompress += "m4a" }
    namespace = "com.jongseowon.frameeditor"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.jongseowon.frameeditor"
        minSdk = 26
        targetSdk = 36
        versionCode = providers.gradleProperty("frameVersionCode").orElse("1").get().toInt().also { require(it > 0) }
        versionName = providers.gradleProperty("frameVersionName").orElse("1.0.0").get()
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

tasks.named("preBuild").configure { dependsOn(syncFrameAudio) }

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    val composeBom = platform("androidx.compose:compose-bom:2025.11.00")
    implementation(composeBom)
    androidTestImplementation(composeBom)
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    implementation("androidx.activity:activity-compose:1.12.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.4")
    implementation("androidx.media3:media3-exoplayer:1.11.1")
    implementation("androidx.media3:media3-ui:1.11.1")
    implementation("androidx.media3:media3-transformer:1.11.1")
    implementation("androidx.media3:media3-effect:1.11.1")
    implementation("com.alphacephei:vosk-android:0.3.75")
    implementation("com.google.mlkit:translate:17.0.3")
    implementation("com.google.mlkit:language-id:17.0.6")
    implementation("com.google.mlkit:segmentation-selfie:16.0.0-beta6")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.10.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
