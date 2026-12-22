import hashlib
import json
import re
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent


class PinnedMotionTest(unittest.TestCase):
    def test_pinned_and_unmodified(self):
        lines = (ROOT / 'PINNED').read_text().splitlines()
        self.assertEqual(lines[0], 'rhobear75/rhobear-design@3f05888d190b769a3da3b3cc72673a9645b74c79 motion/')
        self.assertEqual(lines[1:], ['4481ce7ef91d3b105cf3c932a606a8403c3d2b970c8750102f24f4cabbeed552  tokens.json'])
        for line in lines[1:]:
            digest, name = line.split('  ')
            self.assertEqual(hashlib.sha256((ROOT / name).read_bytes()).hexdigest(), digest)

    def test_native_adapter_constants_match_pin(self):
        tokens = json.loads((ROOT / 'tokens.json').read_text())
        paths = [
            ROOT.parent / 'android/core/src/main/kotlin/ai/opencode/core/motion/HouseMotion.kt',
            ROOT.parent / 'ios/OpenCode/Core/Motion/HouseMotion.swift',
        ]
        for path in paths:
            source = path.read_text()
            for group in ('duration', 'stagger', 'blur', 'distance'):
                for key, expected in tokens[group].items():
                    name = group + key[0].upper() + key[1:]
                    match = re.search(r'\b' + name + r'(?:\s*:\s*Double)?\s*=\s*(\d+)', source)
                    self.assertIsNotNone(match, str(path) + ':' + name)
                    self.assertEqual(int(match.group(1)), expected, str(path) + ':' + name)
            self.assertRegex(source, r'reducedDuration(?:\s*:\s*Double)?\s*=\s*100\b')


if __name__ == '__main__':
    unittest.main()
