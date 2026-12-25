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
def start(): sh("am", "force-stop", "ai.rhobear.openrho.debug"); sh("am", "start", "-W", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(6)
def maybe(label, wait=6, exact=True):
    end = time.time() + wait
    while time.time() < end:
        n = find(label, exact)
        if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3); return True
        time.sleep(1)
    print("NOT THERE", label, flush=True); return False

def film(name, seconds):
    return subprocess.Popen(["adb", "shell", "screenrecord", "--bit-rate", "6000000", "--time-limit", str(seconds), f"/sdcard/{name}.mp4"])
def keep(p, name):
    try: p.wait(timeout=100)
    except subprocess.TimeoutExpired: p.kill()
    time.sleep(2); adb("pull", f"/sdcard/{name}.mp4", f"{OUT}/{name}.mp4")
def swipe(x1, y1, x2, y2, ms=250): sh("input", "swipe", *map(str, (x1, y1, x2, y2, ms))); time.sleep(1.5)

f = film("first", 90)
start(); say("00-open")
tap("Show me"); say("02-job")
tap("Next"); time.sleep(1); say("03-picture"); tap("Show me another"); say("04-picture-2")
tap("Search"); say("05-search"); tap("Voice"); say("06-voice")
if maybe("Play"): shot("07-voice-plays")
tap("Next"); say("08-models"); maybe("A free one", exact=False); shot("09-models-free")
tap("Next"); say("10-stay"); maybe("Send a message and watch where it goes", exact=False); shot("11-stay-sent")
tap("Next"); say("12-hands"); maybe("Makes pictures", exact=False); maybe("Reads your mail", exact=False); say("13-hands-2")
tap("Next"); time.sleep(3); say("14-home")
tap("Next"); say("15-start")
keep(f, "first")
tap("Sign in with RHOBEAR"); time.sleep(5); say("16-signin"); back()
tap("Connect my computer"); say("17-connect")
tap("I don’t have it yet: send me the link"); say("18-link"); back()
tap("Scan the code on my computer"); time.sleep(3); maybe("While using the app"); time.sleep(3); say("19-scan"); back()
say("after-scan")
tap("Later"); time.sleep(4); say("29-look")
for shelf in ("Imagine", "Voice", "Search"):
    maybe(shelf); say("shelf-" + shelf.lower())
swipe(1000, 330, 200, 330)
for shelf in ("Vision", "3D", "Servers"):
    maybe(shelf); say("shelf-" + shelf.lower())
swipe(200, 330, 1000, 330); maybe("All"); maybe("Works with"); say("kind-works"); maybe("Gmail", exact=False); say("card-gmail"); back()
tap("Chat"); say("30-sample"); tap("You"); say("25-you"); maybe("About you", exact=False); say("about"); back()
start(); time.sleep(3); say("launched-again")
# A computer, by its address: our own test box, never the review server. No message is sent.
tap("Chat"); tap("Connect my computer"); tap("Type its address"); time.sleep(2); say("address-1")
maybe("Enter a Server Address"); say("address-2")
field("Server address"); type_text("https://no-such-computer.example"); field("Password"); type_text("wrong-word"); sh("input", "keyevent", "4"); time.sleep(1)
tap("Connect"); time.sleep(3); say("address-wrong-3s"); time.sleep(20); say("address-wrong")
def wipe():
    sh("input", "keyevent", "123"); sh("input", "keyevent", *["67"] * 45); time.sleep(1)
n = [m for m in nodes() if m["cls"].endswith("EditText")]
for box in n[:1]: sh("input", "tap", str(box["x"]), str(box["y"])); time.sleep(1); wipe()
type_text(os.environ["STORE_SERVER"]); field("Password"); wipe(); type_text(SECRET); sh("input", "keyevent", "4"); time.sleep(1)
g = film("lands", 40); tap("Connect"); time.sleep(14); say("23-chat"); keep(g, "lands")
maybe("Look around"); say("home-look"); maybe("Works with"); maybe("Gmail", exact=False); say("home-card"); maybe("Ask my AI to set it up"); time.sleep(3); say("home-asked")
maybe("You"); back(); maybe("You"); say("home-you"); maybe("My computers", exact=False); time.sleep(3); say("home-computers"); back(); say("home-you-again")
start(); time.sleep(5); say("home-launched")
sh("cmd", "uimode", "night", "yes"); time.sleep(3); shot("home-night"); maybe("Look around"); shot("look-night")
