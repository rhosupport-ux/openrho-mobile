plugins {
    id("opencode.android.library")
}

android {
    defaultConfig.testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    packaging.resources.excludes += setOf("META-INF/*.kotlin_module", "META-INF/versions/9/OSGI-INF/MANIFEST.MF")
}

// The terminal view (libvterm, MIT, inside termlib) and ssh are ConnectBot's own libraries, Apache-2.0.
dependencies {
    implementation(libs.termlib)
    implementation(libs.sshlib)
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    androidTestImplementation(platform(libs.compose.bom))
    androidTestImplementation(libs.junit)
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.compose.ui.test.junit4)
    debugImplementation(libs.compose.ui.test.manifest)
}
