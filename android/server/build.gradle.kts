plugins {
    id("opencode.android.library")
}

android {
    namespace = "ai.opencode.server"
    // Shared test support (WireFixture, the network block's guard plugin) for modules above.
    testFixtures { enable = true }
    defaultConfig.testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
}

dependencies {
    api(project(":core"))
    api(libs.okhttp)
    implementation(libs.okhttp.sse)
    testImplementation(libs.okhttp.mockwebserver)
    androidTestImplementation(libs.junit)
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
    testFixturesApi(testFixtures(project(":core")))
}
