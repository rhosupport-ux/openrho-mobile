plugins {
    id("opencode.android.library")
}

android {
    namespace = "ai.opencode.local"
}

dependencies {
    api(project(":engine"))
    api(project(":phone"))
    api(project(":server"))
    testImplementation(testFixtures(project(":server")))

    // Connectors: the official MCP client, over the app's one OkHttp client.
    implementation(libs.mcp.kotlin.sdk.client) {
        // The offline store has the JVM logging artifact, not the SDK's Android variant.
        exclude(group = "io.github.oshai", module = "kotlin-logging")
    }
    implementation(libs.kotlin.logging.jvm)
    implementation(libs.ktor.client.core)
    implementation(libs.ktor.client.okhttp)
    // A connector's sign-in page opens in a Custom Tab; the browser brings activity 1.9.0, which
    // the app's own 1.13.0 raises.
    implementation(libs.androidx.browser)
    implementation(libs.androidx.activity.compose)
}
