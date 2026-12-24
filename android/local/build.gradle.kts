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
}
