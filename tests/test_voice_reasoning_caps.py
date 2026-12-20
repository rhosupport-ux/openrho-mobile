from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class VoiceReasoningTest(unittest.TestCase):
    def test_voice_delegators_do_not_force_low_reasoning(self):
        for path in (
            'ios/OpenCode/Voice/VoiceDelegator.swift',
            'android/feature/voice/src/main/kotlin/ai/opencode/feature/voice/VoiceDelegator.kt',
        ):
            with self.subTest(path=path):
                source = (ROOT / path).read_text()
                self.assertIsNone(__import__('re').search(r'reasoningEffort\s*[:=]\s*"(?:low|minimal|none)"', source), path)
                self.assertIsNone(__import__('re').search(r'"reasoning"[^\n]*"effort"[^\n]*"(?:low|minimal|none)"', source), path)


if __name__ == '__main__':
    unittest.main()
