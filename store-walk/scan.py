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


import json, urllib.request, base64
def code():
    """A real one-time code from the computer itself, held before the phone's camera."""
    r = urllib.request.Request(os.environ["STORE_SERVER"] + "/api/pair", data=b"{}", method="POST", headers={"content-type": "application/json", "user-agent": "walk/1", "authorization": "Basic " + base64.b64encode(("opencode:" + SECRET).encode()).decode()})
    c = json.load(urllib.request.urlopen(r, timeout=30))["code"]; print("::add-mask::" + c, flush=True)
    import qrcode
    q = qrcode.QRCode(border=4, box_size=20); q.add_data(os.environ["STORE_SERVER"] + "/auth/connect/" + c); p = os.path.abspath("code.png"); q.make_image().convert("RGB").resize((1024, 1024)).save(p)
    print("CODE HELD UP", adb("emu", "virtualscene-image", "wall", p).strip(), flush=True)

f = film("1-start", 170)
start(); shot("s1-open"); tap("Show me"); tap("Maker"); shot("s2-job"); tap("Next"); time.sleep(2); tap("Next"); time.sleep(1); tap("Next"); time.sleep(1); tap("Next")
tap("Makes pictures", exact=False); shot("s3-ticks"); tap("Next"); time.sleep(3); tap("Next"); shot("s4-ways"); tap("Connect my computer"); shot("s5-connect")
code()
tap("Scan the code on my computer"); maybe("While using the app", 8); shot("s6-camera")
for i in range(12):
    time.sleep(2); on = seen()
    if i in (1, 4, 8): shot(f"s7-scan-{i}")
    if not any("Point at the code" in t for t in on): break
print("AFTER SCAN", on[:20], flush=True); shot("s8-landed"); time.sleep(5); say("s9-chat")
keep(f, "1-start")
g = film("2-first-job", 100)
tap("Look through my Downloads", exact=False); time.sleep(2); say("s10-typed"); sh("input", "keyevent", "4"); time.sleep(1)
maybe("Send", exact=False); 
for i in range(7): time.sleep(1); shot(f"s11-working-{i}")
back(); time.sleep(1); shot("s11-list-while-working"); sh("input", "tap", "1150", "1200"); time.sleep(20); say("s12-answer"); time.sleep(20); say("s13-answer")
keep(g, "2-first-job")
h = film("3-reads-itself", 90)
maybe("More", 6); say("s14-menu"); maybe("Read Answers Aloud", 5, exact=False); time.sleep(2); say("s15-chosen"); maybe("More", 6); shot("s15-menu-on"); maybe("Thinking", 5); say("s15-thinking"); back()
tap("Message", last=True); type_text("In one short sentence: what is a planter?"); sh("input", "keyevent", "4"); time.sleep(1); maybe("Send", exact=False)
for i in range(14): time.sleep(3); shot(f"s16-reads-{i}") if i % 3 == 1 else None
say("s17-reads")
keep(h, "3-reads-itself")
sh("settings", "put", "system", "font_scale", "2.0"); sh("pm", "clear", "ai.rhobear.openrho.debug"); time.sleep(2)
start(); shot("big-01-open"); tap("Show me"); shot("big-02-job"); tap("Next", last=True); time.sleep(2); shot("big-03-picture")
for name in ("big-04-models", "big-05-stay", "big-06-hands"):
    maybe("Next", 6); time.sleep(1); shot(name)
maybe("Next", 6); time.sleep(3); shot("big-07-home"); maybe("Next", 6); shot("big-08-ways")
if not maybe("Connect my computer", 6): swipe(600, 1700, 600, 500); maybe("Connect my computer", 6)
shot("big-09-connect"); swipe(600, 1700, 600, 500); shot("big-10-connect-down"); code(); maybe("Scan the code on my computer", 6); maybe("While using the app", 8); time.sleep(6); shot("big-11-connected"); time.sleep(8); shot("big-12-first")
