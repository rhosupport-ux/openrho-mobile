#!/usr/bin/env python3
"""No two buttons of one dialog may read the same, in any language (cancel, delete, stop, sign out, remove, allow, deny, pay ...).

Usage:
  scripts/dialog_buttons.py           checks every dialog in every language; exits 1 and lists each clash
  scripts/dialog_buttons.py --table   prints the words of the "no" buttons, for a person to read back into English

How it finds the dialogs: every AlertDialog( / OpenCodeAlertDialog( in the Kotlin sources is read to the closing bracket;
the title and the text are cut out; the strings (R.string.name) left in the buttons are the buttons of that dialog.
A button written as plain text instead of a string is not seen: put it in a string.
CI runs this through scripts/check.sh. It needs only Python 3.
"""
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NAME = re.compile(r"\bstring\.([a-z0-9_]+)\b")
# Words that sit next to each other in every app's menus and sheets as well: they have to differ in the shared set too.
ALWAYS_APART = ["common_cancel", "common_delete", "common_dismiss", "common_not_now", "common_ok", "common_retry", "common_send"]
# The buttons that mean "no" or "not that": a person reads them back into English (--table).
NO_NAMES = ["common_cancel", "common_dismiss", "common_not_now"]


def kotlin_files():
    for path in sorted(ROOT.glob("**/src/main/kotlin/**/*.kt")):
        if "build" not in path.relative_to(ROOT).parts:
            yield path


def matching(text, start, opening, closing):
    """The index of the bracket that closes the one at `start`; strings and comments are skipped."""
    depth = 0
    i = start
    while i < len(text):
        c = text[i]
        if text.startswith("//", i):
            i = text.find("\n", i)
            if i < 0:
                return len(text)
            continue
        if text.startswith("/*", i):
            i = text.find("*/", i) + 2
            continue
        if c == '"':
            if text.startswith('"""', i):
                i = text.find('"""', i + 3) + 3
                continue
            i += 1
            while i < len(text) and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
            i += 1
            continue
        if c == opening:
            depth += 1
        elif c == closing:
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return len(text)


def dialogs():
    """(file, line, [string names of its buttons]) for every dialog."""
    found = []
    for path in kotlin_files():
        text = path.read_text(encoding="utf-8")
        for m in re.finditer(r"\b(?:OpenCode)?AlertDialog\(", text):
            if text[max(0, m.start() - 4):m.start()] == "fun ":
                continue
            end = matching(text, m.end() - 1, "(", ")")
            block = text[m.end():end]
            for arg in ("title", "text", "icon"):
                am = re.search(r"(?m)^\s*" + arg + r"\s*=\s*", block)
                while am:
                    brace = block.find("{", am.end() - 1)
                    if brace < 0 or block[am.end():brace].strip():
                        break
                    close = matching(block, brace, "{", "}")
                    block = block[:am.start()] + block[close + 1:]
                    am = re.search(r"(?m)^\s*" + arg + r"\s*=\s*", block)
            names = []
            for n in NAME.findall(block):
                if n not in names:
                    names.append(n)
            if len(names) > 1:
                found.append((path.relative_to(ROOT), text.count("\n", 0, m.start()) + 1, names))
    return found


def read(path):
    values = {}
    try:
        root = ET.parse(path).getroot()
    except (ET.ParseError, OSError):
        return values
    for e in root:
        if e.tag == "string":
            values[e.get("name")] = "".join(e.itertext()).strip()
    return values


def language_values(qualifier):
    values = {}
    folder = "values" if qualifier is None else f"values-{qualifier}"
    for path in sorted(ROOT.glob(f"**/src/main/res/{folder}/strings*.xml")):
        if "build" not in path.relative_to(ROOT).parts:
            values.update(read(path))
    return values


def languages():
    return sorted(p.name[7:] for p in ROOT.glob("app/src/main/res/values-*") if re.fullmatch(r"values-[a-z]{2,3}(-r[A-Z]{2})?", p.name))


# The same word in English, wherever it is used, must not come out as the word for another one of these.
SAME_ENGLISH_APART = ["cancel", "dismiss", "delete", "stop", "sign out", "allow", "deny", "not now", "don't allow", "pay", "keep"]


def by_english(english):
    names = {}
    for name, word in english.items():
        key = word.casefold().rstrip(".…! ")
        if key in SAME_ENGLISH_APART:
            names.setdefault(key, []).append(name)
    return names


def clashes(english, per_language):
    problems = []
    words = by_english(english)
    groups = [(f"{p}:{line}", names) for p, line, names in dialogs()] + [("the shared words", ALWAYS_APART)]
    for qualifier, own in per_language.items():
        values = {**english, **own}
        said = {}
        for key, names in words.items():
            for name in names:
                word = values.get(name, "").casefold().rstrip(".…! ")
                if word and not "%" in word:
                    said.setdefault(word, set()).add(key)
        for word, keys in said.items():
            if len(keys) > 1:
                problems.append(f"{qualifier or 'en'}: '{word}' is the translation of both {' and '.join(sorted(repr(k) for k in keys))}")
        for where, names in groups:
            seen = {}
            for name in names:
                word = values.get(name)
                if not word or "%" in word:
                    continue
                key = word.casefold().rstrip(".…! ")
                if key in seen and seen[key] != name:
                    problems.append(f"{qualifier or 'en'}: {where}: {seen[key]} and {name} both read '{word}'")
                seen.setdefault(key, name)
    return sorted(set(problems))


def main():
    english = language_values(None)
    per_language = {q: language_values(q) for q in languages()}
    if "--table" in sys.argv:
        for q, own in per_language.items():
            print(q + ": " + " | ".join(f"{n[7:]}={own.get(n, english.get(n))}" for n in NO_NAMES))
        return 0
    problems = clashes(english, {None: {}, **per_language})
    for line in problems:
        print(line)
    count = len(dialogs())
    if problems:
        print(f"{len(problems)} clashes. Two buttons of one dialog must never read the same: change one of the words.")
        return 1
    print(f"Dialog buttons OK: {count} dialogs, {len(per_language) + 1} languages, no two buttons read the same.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
