plugins {
    id("opencode.android.feature")
}

android {
    namespace = "ai.opencode.feature.voice"
}

// The graph is acyclic: media, voice, system < transcript, composer, settings < session < drawer <
// app.
dependencies {
    implementation(libs.webrtc)
    // The voice that reads on the phone itself, and where its files are.
    implementation(project(":localvoice"))
    implementation(project(":local"))
    implementation(libs.androidx.lifecycle.process)
    // Audio in Calls: plays an agent's track on the call's route.
    implementation(libs.media3.exoplayer)
    // System back (and predictive back) steps the floating call's card and sheet down.
    implementation(libs.androidx.activity.compose)
    // The real VoiceHapticEngine (Vibrator, ProcessLifecycleOwner) in the ported teardown test.
    testImplementation(libs.robolectric)
}
