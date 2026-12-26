plugins {
    id("opencode.android.feature")
}

android {
    namespace = "ai.opencode.feature.terminals"
}

dependencies {
    // The terminal view is ConnectBot's own library, unmodified (Apache-2.0; libvterm inside, MIT).
    implementation(libs.termlib)
    implementation(project(":terminal"))
    implementation(libs.androidx.activity.compose)
    testImplementation(libs.robolectric)
}
