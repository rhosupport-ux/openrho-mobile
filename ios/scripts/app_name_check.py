"""The app is OpenRho: no word a person reads may call it OpenCode.

Every bundle's CFBundleName is OpenRho (Apple's own screens, such as the Shortcuts button, print it), and no string
literal in the app says OpenCode as a word, except where OpenCode itself is meant (its Zen and Console services, the
wire's user name, URL schemes and folders on disk). A new one goes on ALLOWED only when that is what it names.
"""
from __future__ import annotations

import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGETS = ("OpenCode", "OpenCodeShare", "OpenCodeWidgets", "OpenCodeNotifications")
LITERAL = re.compile(r'"(?:[^"\\]|\\.)*"')
INTERPOLATION = re.compile(r"\\\((?:[^()]|\([^()]*\))*\)")
NAME = re.compile(r"(?<![\w./-])OpenCode(?![\w./:-])")
ALLOWED = re.compile(
    r'"OpenCode Zen"|"OpenCode Go"|OpenCode Console workspace|"opencode(?:-go)?": "OpenCode'
    r'|providerName: "OpenCode"|case \.openCode: "OpenCode"'
    r'|appending\(component: "OpenCode"|"OpenCode mobile notifications v2"'
)


def words(line: str) -> list[str]:
    if line.lstrip().startswith("//") or ALLOWED.search(line):
        return []
    return [s for s in LITERAL.findall(line) if NAME.search(INTERPOLATION.sub("", s))]


def check(errors: list[str]) -> None:
    assert words('Text("Open OpenCode on your Mac")') and words('let name = "OpenCode Server"')
    assert not words('Text("OpenRho")') and not words('log("\\(OpenCodeClient.logDescription(error))")')
    for target in TARGETS:
        name = plistlib.loads((ROOT / target / "Info.plist").read_bytes()).get("CFBundleName")
        if name != "OpenRho":
            errors.append(f"{target}/Info.plist:1: [app-name] CFBundleName is {name}, not OpenRho: Apple's screens print it.")
        for path in sorted((ROOT / target).rglob("*.swift")):
            relative = path.relative_to(ROOT)
            if relative.parts[1] == "Tuning":
                continue
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                for word in words(line):
                    errors.append(f"{relative}:{number}: [app-name] {word} says OpenCode where a person reads OpenRho (scripts/app_name_check.py).")
