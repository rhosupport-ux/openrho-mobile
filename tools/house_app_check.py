#!/usr/bin/env python3
"""house-app.json: the 18 parts every RHOBEAR app has, each with its proof, the words on the screen, or a date and who.
Run in the checks: python3 tools/house_app_check.py [folder]. Exit 1 names every part that is missing, unproven or overdue."""
import datetime
import json
import pathlib
import sys

PARTS = {1: "one harness", 2: "the chat", 3: "voice", 4: "models", 5: "connectors", 6: "your things", 7: "marketplace",
         8: "nothing hidden", 9: "success moments", 10: "sign-in", 11: "house look", 12: "empty chat", 13: "honest", 14: "first start", 15: "open catalog", 16: "real logos", 17: "make it yours", 18: "keep or cancel"}


def check(root, today=None):
    root, today = pathlib.Path(root).resolve(), today or datetime.date.today()
    try:
        parts = json.loads((root / "house-app.json").read_text(encoding="utf-8"))["parts"]
        assert isinstance(parts, dict)
    except (OSError, ValueError, KeyError, TypeError, AssertionError) as e:
        return [f"house-app.json cannot be read: {type(e).__name__}"]
    wrong = [f"{k}: no such part" for k in parts if k not in map(str, PARTS)]
    for n, name in PARTS.items():
        p = parts.get(str(n))
        p = p if isinstance(p, dict) else {}
        state, said = p.get("state"), wrong.append
        if state == "yes":
            proof = p.get("proof")
            inside = isinstance(proof, str) and proof and root in (root / proof).resolve().parents
            if not inside or not (root / proof).is_file():
                said(f"{n} {name}: proof file is gone: {proof!r}")
        elif state == "locked":
            if not str(p.get("words") or "").strip():
                said(f"{n} {name}: locked, but not what the screen says")
        elif state == "later":
            try:
                due = datetime.date.fromisoformat(str(p.get("date")))
            except ValueError:
                due = None
            if not due or not str(p.get("who") or "").strip():
                said(f"{n} {name}: later needs a date (YYYY-MM-DD) and who")
            elif due < today:
                said(f"{n} {name}: overdue since {due} ({p['who']})")
        else:
            said(f"{n} {name}: missing (yes, locked or later)")
    return wrong


if __name__ == "__main__":
    found = check(sys.argv[1] if len(sys.argv) > 1 else ".")
    print("\n".join(found) or "house-app: all 18 parts accounted for")
    sys.exit(bool(found))
