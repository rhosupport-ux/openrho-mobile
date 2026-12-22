"""translate.py: a redone string is translated again, not copied back from its own old translation."""

import tempfile
import unittest
from pathlib import Path
from unittest import mock

import translate

ENGLISH = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="widget_not_paired">Connect to your server</string>
    <string name="servers_title">Servers</string>
</resources>
"""
GERMAN = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="widget_not_paired">Mit deinem Computer verbinden</string>
    <string name="servers_title">Server</string>
</resources>
"""


class ExistingTranslationsTests(unittest.TestCase):
    def setUp(self):
        folder = Path(tempfile.mkdtemp())
        (folder / "values").mkdir()
        (folder / "values-de").mkdir()
        self.english = folder / "values" / "strings.xml"
        self.english.write_text(ENGLISH)
        (folder / "values-de" / "strings.xml").write_text(GERMAN)
        patches = [
            mock.patch.object(translate, "english_files", lambda: [self.english]),
            mock.patch.object(translate, "translated_path", lambda path, qualifier: path.parent.parent / f"values-{qualifier}" / path.name),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)

    def test_short_strings_are_examples(self):
        existing = translate.existing_translations("de")
        self.assertEqual("Server", existing["Servers"])
        self.assertEqual("Mit deinem Computer verbinden", existing["Connect to your server"])

    def test_a_redone_string_is_not_its_own_example(self):
        existing = translate.existing_translations("de", {"widget_not_paired"})
        self.assertNotIn("Connect to your server", existing)
        self.assertEqual("Server", existing["Servers"])


if __name__ == "__main__":
    unittest.main()
