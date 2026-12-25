"""No shipped source of the app names an address of the first makers (Neo, 25 Dec 2026: no pop-ups or
links that lead to other companies). Nothing is uploaded to them and none of their pages or pictures is
opened or fetched.

Two exceptions: the pasted-link reader, which must still know an old pairing link when a person pastes
one, and license notices.
"""
from pathlib import Path
import re
import unittest

from test_no_opencode_visible import ROOT, shipped

ADDRESS = re.compile(r'opencode\.ai|anomalyco\.workers|kitlangton\.com|anoma\.ly', re.IGNORECASE)
READERS = {'OpenCodePairingLink.kt'}
TEXT = {'.kt', '.java', '.xml', '.json', '.txt', '.md', '.html', '.js', '.properties', '.pro', '.svg', '.toml'}


def hits(sources):
    for path in sorted(p for p in sources if p.is_file() and p.suffix in TEXT and shipped(p)):
        if path.name in READERS or re.search('licen[cs]e|notice', path.name, re.IGNORECASE):
            continue
        for number, line in enumerate(path.read_text(errors='replace').splitlines(), 1):
            if ADDRESS.search(line):
                yield f'{path.relative_to(ROOT)}:{number}: {line.strip()[:120]}'


class NoForeignAddressesTest(unittest.TestCase):
    def test_android_sources(self):
        self.assertEqual([], list(hits(ROOT.glob('android/**/src/main/**/*'))))


if __name__ == '__main__':
    unittest.main()
