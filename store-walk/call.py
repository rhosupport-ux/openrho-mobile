"""A real call on the emulator, filmed with its sound: three turns, one cut-in, then the call going on behind another app."""
from phone import *
from room import Room

ROOM = None
def sound(name):
    """Records what the phone plays and what is said to it, from now on."""
    global ROOM; ROOM = Room(); return ROOM
def said(name):
    import threading
    print("SAID", name, flush=True); t = threading.Timer(2.5, ears, [name]); t.start(); ROOM.say(f"store-walk/said/{name}.wav"); t.join()
def ears(name):
    """Android's own word on its microphone while somebody speaks: who records, whether it is silenced, how loud it was."""
    r = lambda c: subprocess.run(["adb", "shell", c], capture_output=True, text=True).stdout
    for l in r("dumpsys audio | grep -iE 'silenced|mic mute|micMute|recording activity|src:|mode *[:=]' | tail -12").splitlines(): print("EARS", name, l.strip()[:220], flush=True)
    keep, n = False, 0
    for l in r("dumpsys media.audio_flinger").splitlines():
        if "thread" in l and "tid" in l: keep, n = "Input" in l or "AudioIn" in l or "RECORD" in l, 0
        if keep and n < 90: n += 1; print("EARS", name, l.rstrip()[:200], flush=True)
def end_film(p, room, name):
    room.end(f"{OUT}/{name}-dummy.wav", f"{OUT}/{name}-mic.wav"); sh("pkill", "-INT", "screenrecord"); keep(p, name)
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", f"{OUT}/{name}.mp4", "-i", f"{OUT}/{name}-dummy.wav", "-i", f"{OUT}/{name}-mic.wav",
        "-filter_complex", "[1:a][2:a]amix=inputs=2:normalize=0[a]", "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "128k", f"{OUT}/{name}-sound.mp4"])
def heard(name):
    """What the call wrote down itself: who said what, and when. Keys and addresses are masked."""
    import json, re
    app = os.environ.get("STORE_PACKAGE", "ai.rhobear.openrho.debug")
    raw = subprocess.run(["adb", "exec-out", f"""run-as {app} sh -c 'for f in $(find no_backup/VoiceCallLogs -name "*.json"); do cat $f; echo; done'"""], capture_output=True, text=True).stdout
    def mask(t): return re.sub(r"https?://\S+|wss?://\S+|[A-Za-z0-9_\-+/=]{24,}|\S+@\S+", "<masked>", t or "")
    said = 0
    for line in raw.splitlines():
        try: log = json.loads(line)
        except ValueError: continue
        if not isinstance(log, dict) or "spans" not in log: continue
        print("CALL LOG", name, mask(log.get("engine")), log.get("startedAt"), log.get("endedAt"), flush=True)
        for x in sorted([(s["start"], s["track"], (s.get("label") or "") + " | " + (s.get("detail") or "")) for s in log["spans"]] + [(n["t"], n["kind"], n["text"]) for n in log["notes"]])[:160]:
            said += x[1] == "voice"; print(f"  {x[0]:7.1f} {x[1]:9} {mask(x[2])[:220]}", flush=True)
    print("RHO SPOKE", said, "TIMES", flush=True)
def loud(name):
    out = subprocess.run(["ffmpeg", "-v", "info", "-i", f"{OUT}/{name}-dummy.wav", "-af", "volumedetect", "-f", "null", "-"], capture_output=True, text=True).stderr
    print("PHONE SOUND", name, [l.split("]")[-1].strip() for l in out.splitlines() if "max_volume" in l], flush=True)
def watch(tag, seconds, every=4):
    for i in range(seconds // every): shot(f"{tag}-{i}"); time.sleep(max(0, every - 1.5))

start(); tap("Show me"); tap("Maker")
for _ in range(5): tap("Next"); time.sleep(1)
tap("Next"); tap("Connect my computer"); code()
tap("Scan the code on my computer"); maybe("While using the app", 8)
for _ in range(20):
    time.sleep(2)
    if find("Message"): break
say("chat"); maybe("Open sessions", 4); say("chats"); maybe("total miles", 4, exact=False) or back(); time.sleep(3); say("before-call")

f, r = film("call", 170), sound("call")
time.sleep(2); tap("Talk"); say("call-0"); maybe("While using the app", 6); maybe("Allow", 6); time.sleep(2); say("call-1"); maybe("Start Call", 2)
for _ in range(15):
    if not find("Connecting", exact=False): break
    time.sleep(2)
else: say("call-never-connected"); sys.exit("The call never connected")
said("hello"); watch("turn-1", 20)
said("tell"); watch("turn-2", 8); said("cut"); watch("turn-3", 20)
say("call-later"); end_film(f, r, "call"); loud("call"); heard("call")

f, r = film("behind", 100), sound("behind")
time.sleep(1); sh("input", "keyevent", "3"); time.sleep(3); shot("behind-home"); sh("cmd", "statusbar", "expand-notifications"); time.sleep(2); say("behind-notice")
said("where"); watch("behind-turn", 12); sh("cmd", "statusbar", "collapse"); time.sleep(1); shot("behind-home-2")
sh("am", "start", "-n", os.environ["STORE_ACTIVITY"]); time.sleep(4); say("back-in"); said("bye"); watch("last", 8)
maybe("End Call", 4) or maybe("End", 4) or maybe("Hang", 3, exact=False); time.sleep(3); say("ended"); end_film(f, r, "behind")
loud("behind"); heard("behind")
