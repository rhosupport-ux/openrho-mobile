"""Chat beside Code against a computer seen from away, then a downloaded voice that reads an answer, with its sound."""
from phone import *
from room import Room
from away_steps import connect, reach, settings

def on(label, wait=5):
    ok = maybe(label, wait); print("TAP", label, ok, flush=True); return ok
def drawer():
    if not find("Open chats"): start()
    on("Open chats"); time.sleep(2)

start(); connect("m1", True)
f = film("side", 170)
on("Chat", 4); drawer(); say("side-code")
hits = [n for n in nodes() if n["text"] == "Chat" and n["y"] < 1200]
if hits: sh("input", "tap", str(hits[0]["x"]), str(hits[0]["y"])); time.sleep(2)
say("side-chat"); on("New Chat"); time.sleep(3); say("side-new")
on("Add attachment")
time.sleep(2); say("side-plus"); on("Connectors"); time.sleep(3); say("side-connectors")
n = next((n for n in nodes() if n["cls"].endswith("Switch") or "Switch" in n["cls"]), None)
if not n: n = next((n for n in nodes() if n["text"].lower().startswith("gmail")), None); n = n and dict(n, x=1080)
if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(3)
say("side-connector-on")
if not on("Done", 3): back()
if not find("Message"): print("NO BOX", seen()[:20], flush=True)
n = find("Message") or find("Message", False)
if n: sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1); type_text("Any new orders since this morning?"); on("Send message"); time.sleep(12)
say("side-answer"); start(); drawer(); say("side-list")
keep(f, "side")

# The voice on the phone itself.
start()
if settings() and reach("Models on this phone"):
    time.sleep(4); say("voice-page")
    for _ in range(8):
        if find("Alba") and find("Alba")["y"] < 1700: break
        swipe(600, 1900, 600, 700)
    say("voice-offer"); a = find("Alba")
    d = a and next((n for n in nodes() if n["text"] == "Download" and n["y"] > a["y"]), None)
    if d: sh("input", "tap", str(d["x"]), str(d["y"])); time.sleep(4); maybe("Don’t allow", 4); say("voice-loading"); maybe("Download", 2)
    for _ in range(20):
        time.sleep(6)
        for _ in range(6): swipe(600, 700, 600, 2000, 120)
        if find("Alba is ready.") or find("Ready"): break
    say("voice-ready"); a = find("Alba")
    u = a and next((n for n in nodes() if n["text"] == "Use" and n["y"] > a["y"]), None)
    if u: sh("input", "tap", str(u["x"]), str(u["y"])); time.sleep(2); say("voice-used")
start(); time.sleep(3)
if not find("Listen to reply"): drawer(); on("Orders of the week", 5) or maybe("Any new orders", 4, exact=False); time.sleep(4)
say("voice-chat"); room = Room(); g = film("reads", 40)
print("LISTEN", on("Listen to reply"), flush=True); time.sleep(4); say("voice-reading"); time.sleep(22)
room.end(f"{OUT}/reads.wav", f"{OUT}/mic.wav"); keep(g, "reads")
subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", f"{OUT}/reads.mp4", "-i", f"{OUT}/reads.wav", "-map", "0:v", "-map", "1:a", "-c:v", "copy", "-c:a", "aac", f"{OUT}/reads-sound.mp4"])
print(subprocess.run("adb logcat -d | grep -aE 'Listen|sherpa|LocalVoice|UnsatisfiedLink' | tail -20 | cut -c1-240", shell=True, capture_output=True, text=True).stdout, flush=True)

# A question from an agent, on a computer that asks before a connector is used.
sh("pm", "clear", "ai.rhobear.openrho.debug"); start(); connect("m2", True)
h = film("asks", 100); drawer(); say("ask-list"); on("Orders of the week"); time.sleep(4); say("ask-card")
if not find("Yes, Once") and find("Message"):
    n = find("Message"); sh("input", "tap", str(n["x"]), str(n["y"])); time.sleep(1); type_text("Send the mail"); on("Send message"); time.sleep(10); say("ask-card-2")
for label in ("Always", "More choices"):
    if find(label): print("CHOICE", label, flush=True)
on("Yes, Once"); time.sleep(6); say("ask-yes"); keep(h, "asks")
