// Module list is fixed in Phase 0 so parallel area agents never edit this file.
pluginManagement {
    includeBuild("build-logic")
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        // The speech engine of :localvoice, from its project's own releases (the sum is checked there).
        exclusiveContent {
            forRepository {
                ivy("https://github.com/k2-fsa/sherpa-onnx/releases/download/") {
                    patternLayout { artifact("v[revision]/[artifact]-[revision].[ext]") }
                    metadataSources { artifact() }
                }
            }
            filter { includeGroup("com.k2fsa.sherpa.onnx") }
        }
    }
}

rootProject.name = "opencode-android"

include(
    ":app",
    ":core",
    ":server",
    ":engine",
    ":local",
    ":phone",
    ":feature:session",
    ":feature:transcript",
    ":feature:composer",
    ":feature:drawer",
    ":feature:settings",
    ":feature:voice",
    ":feature:media",
    ":feature:system",
    ":feature:terminals",
    ":devtools",
    ":localvoice",
    ":terminal",
)
