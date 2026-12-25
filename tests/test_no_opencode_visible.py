"""No user-visible text says OpenCode: the app is OpenRho and its commands are rho.

Reads the shipped sources on both platforms: every Android string resource in every language (any spelling), every manifest label, and
every Kotlin and Swift string literal that names OpenCode as a word or gives an `opencode` command, any field that
shows "opencode" as its placeholder, the pictures and shared files named after it, and any spelling handed straight to a view (Text, Label, a title...). Code identifiers (OpenCodeClient, ai.opencode.*, OpenCode/ paths, X-OpenCode-* headers) are not
words and pass. Tests, debug-only source sets and the exceptions in ALLOWED below are left out.
"""
from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
ANDROID_NS = '{http://schemas.android.com/apk/res/android}'

# The word itself (not OpenCodeClient, OpenCode.foo, OpenCode/Path or OpenCode-iOS-…), a command, a link, a username.
WORD = re.compile(r'(?<![\w.@/-])(?:OpenCode|OPENCODE)(?![\w./-])')
COMMAND = re.compile(r'\bopencode (?:pair|serve|service|web|run|auth)\b|\bopencode://team', re.IGNORECASE)
# The server's fixed username is a wire value; showing it as a field's placeholder is not.
PLACEHOLDER = re.compile(r'placeholder\w*\s*[:=(]\s*"opencode"|USERNAME_PLACEHOLDER\s*=\s*"opencode"', re.IGNORECASE)
# Any spelling, even lowercase, as a word in text handed straight to a view. Lowercase `opencode` elsewhere is
# usually a wire value (the server's username, a provider id, a URL scheme), so it is checked only here.
SHOWN = re.compile(
    r'\b(?:Text|Label|Button|Toggle|Section|navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue'
    r'|contentDescription|title|subtitle)\s*[(=:]\s*(?:(?:text\s*=|verbatim:)\s*)?"((?:[^"\\\n]|\\.)*)"'
)
SHOWN_WORD = re.compile(r'(?<![\w.@/-])opencode(?![\w./-])', re.IGNORECASE)


# What a person sees without a word on screen: the picture beside a call, and a shared file's name.
PICTURE = re.compile(r'\b(?:Image|UIImage)\((?:named:\s*)?"(opencode[^"]*)"', re.IGNORECASE)
FILE_NAME = re.compile(r'suggestedFileName\("(opencode[^"]*)"', re.IGNORECASE)


def visible(text):
    return WORD.search(text) or COMMAND.search(text)
LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')

# (path suffix, literal regex, why it may stay). Keep each one as narrow as it can be.
ALLOWED = [
    # Third-party providers a person connects to their own server: their real names, shown only when connected.
    ('/server/model/Models.kt', r'^OpenCode( Zen)?$', 'provider names reported by the server'),
    ('/server/model/Project.kt', r'^OpenCode( Go)?$', 'provider names reported by the server'),
    ('/server/live/Payloads.kt', r'^(opencode|OpenCode Zen)$', 'provider id and name, compared, not shown'),
    ('/Server/OpenCodeClient+Models.swift', r'^OpenCode( Zen)?$', 'provider names reported by the server'),
    ('/Server/OpenCodeClient+Payloads.swift', r'^OpenCode Zen$', 'provider name, compared, not shown'),
    ('/Session/SessionView+Chrome.swift', r'^OpenCode( Go)?$', 'provider names reported by the server'),
    ('/voice/VoiceProvider.kt', r'^OpenCode$', 'the OpenCode Console voice provider, only when the server routes calls there'),
    ('/settings/VoiceSettingsFeature.kt', r'^OpenCode$', 'the OpenCode Console voice provider'),
    ('/Voice/VoiceProvider.swift', r'^OpenCode$', 'the OpenCode Console voice provider'),
    ('/Settings/VoiceSettingsView.swift', r'^OpenCode$', 'the OpenCode Console voice provider'),
    ('/Settings/VoiceKeySource.swift', r'OpenCode Console workspace', 'the OpenCode Console voice provider'),
    # Wire constants: changing them breaks decryption or the server's lookup.
    ('/notifications/NotificationCrypto.kt', r'^OpenCode mobile notifications v2$', 'HKDF info, must match the server'),
    ('/Notifications/NotificationCrypto.swift', r'^OpenCode mobile notifications v2$', 'HKDF info, must match the server'),
    # A developer playground's sample transcript: a shell command over the upstream source tree.
    ('/Tuning/Playgrounds/PlaygroundFixtureEngine+Replays.swift', r"^rg -n 'ComposerTunables' OpenCode$", 'developer fixture'),
    # App-private folders, never shown; renaming them would lose what is stored there.
    ('.swift', r'^OpenCode$', 'only inside appending(component:)'),
]


def shipped(path):
    parts = path.relative_to(ROOT).parts
    if any(p in ('test', 'androidTest', 'debug', 'build', 'testFixtures') for p in parts):
        return False
    return not any(p.endswith(('Tests', 'UITests')) for p in parts)


def allowed(path, line, text):
    for suffix, pattern, _ in ALLOWED:
        if str(path).endswith(suffix) and re.search(pattern, text):
            if suffix == '.swift' and 'appending(component:' not in line:
                continue
            return True
    return False


def android_resource_hits():
    for path in sorted(ROOT.glob('android/**/src/main/res/values*/*.xml')):
        if not shipped(path):
            continue
        for element in ET.parse(path).getroot():
            if element.tag in ('string', 'plurals', 'string-array'):
                text = ''.join(element.itertext())
                # Resources hold only what people read, never a wire value, so any spelling counts.
                if re.search('opencode', text, re.IGNORECASE):
                    yield f'{path.relative_to(ROOT)}: {element.get("name")}: {text.strip()[:100]}'


def manifest_hits():
    for path in sorted(ROOT.glob('android/**/src/main/AndroidManifest.xml')):
        for element in ET.parse(path).getroot().iter():
            for attribute in ('label', 'description'):
                value = element.get(ANDROID_NS + attribute)
                if value and not value.startswith('@') and visible(value):
                    yield f'{path.relative_to(ROOT)}: {element.get(ANDROID_NS + "name")} {attribute}="{value}"'


def literal_hits():
    sources = [*ROOT.glob('android/**/src/main/**/*.kt'), *ROOT.glob('ios/Open*/**/*.swift')]
    for path in sorted(p for p in sources if shipped(p)):
        for number, line in enumerate(path.read_text(errors='replace').splitlines(), 1):
            if line.lstrip().startswith(('//', '*', '/*', 'import ')):
                continue
            if PLACEHOLDER.search(line):
                yield f'{path.relative_to(ROOT)}:{number}: opencode as a placeholder'
            for match in [*PICTURE.finditer(line), *FILE_NAME.finditer(line)]:
                yield f'{path.relative_to(ROOT)}:{number}: {match.group(1)}'
            for match in SHOWN.finditer(line):
                if SHOWN_WORD.search(match.group(1)) and not visible(match.group(1)) and not allowed(path, line, match.group(1)):
                    yield f'{path.relative_to(ROOT)}:{number}: shown: "{match.group(1)[:100]}"'
            for match in LITERAL.finditer(line):
                text = match.group(1)
                if visible(text) and not allowed(path, line, text):
                    yield f'{path.relative_to(ROOT)}:{number}: "{text[:100]}"'


class NoOpenCodeVisibleTest(unittest.TestCase):
    def test_android_string_resources(self):
        self.assertEqual([], list(android_resource_hits()))

    def test_android_manifest_labels(self):
        self.assertEqual([], list(manifest_hits()))

    def test_android_drawings(self):
        """Their mark once stood on every notification and widget: a drawing no text check sees."""
        named = [str(p.relative_to(ROOT)) for p in (ROOT / 'android').glob('**/src/*/res/*/*') if 'opencode' in p.name.lower()]
        self.assertEqual([], [path for path in named if shipped(ROOT / path)])

    def test_kotlin_and_swift_literals(self):
        self.assertEqual([], list(literal_hits()))


if __name__ == '__main__':
    unittest.main()
