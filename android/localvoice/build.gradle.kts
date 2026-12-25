import java.security.MessageDigest

plugins {
    id("opencode.android.library")
}

android {
    defaultConfig.testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    defaultConfig.consumerProguardFiles("consumer-rules.pro")
}

// For a phone nobody can copy files to (a test lab): -PvoiceFiles=<folder> puts them inside the test app.
androidComponents {
    onVariants { variant ->
        providers.gradleProperty("voiceFiles").orNull?.let { folder ->
            variant.androidTest?.sources?.assets?.addStaticSourceDirectory(folder)
        }
    }
}

// The speech engine exactly as its project published it: sherpa-onnx (Apache-2.0), with ONNX Runtime (MIT) linked in.
val engine = "com.k2fsa.sherpa.onnx:sherpa-onnx-static-link-onnxruntime:2.0.4@aar"
val engineSum = "0a8a733aeec4da28f0a22375606ee1c7d8b9c7125babd707a9a0d4e3a3975087"
val engineFile: Configuration = configurations.create("engineFile") { isTransitive = false }

dependencies {
    engineFile(engine)
    implementation(engine)
    // The module plugin turns Compose on for every module, and it will not compile without this.
    implementation(libs.compose.ui)
    androidTestImplementation(libs.junit)
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
}

val checkEngine = tasks.register("checkEngine") {
    val files = engineFile.incoming.files
    val expected = engineSum
    inputs.files(files)
    doLast {
        val bytes = files.singleFile.readBytes()
        val sum = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        check(sum == expected) { "The speech engine file is not the pinned one: $sum" }
    }
}

tasks.named("preBuild") { dependsOn(checkEngine) }
