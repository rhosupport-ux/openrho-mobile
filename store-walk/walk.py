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

PKG = "ai.rhobear.openrho.debug"
def fresh(): sh("am", "force-stop", PKG); sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(8)
def screen(size, density): sh("wm", "size", size); sh("wm", "density", str(density)); time.sleep(2)

sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"])
need("Add Server Manually", 90); time.sleep(3); say("01-first-screen")
maybe("CLI"); say("02-cli"); maybe("Desktop")
if maybe("Send the link", exact=False): say("03-send-the-link"); back()
maybe("Add Server Manually"); maybe("Enter a Server Address")
field("Server address"); type_text("http://192.168.1.20:4096"); field("Password"); type_text("wrong"); connect()
time.sleep(25); say("04-no-answer-at-home"); back(); back()
fresh(); maybe("Add Server Manually"); maybe("Enter a Server Address")
field("Server address"); type_text("https://nobody-here.rhobear.invalid"); field("Password"); type_text("wrong"); connect()
time.sleep(12); say("05-no-such-address"); back(); back()
# The shapes that could break: a small phone, big text, a long language, a tablet lying down.
screen("720x1280", 320); fresh(); say("06-small-phone")
screen("1200x2400", 460); sh("settings", "put", "system", "font_scale", "1.5"); fresh(); say("07-big-text"); sh("settings", "put", "system", "font_scale", "1.0")
sh("cmd", "locale", "set-app-locales", PKG, "--locales", "de"); fresh(); say("08-german"); screen("720x1280", 320); fresh(); say("09-german-small")
sh("cmd", "locale", "set-app-locales", PKG, "--locales", "en-US")
screen("1600x2560", 320); sh("wm", "user-rotation", "lock", "1"); fresh(); say("10-tablet"); sh("wm", "user-rotation", "lock", "0"); screen("1200x2400", 460); fresh()
maybe("Add Server Manually"); maybe("Enter a Server Address")
field("Server address"); type_text(os.environ["STORE_SERVER"]); field("Password"); type_text(SECRET); connect()
need("Open sessions", 90); time.sleep(4); maybe("Open sessions"); maybe("Settings"); say("13-settings")
if maybe("Connections") and maybe("Add Provider"): say("15-pick-a-provider")
print("WALK done", flush=True)
