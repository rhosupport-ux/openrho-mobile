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

def conversation():
    """The emulator's microphone gives every app silence, so the debug build reads what is said from a file, from the moment the call connects."""
    import wave
    app = os.environ.get("STORE_PACKAGE", "ai.rhobear.openrho.debug"); rate, pcm = 24000, bytearray()
    for name, second in (("hello", 3), ("cut", 20), ("tell", 34), ("where", 56), ("bye", 80)):
        line = subprocess.run(["ffmpeg", "-v", "error", "-i", f"store-walk/said/{name}.wav", "-ac", "1", "-ar", str(rate), "-f", "s16le", "-"], capture_output=True, check=True).stdout
        pcm += bytes(max(0, second * rate * 2 - len(pcm))) + line
    with wave.open(f"{OUT}/said.wav", "wb") as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate); w.writeframes(bytes(pcm))
    with open(f"{OUT}/said.wav", "rb") as w: subprocess.run(["adb", "shell", "-T", f"run-as {app} sh -c 'mkdir -p files; cat > files/said.wav'"], stdin=w, check=True)
    sh("setprop", "debug.opencode.voice_input", f"/data/data/{app}/files/said.wav"); sh("setprop", "debug.opencode.voice_input_delay", "0")
    print("SAID FILE", sh("run-as", app, "ls", "-l", "files/said.wav").strip(), "|", sh("getprop", "debug.opencode.voice_input").strip(), flush=True)
conversation(); start(); tap("Show me"); tap("Maker")
for _ in range(5): tap("Next"); time.sleep(1)
tap("Next"); tap("Connect my computer"); code()
tap("Scan the code on my computer"); maybe("While using the app", 8)
for _ in range(20):
    time.sleep(2)
    if find("Message"): break
say("chat"); maybe("Open sessions", 4); say("chats"); maybe("total miles", 4, exact=False) or back(); time.sleep(3); say("before-call")

f, r = film("call", 175), sound("call")
time.sleep(1); tap("Talk"); shot("call-0"); maybe("While using the app", 6); maybe("Allow", 6); maybe("Start Call", 2)
for _ in range(20):
    if not find("Connecting", exact=False): break
    time.sleep(1)
else: say("call-never-connected"); sys.exit("The call never connected")
T0 = time.time(); print("CONNECTED about", round(T0 - r.phone.start, 1), "s into the sound", flush=True)
def at(second): time.sleep(max(0, T0 + second - time.time()))
for t in (5, 12, 18, 24, 30, 38, 44): at(t); shot(f"talk-{t}")
at(48); sh("input", "keyevent", "3"); time.sleep(2); shot("behind-home"); sh("cmd", "statusbar", "expand-notifications"); at(53); say("behind-notice")
at(60); sh("cmd", "statusbar", "collapse"); at(66); shot("behind-answers"); at(72)
sh("am", "start", "-n", os.environ["STORE_ACTIVITY"]); at(76); shot("back-in"); at(94); say("after-goodbye")
if find("Voice call"): tap("Voice call"); time.sleep(1); say("controls"); maybe("End voice call", 4); time.sleep(3); print("ENDED BY HAND", not find("Voice call"), flush=True)
else: print("RHO ENDED THE CALL AFTER THE GOODBYE", flush=True)
say("ended"); end_film(f, r, "call"); loud("call"); heard("call")
