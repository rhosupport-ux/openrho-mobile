"""Walk the store review notes on an Android emulator and keep a picture of each step. Never prints the password."""
import os, re, subprocess, sys, time, xml.etree.ElementTree as ET
OUT = os.environ["STORE_SHOTS"]; os.makedirs(OUT, exist_ok=True)
SECRET = os.environ["STORE_PASSWORD"]

def adb(*a, text=True):
    """One adb call. An emulator that died leaves adb waiting for ever, so say so and stop."""
    try: return subprocess.run(["adb", *a], capture_output=True, text=text, timeout=60).stdout
    except subprocess.TimeoutExpired: print("PANIC the phone stopped answering at", a[0], a[1], flush=True); sys.exit(1)
def sh(*a): return adb("shell", *a)
def nodes():
    sh("uiautomator", "dump", "/sdcard/ui.xml")
    xml = adb("exec-out", "cat", "/sdcard/ui.xml")
    try: root = ET.fromstring(xml)
    except ET.ParseError: return []
    out = []
    for n in root.iter("node"):
        b = [int(v) for v in re.findall(r"\d+", n.get("bounds", ""))]
        if len(b) == 4:
            out.append(dict(text=n.get("text", ""), desc=n.get("content-desc", ""), cls=n.get("class", ""), x=(b[0]+b[2])//2, y=(b[1]+b[3])//2))
    return out
WORDS = ("sign in with rhobear", "your servers", "start voice call", "start call", "voice call")
FOUND = []
def absent(where):
    all_ = nodes() or (time.sleep(3), nodes())[1]
    if not all_: FOUND.append((where, "EMPTY SCREEN, not checked")); print("EMPTY", where, flush=True)
    for n in all_:
        for v in (n["text"], n["desc"]):
            if v and (any(w in v.lower() for w in WORDS) or v.lower().startswith("listen")): FOUND.append((where, v[:60])); print("STILL THERE", where, v[:60], flush=True)
def shot(name):
    with open(f"{OUT}/{name}.png", "wb") as f: f.write(adb("exec-out", "screencap", "-p", text=False))
    print("SHOT", name, flush=True)
    absent(name)
def seen(): return [(n["text"] or n["desc"])[:60].replace(SECRET, "***") for n in nodes() if n["text"] or n["desc"]]
def find(label, exact=True, last=False):
    hits = [n for n in nodes() for v in (n["text"], n["desc"]) if v and (v == label if exact else label.lower() in v.lower())]
    return (hits[-1] if last else hits[0]) if hits else None
def need(label, wait=40, exact=True, last=False):
    end = time.time() + wait
    while time.time() < end:
        for deny in ("Don’t allow", "Don't allow"):
            n = find(deny)
            if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1)
        n = find(label, exact, last)
        if n: return n
        time.sleep(1)
    shot("missing"); print("MISSING", label, "| on screen:", seen()); sys.exit(1)
def tap(label, **k):
    n = need(label, **k); sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1.5); return n
def type_text(s):
    for i in range(0, len(s), 4):
        sh("input", "text", "'" + s[i:i+4].replace(" ", "%s") + "'"); time.sleep(0.4)
def field(label):
    """The text box that a label names: the label itself, or the first box at or under it."""
    n = need(label)
    boxes = [m for m in nodes() if m["cls"].endswith("EditText") and m["y"] >= n["y"] - 20]
    n = min(boxes, key=lambda m: m["y"]) if boxes else n
    sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1)

sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); need("Add Server Manually", 90)
time.sleep(8); shot("01-pair-with-your-server")
tap("Add Server Manually"); tap("Enter a Server Address")
field("Server address"); type_text(os.environ["STORE_SERVER"])
field("Password"); type_text(SECRET)
time.sleep(1); shot("form"); print("FORM", seen())
for _ in range(3):
    if find("Connect"): break
    sh("input", "swipe", "600", "1300", "600", "500", "300"); time.sleep(1)
tap("Connect", last=True)
need("Open sessions", 60); time.sleep(4); print("WALK connected"); shot("02-new-session")
tap("Open sessions"); need(os.environ["STORE_SESSION"], exact=False); time.sleep(2); shot("03-sessions")
tap(os.environ["STORE_SESSION"], exact=False); time.sleep(5); shot("04-real-reply")
PART = os.environ["PART"]
# a short clip for Google's foreground service form: dictation, leaving the app, its notification
def clip():
    sh("am", "force-stop", "ai.rhobear.openrho"); sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(8)
    rec = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", "40", "--bit-rate", "6000000", "/sdcard/dictation.mp4"])
    time.sleep(2); mic = find("dictat", exact=False)
    if not mic: print("CLIP no dictation button", seen()); rec.kill(); return
    sh("input", "tap", str(mic["x"]), str(mic["y"])); time.sleep(3)
    for allow in ("While using the app", "Allow"):
        n = find(allow)
        if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3); break
    print("CLIP after mic", seen()[:25]); sh("input", "keyevent", "3"); time.sleep(3)
    sh("cmd", "statusbar", "expand-notifications"); time.sleep(4); print("CLIP notifications", seen()[:25])
    sh("cmd", "statusbar", "collapse"); time.sleep(1); sh("am", "start", "-n", os.environ["STORE_ACTIVITY"]); rec.wait(60)
    adb("pull", "/sdcard/dictation.mp4", f"{OUT}/dictation.mp4"); print("CLIP saved")
if PART == "send":
    tap("Open sessions"); tap("New Session"); time.sleep(3)
    box = [n for n in nodes() if n["cls"].endswith("EditText")]
    n = box[-1] if box else need("Message", exact=False); sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1.5)
    type_text("Add a search box above the hike list"); time.sleep(1); tap("Send message"); time.sleep(5); shot("05-working")
    end = time.time() + 150
    while find("Stop") and time.time() < end: time.sleep(3)
    time.sleep(4); sh("input", "keyevent", "111"); time.sleep(1); shot("06-first-message")
    if not seen(): print("WALK the emulator died"); print("ABSENT so far", "ok" if not FOUND else FOUND); sys.exit(1)
else:
    tap("Open sessions"); time.sleep(1); absent("drawer")
    tap("Settings", exact=False); time.sleep(3); shot("settings"); print("SETTINGS", seen())
    for page in ("Experimental", "Connections", "Sessions", "What\u2019s New", "Developer"):
        tap(page); time.sleep(3); shot("settings-" + page.split()[0].lower().replace("\u2019", "")); print("PAGE", page, seen())
        sh("input", "swipe", "600", "1900", "600", "500", "400"); time.sleep(1.5); absent(page + " lower"); print("PAGE lower", seen())
        if find("Settings"): print("still on settings?", page)
        tap("Back"); time.sleep(1.5)
    try: clip()
    except Exception as e: print("CLIP failed", type(e).__name__, e)
print("ABSENT", "ok" if not FOUND else FOUND, flush=True)
print("WALK replied, animations on" if not find("Stop") else "WALK still working after 150 s", "|", seen()[:30])
sys.exit(1 if FOUND else 0)
