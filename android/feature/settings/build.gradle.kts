plugins {
    id("opencode.android.feature")
}

android {
    namespace = "ai.opencode.feature.settings"
    // Robolectric resolves the Material Symbol drawables (WhatsNewDotSymbolTests).
    testOptions.unitTests.isIncludeAndroidResources = true
}

// The first start's pictures, voices and cards: one copy for both phones.
androidComponents {
    onVariants { it.sources.assets?.addStaticSourceDirectory("../../../shared") }
}

// The graph is acyclic: media, voice, system < transcript, composer, settings < session < drawer <
// app.
dependencies {
    api(project(":feature:voice"))
    api(project(":feature:system"))
    // Settings › Advanced › Developer shows the devtools screen (devtools depends only on core and server).
    implementation(project(":devtools"))
}

dependencies {
    implementation(libs.androidx.navigation3.runtime)
    implementation(libs.androidx.navigation3.ui)
}

// Settings › Models on this phone: the model files, and the phone as one more computer.
dependencies {
    implementation(project(":local"))
    implementation(libs.androidx.lifecycle.process)
}

// Pairing scanner (servers/): CameraX frames decoded by ZXing; the camera permission launcher.
dependencies {
    implementation(libs.androidx.activity.compose)
    implementation(libs.camerax.core)
    implementation(libs.camerax.camera2)
    implementation(libs.camerax.lifecycle)
    implementation(libs.camerax.compose)
    implementation(libs.zxing.core)
}

// What's New's dot symbol (vector drawable on a Canvas) in the ported WhatsNewDotSymbolTests.
dependencies {
    testImplementation(libs.robolectric)
}

// The key door's tests answer over real HTTP, as a computer behind the relay does.
dependencies {
    testImplementation(testFixtures(project(":server")))
}
