"""Every class the iPhone app and its extensions isolate to the main actor says `nonisolated deinit`.

An implicit or `isolated` deinit there runs through `swift_task_deinitOnExecutor`, which aborts before iOS 26.4
when the last release happens inside a task-local scope, such as a store's dependency scope (swiftlang/swift#88036).
On iOS 26.2 the model picker's callbacks closed the app that way while someone typed a message.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [ROOT / "ios" / name for name in ("OpenCode", "OpenCodeShare", "OpenCodeWidgets", "OpenCodeNotifications")]
CLASS = re.compile(
    r"^(?P<indent>[ \t]*)(?P<before>(?:@[\w.]+(?:\([^)\n]*\))?[ \t]+|(?:public|private|fileprivate|internal|open|final|"
    r"nonisolated|package)[ \t]+)*)class[ \t]+(?P<name>(?!func\b|var\b|let\b|subscript\b)\w+)[^{\n]*(?:\n[^{\n]*){0,4}?\{",
    re.M,
)
OUTER = re.compile(
    r"^(?P<before>[^\n/\"]*?)\b(?:extension|enum|struct|class|actor|protocol)[ \t]+[\w.]+[^{\n]*(?:\n[^{\n]*){0,4}?\{", re.M
)
DEINIT = re.compile(r"^[ \t]*(?P<kind>nonisolated |isolated )?deinit\b", re.M)


def body_end(text, start):
    depth, at = 1, start
    while depth and at < len(text):
        depth += {"{": 1, "}": -1}.get(text[at], 0)
        at += 1
    return at


def direct(text, start, end):
    """The body with everything nested deeper than one level blanked out."""
    depth, out = 0, []
    for char in text[start : end - 1]:
        if char == "}":
            depth -= 1
        out.append(char if depth == 0 or char == "\n" else " ")
        if char == "{":
            depth += 1
    return "".join(out)


def unsafe_classes(text):
    free = [
        (m.end(), body_end(text, m.end())) for m in OUTER.finditer(text) if re.search(r"\bnonisolated\b", m["before"])
    ]
    for match in CLASS.finditer(text):
        start = match.end()
        if any(a <= match.start() < b for a, b in free) or "nonisolated" in match["before"]:
            continue
        kinds = [m["kind"] for m in DEINIT.finditer(direct(text, start, body_end(text, start)))]
        if kinds != ["nonisolated "]:
            yield text.count("\n", 0, start) + 1, match["name"], kinds


class MainActorDeinit(unittest.TestCase):
    def test_every_class_has_one_nonisolated_deinit(self):
        found = [
            f"{path.relative_to(ROOT)}:{line} {name} {kinds or 'has none'}"
            for source in SOURCES
            for path in sorted(source.rglob("*.swift"))
            for line, name, kinds in unsafe_classes(path.read_text())
        ]
        self.assertEqual(found, [], "add `nonisolated deinit {}`; see ConnectionMonitor.swift")

    def test_the_check_sees_what_it_should(self):
        self.assertEqual([n for _, n, _ in unsafe_classes("@MainActor\nfinal class A {\n  var b = 1\n}\n")], ["A"])
        self.assertEqual([n for _, n, _ in unsafe_classes("final class A {\n  isolated deinit { stop() }\n}\n")], ["A"])
        self.assertEqual(list(unsafe_classes("final class A {\n  nonisolated deinit {}\n}\n")), [])
        self.assertEqual(list(unsafe_classes("nonisolated extension B {\n  final class A {}\n}\n")), [])


if __name__ == "__main__":
    unittest.main()
