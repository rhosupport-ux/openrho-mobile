"""Neo's settings button on the running call: gear, a voice that waits, Restart call, one Back. The scripted lab call, no key."""
import os, sys
os.environ.setdefault("STORE_PASSWORD", "unused-here")
from phone import *
PKG, ACT = os.environ["PKG"], os.environ["STORE_ACTIVITY"]
bad = []
def want(label, name, wait=12, exact=True, gone=False):
    end = time.time() + wait
    while time.time() < end:
        n = find(label, exact)
        if bool(n) != gone: print("OK", name, flush=True); return n
        time.sleep(.5)
    bad.append(name); print("NOT AS WANTED", name, "| on screen:", seen()[:50], flush=True); shot("lost-" + name.replace(" ", "-")); return None
def press(n):
    if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1.8)
WAITS = "Saved. Restart the call to use it."
sh("cmd", "uimode", "night", "yes")
for p, v in (("voice_demo", "1"), ("voice_connect_delay", "2")): sh("setprop", f"debug.opencode.{p}", v)
for p in ("RECORD_AUDIO", "POST_NOTIFICATIONS", "BLUETOOTH_CONNECT"): sh("pm", "grant", PKG, f"android.permission.{p}")
sh("am", "force-stop", PKG)
sh("am", "start", "-W", "-n", ACT, "--es", "lab-server-url", "http://10.0.2.2:4110", "--ez", "lab-reset-model-preferences", "true")
time.sleep(14)
press(want("Open chats", "the list opens")); press(want("Session rendering lab", "a chat", exact=False)); time.sleep(4)
f = film("call-settings", 150); time.sleep(3)
press(want("Talk", "the phone sign")); time.sleep(5)
press(want("Voice call", "the orb")); time.sleep(1.5); shot("1-card"); print("CARD", seen()[:40], flush=True)
press(want("Settings", "the gear on the card")); time.sleep(3); shot("2-voice-page")
sh("input", "tap", "700", "150"); time.sleep(1.5)  # the reader looks into the window touched last: the page, not the orb; print("PAGE", seen()[:60], flush=True)
want(WAITS, "nothing waits before a change", wait=3, gone=True)
press(want("Speaks", "Speaks")); shot("3-speaks"); print("SPEAKS", seen()[:60], flush=True)
row = [n for n in nodes() if (n["text"] or n["desc"]) == "Voice"]
press(row[-1] if row else None); time.sleep(1); shot("4-voices"); print("VOICES", seen()[:60], flush=True)
cedar = find("Cedar")
if not cedar: swipe(420, 1700, 420, 900, 500); time.sleep(1.5); cedar = want("Cedar", "Cedar")
press(cedar); want(WAITS, "the change waits, under the picked voice"); shot("5-waits-under-the-voice")
sh("input", "keyevent", "4"); time.sleep(2); want(WAITS, "the change waits, on the Voice page"); shot("6-waits-on-the-page")
press(want("Restart call", "Restart call")); want(WAITS, "the note is gone after the restart", gone=True); time.sleep(4); shot("7-restarted")
sh("input", "keyevent", "4"); time.sleep(2.5); want("End voice call", "one Back is back at the call"); shot("8-back-at-the-call"); print("BACK", seen()[:40], flush=True)
press(find("End voice call")); time.sleep(4); want("Voice call", "the orb is gone", wait=4, gone=True); shot("9-after")
time.sleep(1); sh("pkill", "-INT", "screenrecord"); keep(f, "call-settings")
print("NOT AS WANTED:", bad, flush=True); sys.exit(1 if bad else 0)
