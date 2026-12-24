import java.net.URI
import java.security.MessageDigest

plugins {
    id("opencode.android.library")
}

android {
    namespace = "ai.opencode.engine"
    // Its strip tool takes the debug tables out of the engine: 330 MB as published, 31 MB in the app.
    ndkVersion = "28.2.13676358"
    defaultConfig {
        minSdk = 33
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk { abiFilters += "arm64-v8a" }
    }
    // The engine is started as a program, so it must lie on the disk as a file.
    packaging.jniLibs.useLegacyPackaging = true
}

/**
 * llama.cpp for Android as its makers publish it (MIT), unchanged, pinned by its checksum. Only the
 * server and what it needs.
 */
abstract class FetchEngine @Inject constructor(private val files: FileSystemOperations, private val archives: ArchiveOperations) : DefaultTask() {
    @get:Input abstract val address: Property<String>

    @get:Input abstract val sha256: Property<String>

    @get:OutputDirectory abstract val into: DirectoryProperty

    @TaskAction
    fun fetch() {
        val archive = temporaryDir.resolve("engine.tar.gz")
        URI(address.get()).toURL().openStream().use { source -> archive.outputStream().use { source.copyTo(it) } }
        val digest = MessageDigest.getInstance("SHA-256")
        archive.inputStream().use { source ->
            val buffer = ByteArray(1 shl 20)
            while (true) {
                val read = source.read(buffer)
                if (read < 0) break
                digest.update(buffer, 0, read)
            }
        }
        val found = digest.digest().joinToString("") { "%02x".format(it) }
        check(found == sha256.get()) { "The engine's file is not the one we checked: $found" }
        files.sync {
            from(archives.tarTree(archives.gzip(archive))) {
                include(
                    "*/llama-server", "*/libllama-server-impl.so", "*/libllama-common.so", "*/libmtmd.so", "*/libllama.so",
                    "*/libggml.so", "*/libggml-base.so", "*/libggml-cpu-android_*.so",
                )
                // Android unpacks only files named lib*.so.
                eachFile { path = "arm64-v8a/" + if (name == "llama-server") "libllama-server.so" else name }
                includeEmptyDirs = false
            }
            into(into)
        }
        archive.delete()
    }
}

val fetchEngine = tasks.register<FetchEngine>("fetchEngine") {
    address = "https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-bin-android-arm64.tar.gz"
    sha256 = "a0c7515f835dcc79ee53e67d4153fe90c7737539ef4d77ecacbe7ed3233f8c84"
}

androidComponents.onVariants { variant ->
    variant.sources.jniLibs?.addGeneratedSourceDirectory(fetchEngine, FetchEngine::into)
}

dependencies {
    api(project(":core"))
    implementation(libs.okhttp)
    testImplementation(libs.okhttp.mockwebserver)
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
}
