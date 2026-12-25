"""The call as it is, on ours and on the project it comes from: the same steps, the same scripted lab call, no key."""
import os, sys
os.environ.setdefault("STORE_PASSWORD", "unused-here")
from phone import *
PKG, ACT, NIGHT = os.environ["PKG"], os.environ["STORE_ACTIVITY"], sys.argv[1] == "night"
TAG = sys.argv[2] if len(sys.argv) > 2 else "night" if NIGHT else "day"
def either(*labels, wait=20, exact=True):
    end = time.time() + wait
    while time.time() < end:
        for l in labels:
            n = find(l, exact)
            if n: return n
        time.sleep(.5)
    print("NOT THERE", labels, "| on screen:", seen()[:50], flush=True); shot(f"{TAG}-lost-{labels[0].split()[0].lower()}"); return None
def press(*labels, **k):
    n = either(*labels, **k)
    if n: sh("input", "tap", str(n["x"]), str(n["y"]))
    return n
def pic(name): shot(f"{TAG}-{name}")
sh("cmd", "uimode", "night", "yes" if NIGHT else "no")
for p, v in (("voice_demo", "1"), ("voice_connect_delay", "4")): sh("setprop", f"debug.opencode.{p}", v)
for p in ("RECORD_AUDIO", "POST_NOTIFICATIONS", "BLUETOOTH_CONNECT"): sh("pm", "grant", PKG, f"android.permission.{p}")
sh("am", "force-stop", PKG)
sh("am", "start", "-W", "-n", ACT, "--es", "lab-server-url", "http://10.0.2.2:4110", "--ez", "lab-reset-model-preferences", "true")
time.sleep(14); pic("00-start"); print("START", seen()[:60], flush=True)
press("Open chats", "Open sessions"); time.sleep(2); pic("01-list"); print("LIST", seen()[:60], flush=True)
press("New Chat", "New Session"); time.sleep(4); pic("02-new-chat"); print("NEW", seen()[:60], flush=True)
box = find("Message") or {"x": 500, "y": 1900}; sh("input", "tap", str(box["x"]), str(box["y"])); time.sleep(1.5); sh("input", "text", "hello"); time.sleep(2); pic("02a-written"); sh("input", "keyevent", "4"); time.sleep(1)
for name in ("Look around", "You"): press(name, wait=6); time.sleep(2.5); pic("02b-" + name.split()[0].lower())
press("Chat", wait=6); time.sleep(2)
press("Open chats", "Open sessions"); time.sleep(2)
press("Session rendering lab", exact=False); time.sleep(5); pic("03-chat-before"); print("CHAT", seen()[:60], flush=True)
talk = either("Talk", "Start voice call", "Start Voice Call")
if not talk: sys.exit(1)
f = film(f"call-{TAG}", 110); time.sleep(3)
sh("input", "tap", str(talk["x"]), str(talk["y"]))
time.sleep(1.2); pic("04-connecting"); time.sleep(5); pic("05-small-orb"); print("CALL", seen()[:60], flush=True)
orb = press("Voice call"); time.sleep(3); pic("06-card"); print("CARD", seen()[:60], flush=True)
for ms in (900, 1500):
    if either("Talking in", wait=3) and find("Talking in")["y"] > 500: swipe(420, find("Talking in")["y"] - 20, 420, 60, ms); time.sleep(3)
print("SHEET TOP", (find("Talking in") or {}).get("y"), flush=True); pic("07-full"); print("FULL", seen()[:60], flush=True)
press("Mute"); time.sleep(2); pic("08-full-muted"); print("MUTED", seen()[:60], flush=True)
press("Minimize"); time.sleep(3); pic("09-orb-muted"); print("BACK", seen()[:60], flush=True)
press("Voice call", "Voice call, muted", exact=False); time.sleep(3); pic("10-card-muted")
press("Unmute"); time.sleep(2); pic("11-card-again")
press("End voice call"); time.sleep(.7); pic("12-ending"); time.sleep(4); pic("13-after-end"); print("END", seen()[:60], flush=True)
time.sleep(2); sh("pkill", "-INT", "screenrecord"); keep(f, f"call-{TAG}")
