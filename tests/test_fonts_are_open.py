"""Every font file in this public repository carries the SIL Open Font License in its own name table.

A paid font (Berkeley Mono, a personal licence) shipped in the first public commit. A font's licence text travels
inside the file, so this reads the files themselves and needs no list to keep up to date.
"""
import pathlib
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
FONTS = {".ttf", ".otf", ".ttc", ".woff", ".woff2", ".eot"}
OPEN = "Open Font License"


def tracked():
    out = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
    return [ROOT / p for p in out.decode().split("\0") if p]


def is_open(data):
    return any(OPEN.encode(encoding) in data for encoding in ("utf-16-be", "latin-1"))


class FontsAreOpen(unittest.TestCase):
    def test_every_font_file_names_an_open_licence(self):
        fonts = [p for p in tracked() if p.suffix.lower() in FONTS and p.exists()]
        self.assertTrue(fonts, "the Android fonts should be here")
        self.assertEqual([str(p.relative_to(ROOT)) for p in fonts if not is_open(p.read_bytes())], [])

    def test_no_source_asks_for_the_paid_font(self):
        kinds = {".swift", ".kt", ".kts", ".plist", ".py", ".xml"}
        here = pathlib.Path(__file__).resolve()
        users = [str(p.relative_to(ROOT)) for p in tracked()
                 if p.suffix in kinds and p != here and p.exists() and b"BerkeleyMono" in p.read_bytes()]
        self.assertEqual(users, [])


if __name__ == "__main__":
    unittest.main()
