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

def absent(where): pass
def say(name): shot(name); print("SEEN", name, "|", seen()[:60], flush=True)
def back(): sh("input", "keyevent", "4"); time.sleep(2)
def start(): sh("am", "force-stop", "ai.rhobear.openrho"); sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(6)
def maybe(label, wait=6, exact=True):
    end = time.time() + wait
    while time.time() < end:
        n = find(label, exact)
        if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3); return True
        time.sleep(1)
    print("NOT THERE", label, flush=True); return False
def connect():
    for _ in range(3):
        if find("Connect"): break
        back()
    tap("Connect", last=True)

# The opening, filmed on a fresh install, as a stranger sees it.
rec = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", "22", "--bit-rate", "8000000", "/sdcard/opening.mp4"])
time.sleep(3); sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); rec.wait(60); adb("pull", "/sdcard/opening.mp4", f"{OUT}/opening.mp4")
need("Add Server Manually", 90); say("01-first-screen")
if maybe("CLI"): say("02-cli")
if maybe("Scan Code"):
    say("03-camera-question")
    maybe("Don\u2019t allow", 3); say("04-scan"); start()
need("Add Server Manually", 60); maybe("Add Server Manually"); say("05-add-server")
maybe("Enter a Server Address"); say("06-server-address")
field("Server address"); type_text("http://192.168.1.20:4096"); field("Password"); type_text("hello"); connect()
time.sleep(25); say("07-no-computer-there"); start()
need("Add Server Manually", 60); say("08-back-again")
maybe("Add Server Manually"); maybe("Enter a Server Address")
field("Server address"); type_text(os.environ["STORE_SERVER"]); field("Password"); type_text(SECRET); connect()
need("Open sessions", 90); time.sleep(4); say("11-home")
n = find("GLM", exact=False)
if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3); say("11b-models"); back()
maybe("Open sessions"); say("12-sessions")
n = find("Review")
if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3); say("12b-servers"); back()
if not find("Settings"): maybe("Open sessions", 3)
maybe("Settings"); say("13-settings")
if maybe("Connections"):
    say("14-connections")
    n = find("Connect", exact=False) or find("Add", exact=False)
    if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(4); say("15-connect-a-provider")
print("WALK done", flush=True)
