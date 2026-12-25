plugins {
    id("opencode.android.library")
}

android {
    namespace = "ai.opencode.phone"
}

// The model library: plain Kotlin over OkHttp, plus the foreground work that keeps a load alive.
// The engine (:engine) is built beside this module by its owner; this one stays UI-free.
dependencies {
    implementation(project(":core"))
    api(libs.okhttp)
    testImplementation(libs.okhttp.mockwebserver)
    // ModelDownloads: the job service, the dataSync service and the notification.
    testImplementation(libs.robolectric)
}
