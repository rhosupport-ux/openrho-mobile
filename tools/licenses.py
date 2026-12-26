#!/usr/bin/env python3
"""Writes the open-source licenses each app shows in Settings: ios/Licenses/licenses.txt and
android/core/src/main/assets/licenses/licenses.txt.

Run it from anywhere after a package changed: python3 tools/licenses.py [ios|android]
The iPhone's packages come from ios/Package.resolved, Android's from the list below.
"""
import base64, json, pathlib, re, sys, urllib.error, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
APACHE = "https://www.apache.org/licenses/LICENSE-2.0.txt"


def web(address):
    with urllib.request.urlopen(address, timeout=30) as answer:
        return answer.read().decode("utf-8").strip()


def github(path, version):
    for name in ("LICENSE", "LICENSE.md", "LICENSE.txt", "LICENSE-MIT"):
        for tag in (version, f"v{version}"):
            try:
                return web(f"https://raw.githubusercontent.com/{path}/{tag}/{name}")
            except urllib.error.HTTPError:
                continue
    raise SystemExit(f"no license found: {path} {version}")


def file(path):
    return (ROOT / path).read_text().strip()


def both():
    yield "OpenCode Mobile, which this app is built from", "https://github.com/anomalyco/opencode-mobile", file("provenance/opencode-mobile-LICENSE.txt")
    yield "sherpa-onnx, the voice on this phone", "https://github.com/k2-fsa/sherpa-onnx", github("k2-fsa/sherpa-onnx", "master")
    yield "ONNX Runtime", "https://github.com/microsoft/onnxruntime", github("microsoft/onnxruntime", "main")
    yield ("Kyutai Pocket TTS and the voice Alba", "https://github.com/kyutai-labs/pocket-tts",
           "Voices by Kyutai Pocket TTS, running on this device. Downloaded as the sherpa-onnx project's int8 ONNX export.\n"
           "Voice \"Alba\": \"Casual\" performed by Alba MacKenna (Kyutai voice recordings), https://huggingface.co/kyutai/tts-voices.\n"
           "Both under Creative Commons Attribution 4.0 International: https://creativecommons.org/licenses/by/4.0/")
    yield "Pele, for diagrams", "", file("ios/Vendor/Mermaid/LICENSE-pele.txt")
    yield "Material Symbols", "https://github.com/google/material-design-icons", github("google/material-design-icons", "master")


def ios():
    yield from both()
    yield "three.js, for 3D files", "https://threejs.org", file("ios/Vendor/StlViewer/LICENSE-three.txt")
    yield "llama.cpp, for the models on this iPhone", "https://github.com/ggml-org/llama.cpp", github("ggml-org/llama.cpp", "master")
    yield "llama.swift", "https://github.com/mattt/llama.swift", file("ios/Vendor/llama.swift/LICENSE.md")
    yield "AnyLanguageModel, changed for this app", "https://github.com/mattt/AnyLanguageModel", file("ios/Vendor/AnyLanguageModel/LICENSE")
    yield "Model Context Protocol Swift SDK, for connectors", "https://github.com/modelcontextprotocol/swift-sdk", github("modelcontextprotocol/swift-sdk", "1.0.0")
    yield "resvg, for SVG pictures", "https://github.com/linebender/resvg", github("linebender/resvg", "0.50.0")
    for pin in json.loads(file("ios/Package.resolved"))["pins"]:
        address = pin["location"].removesuffix(".git")
        yield pin["identity"], address, github(address.split("github.com/")[1], pin["state"]["version"])


def android():
    yield from both()
    yield "three.js, for 3D files", "https://threejs.org", file("android/feature/media/src/main/assets/stl/LICENSE-three.txt")
    yield "llama.cpp, for the models on this phone", "https://github.com/ggml-org/llama.cpp", file("provenance/llama.cpp-LICENSE.txt")
    yield "Inter", "https://rsms.me/inter", file("android/core/src/main/assets/licenses/Inter-OFL.txt")
    yield "OpenMono", "", file("android/core/src/main/assets/licenses/OpenMono-OFL.txt")
    apache = web(APACHE)
    for name, address in (
        ("AndroidX, Jetpack Compose, CameraX, Media3 and Glance", "https://developer.android.com/jetpack/androidx"),
        ("Kotlin, kotlinx.coroutines and kotlinx.serialization", "https://kotlinlang.org"),
        ("OkHttp and Okio", "https://square.github.io/okhttp"),
        ("Ktor and kotlin-logging", "https://ktor.io"),
        ("Coil", "https://coil-kt.github.io/coil"),
        ("Firebase Cloud Messaging", "https://firebase.google.com"),
        ("ZXing", "https://github.com/zxing/zxing"),
        ("Stream's WebRTC for Android", "https://github.com/GetStream/webrtc-android"),
        ("LiveKit for Android", "https://github.com/livekit/client-sdk-android"),
        ("cbssh, for terminals over ssh", "https://github.com/connectbot/cbssh"),
        ("Tink, inside cbssh", "https://github.com/tink-crypto/tink-java"),
        ("KyberKotlin and KeccakKotlin, inside cbssh", "https://github.com/ronhombre/KyberKotlin"),
    ):
        yield name, address, apache
    yield "WebRTC", "https://webrtc.org", base64.b64decode(web("https://webrtc.googlesource.com/src/+/refs/heads/main/LICENSE?format=TEXT")).decode().strip()
    yield "termlib, for the terminals", "https://github.com/connectbot/termlib", github("connectbot/termlib", "main")
    yield "libvterm, inside termlib", "https://github.com/neovim/libvterm", web("https://raw.githubusercontent.com/connectbot/termlib/main/lib/src/main/cpp/libvterm/LICENSE")
    yield "KStateMachine, inside cbssh", "https://github.com/KStateMachine/kstatemachine", github("KStateMachine/kstatemachine", "master")
    yield "jBCrypt, inside cbssh", "https://github.com/kruton/jbcrypt", github("kruton/jbcrypt", "master")
    yield "SLF4J, inside cbssh", "https://www.slf4j.org", github("qos-ch/slf4j", "master")
    yield "JLaTeXMath for Android", "https://github.com/noties/jlatexmath-android", github("noties/jlatexmath-android", "master")
    yield "MCP Kotlin SDK", "https://github.com/modelcontextprotocol/kotlin-sdk", github("modelcontextprotocol/kotlin-sdk", "0.17.0")


def unwrap(text):
    """The same words with the lines a license was broken into joined again: a phone breaks them itself."""
    lines = []
    for line in text.splitlines():
        words, last = line.strip(), lines[-1] if lines else ""
        joins = len(last) > 45 and bool(words) and not re.match(r"([-*•─]|\(?\w{1,2}[.)] |https?:|Copyright)", words) and not re.search(r"[─=-]{5}", last + words)
        lines[len(lines) - joins:] = [f"{last} {words}" if joins else words]
    return "\n".join(lines)


def write(name, parts):
    """The same text is printed once, under all the names it holds for."""
    texts = {}
    for title, address, text in parts:
        texts.setdefault(unwrap(text), []).append(f"{title}\n{address}".strip())
    line = "\n\n" + "─" * 24 + "\n\n"
    path = ROOT / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(line.join("\n".join(names) + "\n\n" + text for text, names in texts.items()) + "\n")


if "android" not in sys.argv[1:]:
    write("ios/Licenses/licenses.txt", ios())
if "ios" not in sys.argv[1:]:
    write("android/core/src/main/assets/licenses/licenses.txt", android())
